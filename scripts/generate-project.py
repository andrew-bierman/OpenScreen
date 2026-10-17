#!/usr/bin/env python3
"""Generate Xcode project and restore the reviewed Swift package resolution."""
from pathlib import Path
import shutil
import subprocess

repo = Path(__file__).resolve().parents[1]
subprocess.run(['xcodegen', 'generate'], cwd=repo, check=True)
resolution = repo / 'OpenScreen.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved'
resolution.parent.mkdir(parents=True, exist_ok=True)
shutil.copyfile(repo / 'Dependencies/Package.resolved', resolution)
