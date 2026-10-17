#!/usr/bin/env python3
"""Reproduce bundled WebKit rules from checked-in, attributed upstream snapshots."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import urllib.request

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent
SOURCES = [('easylist', 'https://easylist.to/easylist/easylist.txt'),
           ('easyprivacy', 'https://easylist.to/easylist/easyprivacy.txt')]
REVISION = '6028a6d5735f1e81346eeef73c194c7240035248'

def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--refresh', action='store_true', help='Explicitly fetch current upstream snapshots; review all generated changes and licensing')
    parser.add_argument('--check', action='store_true', help='Regenerate in external target dir and fail on bundle drift')
    args = parser.parse_args()
    if args.check and args.refresh:
        parser.error('--check and --refresh are mutually exclusive')
    env = os.environ.copy()
    local = HERE / '.toolchain'
    if not shutil.which('cargo') and (local / 'cargo/bin/cargo').exists():
        env.update(CARGO_HOME=str(local / 'cargo'), RUSTUP_HOME=str(local / 'rustup'))
        env['PATH'] = str(local / 'cargo/bin') + os.pathsep + env['PATH']
    env['CARGO_TARGET_DIR'] = str(HERE / 'target')
    if args.refresh:
        for name, url in SOURCES:
            request = urllib.request.Request(url, headers={'User-Agent': 'OpenScreen-filter-builder/0.1'})
            with urllib.request.urlopen(request, timeout=60) as response:
                data = response.read(16_000_001)
            if len(data) > 16_000_000 or not data.startswith(b'[Adblock Plus'):
                raise RuntimeError('Unexpected or excessive list response')
            (HERE / 'inputs' / f'{name}.txt').write_bytes(data)
    existing_manifest = ROOT / 'Apps/iOS/Resources/filter-manifest.json'
    if not args.refresh and existing_manifest.exists():
        pinned = json.loads(existing_manifest.read_text())
        for source in pinned['sources']:
            if digest(ROOT / source['path']) != source['sha256']:
                raise RuntimeError('Input snapshot hash differs from manifest; restore snapshot or explicitly refresh')
    (HERE / 'target').mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='generation-', dir=HERE / 'target') as temp:
        temp = Path(temp)
        rules, stats = temp / 'blocker.json', temp / 'conversion.json'
        subprocess.run(['cargo', 'run', '--locked', '--release', '--manifest-path', str(HERE / 'Cargo.toml'), '--', str(rules), str(stats),
                        *[str(HERE / 'inputs' / f'{name}.txt') for name, _ in SOURCES]], cwd=HERE, env=env, check=True)
        sources = []
        for name, url in SOURCES:
            path = HERE / 'inputs' / f'{name}.txt'
            text = path.read_text()
            def header(key):
                match = re.search(r'^! ' + re.escape(key) + r': (.*)$', text, re.M)
                return match.group(1) if match else None
            sources.append(dict(name=name, url=url, path=str(path.relative_to(ROOT)), sha256=digest(path),
                                version=header('Version'), last_modified=header('Last modified'), upstream_commit=header('Commit'),
                                license='CC-BY-SA-3.0-or-later', attribution='EasyList authors; https://easylist.to/'))
        manifest = dict(schema_version=1, converter=dict(name='Brave adblock-rust', version='0.13.3',
                        repository='https://github.com/brave/adblock-rust', revision=REVISION, license='MPL-2.0',
                        rust='1.90.0', cargo_lock_sha256=digest(HERE / 'Cargo.lock')),
                        sources=sources, conversion=json.loads(stats.read_text()),
                        output=dict(path='Apps/iOS/Resources/blocker.json', sha256=digest(rules), license='CC-BY-SA-3.0-or-later'),
                        limitations=['Safari conversion is incomplete; see conversion failure counts.',
                                      'No scriptlet execution, HTML rewriting, response interception or DRM bypass.',
                                      'WebKit compilation and physical-device effectiveness require separate runtime evidence.'])
        manifest_path = temp / 'filter-manifest.json'
        manifest_path.write_text(json.dumps(manifest, indent=2, ensure_ascii=True) + '\n')
        for generated in [rules, manifest_path]:
            output = ROOT / 'Apps/iOS/Resources' / generated.name
            if args.check:
                if not output.exists() or generated.read_bytes() != output.read_bytes():
                    raise RuntimeError(f'Generated artifact differs: {output.relative_to(ROOT)}')
            else:
                shutil.copyfile(generated, output)
        print(json.dumps(manifest['conversion'], indent=2))
        print('bundle SHA-256:', manifest['output']['sha256'])

if __name__ == '__main__':
    main()
