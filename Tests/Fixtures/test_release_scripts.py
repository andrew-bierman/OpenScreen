"""Unit tests for release archive verification and generate-project preflight."""
import importlib.util
from pathlib import Path
import plistlib
import re
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]


def load_script(name: str):
    path = ROOT / 'scripts' / name
    spec = importlib.util.spec_from_file_location(name.replace('-', '_').removesuffix('.py'), path)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


verify_release = load_script('verify-release-archive.py')
generate_project = load_script('generate-project.py')


def write_plist(path: Path, payload: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open('wb') as handle:
        plistlib.dump(payload, handle)


def create_valid_bundle(root: Path, *, name: str, bundle_id: str, license_dir: str) -> Path:
    app = root / f'{name}.app'
    app.mkdir(parents=True, exist_ok=True)
    write_plist(
        app / 'Info.plist',
        {
            'CFBundleIdentifier': bundle_id,
            'CFBundleShortVersionString': '1.0.0',
            'CFBundleVersion': '1',
        },
    )
    write_plist(
        app / 'PrivacyInfo.xcprivacy',
        {'NSPrivacyTracking': False, 'NSPrivacyCollectedDataTypes': []},
    )
    (app / 'LICENSE').write_text('MIT License\n')
    (app / 'Assets.car').write_bytes(b'BOMStore-stub')
    notice = app / license_dir / 'NOTICE.txt'
    notice.parent.mkdir(parents=True, exist_ok=True)
    notice.write_text('Third-party notice\n')
    return app


class VerifyReleaseArchiveTests(unittest.TestCase):
    def test_valid_ios_and_tvos_bundles_pass(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            ios_app = create_valid_bundle(
                root,
                name='OpenScreen',
                bundle_id=verify_release.DEFAULT_IOS_BUNDLE_ID,
                license_dir='Licenses',
            )
            tvos_app = create_valid_bundle(
                root,
                name='OpenScreenTV',
                bundle_id=verify_release.DEFAULT_TVOS_BUNDLE_ID,
                license_dir='pairing',
            )
            self.assertEqual(
                verify_release.main(['--ios-app', str(ios_app), '--tvos-app', str(tvos_app)]),
                0,
            )

    def test_nonexistent_app_bundle_directory_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            missing = Path(tmp) / 'Missing.app'
            spec = verify_release.BundleSpec(
                'OpenScreen', verify_release.DEFAULT_IOS_BUNDLE_ID, ('Licenses',)
            )
            errors = verify_release.verify_app_bundle(missing, spec)
            self.assertEqual(
                errors,
                [f'OpenScreen: bundle directory does not exist: {missing}'],
            )
            self.assertEqual(verify_release.main(['--ios-app', str(missing)]), 1)

    def test_empty_plist_files_fail(self):
        with tempfile.TemporaryDirectory() as tmp:
            ios_app = create_valid_bundle(
                Path(tmp),
                name='OpenScreen',
                bundle_id=verify_release.DEFAULT_IOS_BUNDLE_ID,
                license_dir='Licenses',
            )
            (ios_app / 'Info.plist').write_bytes(b'')
            (ios_app / 'PrivacyInfo.xcprivacy').write_bytes(b'')
            errors = verify_release.verify_app_bundle(
                ios_app,
                verify_release.BundleSpec(
                    'OpenScreen', verify_release.DEFAULT_IOS_BUNDLE_ID, ('Licenses',)
                ),
            )
            self.assertTrue(
                any(e.startswith('OpenScreen: empty Info.plist at ') for e in errors),
                errors,
            )
            self.assertTrue(
                any(e.startswith('OpenScreen: empty PrivacyInfo.xcprivacy at ') for e in errors),
                errors,
            )
            self.assertEqual(verify_release.main(['--ios-app', str(ios_app)]), 1)

    def test_non_dict_plist_roots_fail(self):
        with tempfile.TemporaryDirectory() as tmp:
            ios_app = create_valid_bundle(
                Path(tmp),
                name='OpenScreen',
                bundle_id=verify_release.DEFAULT_IOS_BUNDLE_ID,
                license_dir='Licenses',
            )
            for name in ('Info.plist', 'PrivacyInfo.xcprivacy'):
                write_plist(ios_app / name, ['not', 'a', 'dict'])
            errors = verify_release.verify_app_bundle(
                ios_app,
                verify_release.BundleSpec(
                    'OpenScreen', verify_release.DEFAULT_IOS_BUNDLE_ID, ('Licenses',)
                ),
            )
            self.assertIn(
                f'OpenScreen: unexpected Info.plist root type at {ios_app / "Info.plist"}',
                errors,
            )
            self.assertIn(
                'OpenScreen: unexpected PrivacyInfo.xcprivacy root type at '
                f'{ios_app / "PrivacyInfo.xcprivacy"}',
                errors,
            )
            self.assertEqual(verify_release.main(['--ios-app', str(ios_app)]), 1)

    def test_expected_version_mismatches_fail(self):
        with tempfile.TemporaryDirectory() as tmp:
            ios_app = create_valid_bundle(
                Path(tmp),
                name='OpenScreen',
                bundle_id=verify_release.DEFAULT_IOS_BUNDLE_ID,
                license_dir='Licenses',
            )
            spec = verify_release.BundleSpec(
                'OpenScreen', verify_release.DEFAULT_IOS_BUNDLE_ID, ('Licenses',)
            )
            short_errors = verify_release.verify_app_bundle(
                ios_app,
                spec,
                expected_short_version='2.0.0',
                expected_bundle_version='1',
            )
            self.assertEqual(
                short_errors,
                ["OpenScreen: expected CFBundleShortVersionString '2.0.0', got '1.0.0'"],
            )
            self.assertEqual(
                verify_release.main([
                    '--ios-app',
                    str(ios_app),
                    '--expected-short-version',
                    '2.0.0',
                    '--expected-bundle-version',
                    '1',
                ]),
                1,
            )

            bundle_errors = verify_release.verify_app_bundle(
                ios_app,
                spec,
                expected_short_version='1.0.0',
                expected_bundle_version='2',
            )
            self.assertEqual(
                bundle_errors,
                ["OpenScreen: expected CFBundleVersion '2', got '1'"],
            )
            self.assertEqual(
                verify_release.main([
                    '--ios-app',
                    str(ios_app),
                    '--expected-short-version',
                    '1.0.0',
                    '--expected-bundle-version',
                    '2',
                ]),
                1,
            )

    def test_missing_or_empty_license_notices_directory_fails(self):
        spec = verify_release.BundleSpec(
            'OpenScreen', verify_release.DEFAULT_IOS_BUNDLE_ID, ('Licenses',)
        )
        for mode in ('missing', 'empty-directory', 'empty-file'):
            with self.subTest(mode=mode), tempfile.TemporaryDirectory() as tmp:
                ios_app = create_valid_bundle(
                    Path(tmp),
                    name='OpenScreen',
                    bundle_id=verify_release.DEFAULT_IOS_BUNDLE_ID,
                    license_dir='Licenses',
                )
                notices = ios_app / 'Licenses'
                notice = notices / 'NOTICE.txt'
                if mode == 'missing':
                    notice.unlink()
                    notices.rmdir()
                elif mode == 'empty-directory':
                    notice.unlink()
                else:
                    notice.write_text('')
                errors = verify_release.verify_app_bundle(ios_app, spec)
                self.assertEqual(
                    errors,
                    ['OpenScreen: missing non-empty license notices directory (Licenses)'],
                )
                self.assertEqual(verify_release.main(['--ios-app', str(ios_app)]), 1)

    def test_main_without_app_paths_returns_2(self):
        self.assertEqual(verify_release.main([]), 2)

    def test_missing_privacy_manifest_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            ios_app = create_valid_bundle(
                Path(tmp),
                name='OpenScreen',
                bundle_id=verify_release.DEFAULT_IOS_BUNDLE_ID,
                license_dir='Licenses',
            )
            (ios_app / 'PrivacyInfo.xcprivacy').unlink()
            self.assertEqual(verify_release.main(['--ios-app', str(ios_app)]), 1)

    def test_malformed_plists_are_reported_not_raised(self):
        for payload in (b'<?xml version="1.0"?><plist><dict><key>', b'bplist00garbage', b'not a plist'):
            with self.subTest(payload=payload), tempfile.TemporaryDirectory() as tmp:
                ios_app = create_valid_bundle(
                    Path(tmp),
                    name='OpenScreen',
                    bundle_id=verify_release.DEFAULT_IOS_BUNDLE_ID,
                    license_dir='Licenses',
                )
                (ios_app / 'Info.plist').write_bytes(payload)
                (ios_app / 'PrivacyInfo.xcprivacy').write_bytes(payload)
                errors = verify_release.verify_app_bundle(
                    ios_app, verify_release.BundleSpec('OpenScreen', verify_release.DEFAULT_IOS_BUNDLE_ID, ('Licenses',)))
                self.assertTrue(any('invalid Info.plist' in e for e in errors), errors)
                self.assertTrue(any('invalid PrivacyInfo.xcprivacy' in e for e in errors), errors)
                self.assertEqual(verify_release.main(['--ios-app', str(ios_app)]), 1)

    def test_missing_license_or_assets_car_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            ios_app = create_valid_bundle(
                root,
                name='OpenScreen',
                bundle_id=verify_release.DEFAULT_IOS_BUNDLE_ID,
                license_dir='Licenses',
            )
            (ios_app / 'LICENSE').unlink()
            self.assertEqual(verify_release.main(['--ios-app', str(ios_app)]), 1)

            tvos_app = create_valid_bundle(
                root,
                name='OpenScreenTV',
                bundle_id=verify_release.DEFAULT_TVOS_BUNDLE_ID,
                license_dir='pairing',
            )
            (tvos_app / 'Assets.car').unlink()
            self.assertEqual(verify_release.main(['--tvos-app', str(tvos_app)]), 1)

    def test_default_bundle_ids_match_project(self):
        project = (ROOT / 'project.yml').read_text()
        for target, expected in (
            ('OpenScreen', verify_release.DEFAULT_IOS_BUNDLE_ID),
            ('OpenScreenTV', verify_release.DEFAULT_TVOS_BUNDLE_ID),
        ):
            with self.subTest(target=target):
                section = re.search(rf'^  {target}:\n((?:    .*\n|\n)+)', project, re.M)
                self.assertIsNotNone(section)
                bundle_id = re.search(r'PRODUCT_BUNDLE_IDENTIFIER: (\S+)', section[1])
                self.assertIsNotNone(bundle_id)
                self.assertEqual(bundle_id[1], expected)

    def test_build_number_can_be_overridden(self):
        """A literal here ignores the release workflow's build number and the upload is rejected."""
        for platform in ('iOS', 'tvOS'):
            with self.subTest(platform=platform):
                with (ROOT / 'Apps' / platform / 'Info.plist').open('rb') as handle:
                    info = plistlib.load(handle)
                self.assertEqual(info['CFBundleVersion'], '$(CURRENT_PROJECT_VERSION)')
        self.assertIn('CURRENT_PROJECT_VERSION:', (ROOT / 'project.yml').read_text())
        workflow = (ROOT / '.github/workflows/testflight.yml').read_text()
        self.assertEqual(workflow.count('CURRENT_PROJECT_VERSION="$BUILD_NUMBER"'), 2)

    def test_display_names_match_project_and_plists(self):
        """The TV app is OpenScreen TV on the home screen; the iOS app stays OpenScreen."""
        project = (ROOT / 'project.yml').read_text()
        expected = {'OpenScreen': 'OpenScreen', 'OpenScreenTV': 'OpenScreen TV'}
        platforms = {'OpenScreen': 'iOS', 'OpenScreenTV': 'tvOS'}
        for target, display_name in expected.items():
            with self.subTest(target=target):
                section = re.search(rf'^  {target}:\n((?:    .*\n|\n)+)', project, re.M)
                self.assertIsNotNone(section)
                configured = re.search(r'CFBundleDisplayName: (.+)', section[1])
                self.assertIsNotNone(configured)
                self.assertEqual(configured[1].strip(), display_name)
                with (ROOT / 'Apps' / platforms[target] / 'Info.plist').open('rb') as handle:
                    info = plistlib.load(handle)
                self.assertEqual(info['CFBundleDisplayName'], display_name)

    def test_wrong_bundle_id_or_missing_version_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            ios_app = create_valid_bundle(
                Path(tmp),
                name='OpenScreen',
                bundle_id='com.example.wrong',
                license_dir='Licenses',
            )
            self.assertEqual(verify_release.main(['--ios-app', str(ios_app)]), 1)

            write_plist(
                ios_app / 'Info.plist',
                {
                    'CFBundleIdentifier': verify_release.DEFAULT_IOS_BUNDLE_ID,
                    'CFBundleShortVersionString': '',
                    'CFBundleVersion': '1',
                },
            )
            self.assertEqual(verify_release.main(['--ios-app', str(ios_app)]), 1)

    def test_xctest_leak_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            ios_app = create_valid_bundle(
                Path(tmp),
                name='OpenScreen',
                bundle_id=verify_release.DEFAULT_IOS_BUNDLE_ID,
                license_dir='Licenses',
            )
            (ios_app / 'PlugIns' / 'LeakTests.xctest').mkdir(parents=True)
            self.assertEqual(verify_release.main(['--ios-app', str(ios_app)]), 1)


class GenerateProjectPreflightTests(unittest.TestCase):
    def test_missing_xcodegen_fails_before_running(self):
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            deps = repo / 'Dependencies'
            deps.mkdir()
            (deps / 'Package.resolved').write_text('{}')

            called = []
            rc = generate_project.generate_project(
                repo,
                which=lambda _cmd: None,
                run=lambda *args, **kwargs: called.append(args),
            )
            self.assertEqual(rc, 1)
            self.assertEqual(called, [])

    def test_missing_package_resolved_fails_before_running(self):
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            called = []
            rc = generate_project.generate_project(
                repo,
                which=lambda _cmd: '/opt/homebrew/bin/xcodegen',
                run=lambda *args, **kwargs: called.append(args),
            )
            self.assertEqual(rc, 1)
            self.assertEqual(called, [])

    def test_preflight_passes_when_requirements_exist(self):
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            deps = repo / 'Dependencies'
            deps.mkdir()
            (deps / 'Package.resolved').write_text('{"version": 2}')

            called = []
            rc = generate_project.generate_project(
                repo,
                which=lambda _cmd: '/opt/homebrew/bin/xcodegen',
                run=lambda cmd, **kwargs: called.append((cmd, kwargs.get('cwd'))),
            )
            self.assertEqual(rc, 0)
            self.assertEqual(called, [(['xcodegen', 'generate'], repo)])
            copied = repo / 'OpenScreen.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved'
            self.assertTrue(copied.is_file())
            self.assertEqual(copied.read_text(), '{"version": 2}')
