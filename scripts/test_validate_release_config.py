"""Unit tests for scripts/validate-release-config.py."""
from __future__ import annotations

import importlib.util
import json
import plistlib
import struct
import tempfile
import unittest
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts/validate-release-config.py"

spec = importlib.util.spec_from_file_location("validate_release_config", SCRIPT)
assert spec and spec.loader
validator = importlib.util.module_from_spec(spec)
spec.loader.exec_module(validator)


def make_png(width: int, height: int, color_type: int) -> bytes:
    ihdr = struct.pack(">IIBBBBB", width, height, 8, color_type, 0, 0, 0)
    ihdr_chunk = (
        struct.pack(">I", len(ihdr))
        + b"IHDR"
        + ihdr
        + struct.pack(">I", zlib.crc32(b"IHDR" + ihdr) & 0xFFFFFFFF)
    )
    iend_chunk = struct.pack(">I", 0) + b"IEND" + struct.pack(">I", zlib.crc32(b"IEND") & 0xFFFFFFFF)
    return b"\x89PNG\r\n\x1a\n" + ihdr_chunk + iend_chunk


class ValidateReleaseConfigTests(unittest.TestCase):
    def test_repo_passes_validation(self) -> None:
        self.assertEqual(validator.validate_all(ROOT), [])

    def test_bundle_id_mismatch_and_missing_fields_caught(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / ".github").mkdir()
            (root / "project.yml").write_text("PRODUCT_BUNDLE_IDENTIFIER: com.example.other\n", encoding="utf-8")
            asc = {
                "bundle_id": "com.biermancollective.openscreen.app",
                "metadata_doc": "docs/missing.md",
                "metadata": {"privacy_url": "http://insecure.example"},
                "platforms": {"ios": {}},
            }
            (root / ".github/asc-submit.json").write_text(json.dumps(asc), encoding="utf-8")
            problems = validator.validate_asc_submit(root)
            self.assertTrue(any("not found in project.yml" in p for p in problems), problems)
            self.assertTrue(any("metadata_doc not found" in p for p in problems), problems)
            self.assertTrue(any("missing content_rights" in p for p in problems), problems)
            self.assertTrue(any("must start with https://" in p for p in problems), problems)
            self.assertTrue(any("missing platform 'tvos'" in p for p in problems), problems)

    def test_ios_alpha_icon_and_orphan_caught(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            iconset = root / "Apps/iOS/Assets.xcassets/AppIcon.appiconset"
            iconset.mkdir(parents=True)
            (iconset / "AppIcon.png").write_bytes(make_png(512, 512, color_type=6))
            (iconset / "Orphan.png").write_bytes(make_png(1024, 1024, color_type=2))
            contents = {
                "images": [
                    {"filename": "AppIcon.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}
                ],
                "info": {"author": "xcode", "version": 1},
            }
            (iconset / "Contents.json").write_text(json.dumps(contents), encoding="utf-8")
            problems = validator.validate_app_icons(root)
            self.assertTrue(any("dimensions (512, 512)" in p for p in problems), problems)
            self.assertTrue(any("must be opaque" in p for p in problems), problems)
            self.assertTrue(any("unreferenced PNG file: Orphan.png" in p for p in problems), problems)

    def test_bad_export_plist_caught(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "Apps").mkdir()
            (root / "Apps/ExportOptions-AppStore.plist").write_bytes(plistlib.dumps({"method": "development"}))
            problems = validator.validate_export_options(root)
            self.assertTrue(any("app-store-connect" in p for p in problems), problems)

    def test_missing_asc_submit_json_caught(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            problems = validator.validate_asc_submit(Path(tmp))
            self.assertEqual(problems, ["Missing .github/asc-submit.json"])

    def test_malformed_asc_submit_json_caught(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / ".github").mkdir()
            (root / ".github/asc-submit.json").write_text("{not valid json", encoding="utf-8")
            problems = validator.validate_asc_submit(root)
            self.assertEqual(len(problems), 1, problems)
            self.assertTrue(problems[0].startswith("Invalid JSON in .github/asc-submit.json:"), problems)

    def test_asc_submit_missing_bundle_id_and_age_rating_preset_caught(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / ".github").mkdir()
            asc = {
                "content_rights": "owned",
                "age_rating": {},
                "platforms": {"ios": {}, "tvos": {}},
            }
            (root / ".github/asc-submit.json").write_text(json.dumps(asc), encoding="utf-8")
            problems = validator.validate_asc_submit(root)
            self.assertIn("asc-submit.json: missing bundle_id", problems)
            self.assertIn("asc-submit.json: missing age_rating.preset", problems)

    def test_missing_and_malformed_appicon_contents_caught(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            iconset = root / "Apps/iOS/Assets.xcassets/AppIcon.appiconset"
            iconset.mkdir(parents=True)
            self.assertEqual(
                validator.validate_app_icons(root),
                ["Missing Apps/iOS/Assets.xcassets/AppIcon.appiconset/Contents.json"],
            )
            (iconset / "Contents.json").write_text("{not valid json", encoding="utf-8")
            problems = validator.validate_app_icons(root)
            self.assertEqual(len(problems), 1, problems)
            self.assertTrue(problems[0].startswith("Invalid JSON in AppIcon Contents.json:"), problems)

    def test_appicon_missing_filename_caught(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            iconset = root / "Apps/iOS/Assets.xcassets/AppIcon.appiconset"
            iconset.mkdir(parents=True)
            contents = {
                "images": [
                    {"idiom": "universal", "platform": "ios", "size": "1024x1024", "scale": "1x"}
                ],
                "info": {"author": "xcode", "version": 1},
            }
            (iconset / "Contents.json").write_text(json.dumps(contents), encoding="utf-8")
            problems = validator.validate_app_icons(root)
            self.assertEqual(len(problems), 1, problems)
            self.assertTrue(problems[0].startswith("AppIcon entry missing filename:"), problems)

    def test_missing_and_non_png_icon_files_caught(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            iconset = root / "Apps/iOS/Assets.xcassets/AppIcon.appiconset"
            iconset.mkdir(parents=True)
            (iconset / "NotPNG.png").write_bytes(b"not a png")
            contents = {
                "images": [
                    {"filename": "Missing.png", "idiom": "universal", "platform": "ios", "size": "1024x1024", "scale": "1x"},
                    {"filename": "NotPNG.png", "idiom": "universal", "platform": "ios", "size": "1024x1024", "scale": "1x"},
                ],
                "info": {"author": "xcode", "version": 1},
            }
            (iconset / "Contents.json").write_text(json.dumps(contents), encoding="utf-8")
            problems = validator.validate_app_icons(root)
            self.assertIn("AppIcon missing file: Missing.png", problems)
            self.assertTrue(
                any(p.startswith("Not a valid PNG file:") and p.endswith("NotPNG.png") for p in problems),
                problems,
            )

    def test_invalid_size_and_scale_entries_caught(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            iconset = root / "Apps/iOS/Assets.xcassets/AppIcon.appiconset"
            iconset.mkdir(parents=True)
            (iconset / "BadSize.png").write_bytes(make_png(1024, 1024, color_type=2))
            (iconset / "BadScale.png").write_bytes(make_png(1024, 1024, color_type=2))
            contents = {
                "images": [
                    {"filename": "BadSize.png", "idiom": "universal", "platform": "ios", "size": "1024pt", "scale": "1x"},
                    {"filename": "BadScale.png", "idiom": "universal", "platform": "ios", "size": "1024x1024", "scale": "2"},
                ],
                "info": {"author": "xcode", "version": 1},
            }
            (iconset / "Contents.json").write_text(json.dumps(contents), encoding="utf-8")
            problems = validator.validate_app_icons(root)
            self.assertTrue(any("invalid size/scale for BadSize.png" in p for p in problems), problems)
            self.assertTrue(any("invalid size/scale for BadScale.png" in p for p in problems), problems)

    def test_missing_and_malformed_export_plist_caught(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.assertEqual(validator.validate_export_options(root), ["Missing Apps/ExportOptions-AppStore.plist"])
            (root / "Apps").mkdir()
            (root / "Apps/ExportOptions-AppStore.plist").write_bytes(b"not a plist")
            problems = validator.validate_export_options(root)
            self.assertEqual(len(problems), 1, problems)
            self.assertTrue(problems[0].startswith("Invalid plist in Apps/ExportOptions-AppStore.plist:"), problems)


    def test_non_dict_asc_submit_root_reported_not_raised(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / ".github").mkdir()
            (root / ".github/asc-submit.json").write_text('["not", "a", "dict"]', encoding="utf-8")
            problems = validator.validate_asc_submit(root)
            self.assertEqual(len(problems), 1, problems)
            self.assertTrue(problems[0].startswith("Invalid .github/asc-submit.json: expected a JSON object"), problems)

    def test_non_dict_asc_nested_sections_reported_not_raised(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / ".github").mkdir()
            asc = {
                "bundle_id": "com.biermancollective.openscreen.app",
                "content_rights": "owned",
                "age_rating": "17+",
                "metadata": ["oops"],
                "platforms": "ios",
            }
            (root / ".github/asc-submit.json").write_text(json.dumps(asc), encoding="utf-8")
            problems = validator.validate_asc_submit(root)
            self.assertIn("asc-submit.json: age_rating must be an object", problems)
            self.assertIn("asc-submit.json: metadata must be an object", problems)
            self.assertIn("asc-submit.json: platforms must be an object", problems)
            self.assertFalse(any("missing platform" in p for p in problems), problems)

    def test_non_dict_appicon_contents_reported_not_raised(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            iconset = root / "Apps/iOS/Assets.xcassets/AppIcon.appiconset"
            iconset.mkdir(parents=True)
            (iconset / "Contents.json").write_text('["x"]', encoding="utf-8")
            problems = validator.validate_app_icons(root)
            self.assertEqual(len(problems), 1, problems)
            self.assertTrue(problems[0].startswith("Invalid AppIcon Contents.json: expected a JSON object"), problems)

    def test_non_list_images_and_non_dict_entries_reported_not_raised(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            iconset = root / "Apps/iOS/Assets.xcassets/AppIcon.appiconset"
            iconset.mkdir(parents=True)
            (iconset / "Contents.json").write_text(json.dumps({"images": {"a": 1}}), encoding="utf-8")
            self.assertEqual(validator.validate_app_icons(root), ["AppIcon Contents.json: images must be a list"])
            (iconset / "Contents.json").write_text(json.dumps({"images": ["oops"]}), encoding="utf-8")
            problems = validator.validate_app_icons(root)
            self.assertEqual(problems, ["AppIcon entry is not an object: 'oops'"])

    def test_non_dict_export_plist_root_reported_not_raised(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "Apps").mkdir()
            (root / "Apps/ExportOptions-AppStore.plist").write_bytes(plistlib.dumps(["x"]))
            problems = validator.validate_export_options(root)
            self.assertEqual(len(problems), 1, problems)
            self.assertTrue(problems[0].startswith("Invalid Apps/ExportOptions-AppStore.plist: expected a dict"), problems)

    def test_png_with_wrong_ihdr_length_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "Bad.png"
            ihdr = struct.pack(">IIBBBBB", 1024, 1024, 8, 2, 0, 0, 0)
            # Claim a 12-byte IHDR chunk instead of the real 13.
            path.write_bytes(b"\x89PNG\r\n\x1a\n" + struct.pack(">I", 12) + b"IHDR" + ihdr + b"\x00\x00\x00\x00")
            with self.assertRaisesRegex(ValueError, "IHDR chunk length is not 13"):
                validator.png_info(path)


if __name__ == "__main__":
    unittest.main()
