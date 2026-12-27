#!/usr/bin/env python3
"""Verify built iOS and tvOS .app bundles before release packaging."""
import argparse
from dataclasses import dataclass
from pathlib import Path
import plistlib
import sys
from xml.parsers.expat import ExpatError


DEFAULT_IOS_BUNDLE_ID = 'com.biermancollective.openscreen.app'
DEFAULT_TVOS_BUNDLE_ID = 'com.biermancollective.openscreen.app'


@dataclass(frozen=True)
class BundleSpec:
    name: str
    bundle_id: str
    license_dirs: tuple[str, ...]


def validate_plist_file(path: Path, label: str) -> tuple[dict | None, str | None]:
    if not path.is_file():
        return None, f'missing {label} at {path}'
    if path.stat().st_size == 0:
        return None, f'empty {label} at {path}'
    try:
        with path.open('rb') as handle:
            data = plistlib.load(handle)
    # Malformed XML raises ExpatError, which is not a ValueError.
    except (plistlib.InvalidFileException, ExpatError, OSError, ValueError) as exc:
        return None, f'invalid {label} at {path}: {exc}'
    if not isinstance(data, dict):
        return None, f'unexpected {label} root type at {path}'
    return data, None


def verify_app_bundle(
    app_path: Path,
    spec: BundleSpec,
    *,
    expected_short_version: str | None = None,
    expected_bundle_version: str | None = None,
) -> list[str]:
    """Return a list of validation errors for a built .app bundle."""
    errors: list[str] = []
    if not app_path.is_dir():
        return [f'{spec.name}: bundle directory does not exist: {app_path}']

    info, info_err = validate_plist_file(app_path / 'Info.plist', 'Info.plist')
    if info_err:
        errors.append(f'{spec.name}: {info_err}')
    elif info is not None:
        bundle_id = info.get('CFBundleIdentifier')
        if bundle_id != spec.bundle_id:
            errors.append(
                f'{spec.name}: expected CFBundleIdentifier {spec.bundle_id!r}, got {bundle_id!r}'
            )

        short_version = info.get('CFBundleShortVersionString')
        if not isinstance(short_version, str) or not short_version.strip():
            errors.append(f'{spec.name}: missing or empty CFBundleShortVersionString')
        elif expected_short_version is not None and short_version != expected_short_version:
            errors.append(
                f'{spec.name}: expected CFBundleShortVersionString '
                f'{expected_short_version!r}, got {short_version!r}'
            )

        bundle_version = info.get('CFBundleVersion')
        if not isinstance(bundle_version, str) or not bundle_version.strip():
            errors.append(f'{spec.name}: missing or empty CFBundleVersion')
        elif expected_bundle_version is not None and bundle_version != expected_bundle_version:
            errors.append(
                f'{spec.name}: expected CFBundleVersion '
                f'{expected_bundle_version!r}, got {bundle_version!r}'
            )

    _, privacy_err = validate_plist_file(
        app_path / 'PrivacyInfo.xcprivacy', 'PrivacyInfo.xcprivacy'
    )
    if privacy_err:
        errors.append(f'{spec.name}: {privacy_err}')

    license_file = app_path / 'LICENSE'
    if not license_file.is_file() or license_file.stat().st_size == 0:
        errors.append(f'{spec.name}: missing or empty LICENSE at {license_file}')

    license_dir_found = False
    for rel_dir in spec.license_dirs:
        candidate = app_path / rel_dir
        if candidate.is_dir():
            files = [p for p in candidate.rglob('*') if p.is_file() and p.stat().st_size > 0]
            if files:
                license_dir_found = True
                break
    if not license_dir_found:
        expected_dirs = ' or '.join(spec.license_dirs)
        errors.append(
            f'{spec.name}: missing non-empty license notices directory ({expected_dirs})'
        )

    assets_car = app_path / 'Assets.car'
    if not assets_car.is_file() or assets_car.stat().st_size == 0:
        errors.append(f'{spec.name}: missing or empty Assets.car at {assets_car}')

    xctest_leaks = sorted(str(p.relative_to(app_path)) for p in app_path.rglob('*.xctest'))
    if xctest_leaks:
        errors.append(
            f'{spec.name}: unexpected .xctest bundle(s) inside app: {", ".join(xctest_leaks)}'
        )

    return errors


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description='Validate built OpenScreen iOS and tvOS .app bundles.'
    )
    parser.add_argument('--ios-app', type=Path, help='Path to built OpenScreen.app')
    parser.add_argument('--tvos-app', type=Path, help='Path to built OpenScreenTV.app')
    parser.add_argument(
        '--ios-bundle-id',
        default=DEFAULT_IOS_BUNDLE_ID,
        help=f'Expected iOS CFBundleIdentifier (default: {DEFAULT_IOS_BUNDLE_ID})',
    )
    parser.add_argument(
        '--tvos-bundle-id',
        default=DEFAULT_TVOS_BUNDLE_ID,
        help=f'Expected tvOS CFBundleIdentifier (default: {DEFAULT_TVOS_BUNDLE_ID})',
    )
    parser.add_argument(
        '--expected-short-version',
        help='Optional expected CFBundleShortVersionString for checked bundles',
    )
    parser.add_argument(
        '--expected-bundle-version',
        help='Optional expected CFBundleVersion for checked bundles',
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    if args.ios_app is None and args.tvos_app is None:
        print('error: pass at least one of --ios-app or --tvos-app', file=sys.stderr)
        return 2

    targets: list[tuple[Path, BundleSpec]] = []
    if args.ios_app is not None:
        targets.append(
            (
                args.ios_app,
                BundleSpec(
                    name='OpenScreen',
                    bundle_id=args.ios_bundle_id,
                    license_dirs=('Licenses',),
                ),
            )
        )
    if args.tvos_app is not None:
        targets.append(
            (
                args.tvos_app,
                BundleSpec(
                    name='OpenScreenTV',
                    bundle_id=args.tvos_bundle_id,
                    license_dirs=('pairing', 'Licenses/pairing', 'Licenses'),
                ),
            )
        )

    all_errors: list[str] = []
    for app_path, spec in targets:
        errors = verify_app_bundle(
            app_path,
            spec,
            expected_short_version=args.expected_short_version,
            expected_bundle_version=args.expected_bundle_version,
        )
        if errors:
            all_errors.extend(errors)
        else:
            print(f'OK: {spec.name} ({app_path})')

    if all_errors:
        for err in all_errors:
            print(f'error: {err}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
