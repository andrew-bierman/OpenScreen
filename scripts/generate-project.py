#!/usr/bin/env python3
"""Generate Xcode project and restore the reviewed Swift package resolution."""
from pathlib import Path
import shutil
import subprocess
import sys


def preflight(repo: Path, *, which=shutil.which) -> list[str]:
    """Validate required tools and inputs before generating the Xcode project."""
    errors: list[str] = []
    if which('xcodegen') is None:
        errors.append(
            'xcodegen is not installed or not on PATH. '
            'Install it (for example: brew install xcodegen) and retry.'
        )
    resolved_src = repo / 'Dependencies/Package.resolved'
    if not resolved_src.is_file():
        errors.append(
            f'missing reviewed Swift package resolution at {resolved_src}.'
        )
    return errors


def generate_project(repo: Path, *, which=shutil.which, run=subprocess.run) -> int:
    """Run preflight checks, generate OpenScreen.xcodeproj, and restore Package.resolved."""
    errors = preflight(repo, which=which)
    if errors:
        for error in errors:
            print(f'error: {error}', file=sys.stderr)
        return 1

    run(['xcodegen', 'generate'], cwd=repo, check=True)
    resolution = repo / 'OpenScreen.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved'
    resolution.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(repo / 'Dependencies/Package.resolved', resolution)
    return 0


def main() -> int:
    repo = Path(__file__).resolve().parents[1]
    return generate_project(repo)


if __name__ == '__main__':
    raise SystemExit(main())
