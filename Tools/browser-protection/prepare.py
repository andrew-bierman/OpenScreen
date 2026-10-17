#!/usr/bin/env python3
"""Build only upstream DDG elementHiding; downloads and outputs remain external."""
from pathlib import Path
import os
import argparse
import shutil
import hashlib
import json
import subprocess
import tarfile
import urllib.request

ROOT = Path(__file__).resolve().parent
REVISION = '94ec06d082bd42c07b1b06649fc420d9bc98c0ea'
UPSTREAM = ROOT / '.upstream'
CACHE = ROOT / '.cache'
UPSTREAM.mkdir(exist_ok=True)
CACHE.mkdir(exist_ok=True)
archive = UPSTREAM / 'ddg.tar.gz'
source = UPSTREAM / f'content-scope-scripts-{REVISION}'
if not archive.exists():
    urllib.request.urlretrieve(f'https://codeload.github.com/duckduckgo/content-scope-scripts/tar.gz/{REVISION}', archive)
if hashlib.sha256(archive.read_bytes()).hexdigest() != '8f07de20ea2ad9140ce7f2a29c50f78a1dc216c8c9b1d761f0124bef6a83e785':
    raise SystemExit('Pinned upstream archive checksum mismatch')
if not source.exists():
    with tarfile.open(archive) as bundle:
        bundle.extractall(UPSTREAM, filter='data')
# Some upstream lockfile entries use public GitHub SSH URLs. Keep this build
# reproducible on clean CI without a developer SSH identity or global Git edits.
build_environment = dict(os.environ, GIT_CONFIG_COUNT='2',
    GIT_CONFIG_KEY_0='url.https://github.com/.insteadOf', GIT_CONFIG_VALUE_0='ssh://git@github.com/',
    GIT_CONFIG_KEY_1='url.https://github.com/.insteadOf', GIT_CONFIG_VALUE_1='git@github.com:')
subprocess.run(['npm', 'ci', '--ignore-scripts', '--no-audit', '--no-fund', '--cache', str(CACHE / 'npm')], cwd=source, env=build_environment, check=True)
# The selected feature does not need tracker classification. Do not fetch the
# upstream bundler's live/unpinned tracker data or unrelated privacy config.
(source / 'build').mkdir(exist_ok=True)
(source / 'build/tracker-lookup.json').write_text('{}')
script = """
import {bundle} from './scripts/utils/build.js';
import {writeFileSync} from 'node:fs';
const output = await bundle({scriptPath:'entry-points/apple.js', platform:'apple', featureNames:['elementHiding']});
writeFileSync('../../../.cache/elementHiding.js', output);
"""
subprocess.run(['node', '--input-type=module', '-'], input=script, text=True, cwd=source / 'injected', check=True)
feature = json.loads((source / 'node_modules/@duckduckgo/privacy-configuration/features/element-hiding.json').read_text())
feature.pop('_meta', None)
feature['state'] = 'enabled'
(CACHE / 'elementHiding-config.json').write_text(json.dumps({'unprotectedTemporary': [], 'features': {'elementHiding': feature}}, sort_keys=True, separators=(',', ':')))
notices = '\n\n'.join((source / item).read_text() for item in ['LICENSE.md', 'node_modules/immutable-json-patch/LICENSE.md', 'node_modules/urlpattern-polyfill/LICENSE', 'node_modules/@duckduckgo/privacy-configuration/LICENSE'])
(CACHE / 'elementHiding-LICENSES.txt').write_text(notices)
artifact = CACHE / 'elementHiding.js'
print(json.dumps({'revision': REVISION, 'bytes': artifact.stat().st_size, 'sha256': hashlib.sha256(artifact.read_bytes()).hexdigest()}, indent=2))

parser = argparse.ArgumentParser()
parser.add_argument('--check', action='store_true')
args = parser.parse_args()
repo = ROOT.parent.parent
outputs = {
    CACHE / 'elementHiding.js': repo / 'Apps/iOS/Resources/ElementHiding.js',
    CACHE / 'elementHiding-config.json': repo / 'Apps/iOS/Resources/element-hiding-config.json',
    CACHE / 'elementHiding-LICENSES.txt': repo / 'Licenses/browser-protection/LICENSES.txt',
}
for generated, destination in outputs.items():
    if args.check:
        if generated.read_bytes() != destination.read_bytes():
            raise SystemExit(f'Generated artifact differs: {destination.name}')
    else:
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(generated, destination)
manifest_path = repo / 'Apps/iOS/Resources/element-hiding-manifest.json'
manifest = {
    'upstream': 'https://github.com/duckduckgo/content-scope-scripts',
    'revision': REVISION,
    'feature': 'elementHiding',
    'privacy_configuration_revision': '2bfddfb3f2d7d7159539aa59046d2579ef829e8f',
    'assets': {destination.name: hashlib.sha256(generated.read_bytes()).hexdigest() for generated, destination in outputs.items()},
    'notes': ['Only upstream elementHiding selected', 'No live configuration fetch or tracker lookup', 'Upstream settings/exceptions preserved; feature enabled explicitly', 'Finite compatibility rechecks; top document only'],
}
manifest_bytes = (json.dumps(manifest, indent=2) + '\n').encode()
if args.check:
    if manifest_path.read_bytes() != manifest_bytes:
        raise SystemExit('Protection manifest differs from pinned build')
else:
    manifest_path.write_bytes(manifest_bytes)
print('Production protection assets match pinned upstream build.')
