"""Check that the Demo Setup clips named in Swift exist and are bundled with both apps."""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[2]
MEDIA = ROOT / 'Apps' / 'DemoMedia'


class DemoMediaTests(unittest.TestCase):
    def test_swift_clips_match_the_bundled_files(self):
        source = (ROOT / 'Sources/CastCore/DemoMedia.swift').read_text()
        names = set(re.findall(r'case \w+ = "(demo-[a-z]+)"', source))
        self.assertEqual(len(names), 4)
        # Everything in the folder ships in the apps, so it must hold nothing else.
        self.assertEqual({path.name for path in MEDIA.iterdir()}, {f'{name}.mp4' for name in names})

    def test_clips_are_small_fast_start_mp4_files(self):
        for path in MEDIA.glob('*.mp4'):
            with self.subTest(clip=path.name):
                data = path.read_bytes()
                self.assertEqual(data[4:8], b'ftyp')
                self.assertLess(data.index(b'moov'), data.index(b'mdat'))
                self.assertLess(len(data), 3_000_000)

    def test_both_apps_bundle_the_clips(self):
        project = (ROOT / 'project.yml').read_text()
        for target in ('OpenScreen', 'OpenScreenTV'):
            with self.subTest(target=target):
                section = re.search(rf'^  {target}:\n((?:    .*\n|\n)+)', project, re.M)
                self.assertIsNotNone(section)
                self.assertIn('      - path: Apps/DemoMedia\n        buildPhase: resources\n', section[1])


if __name__ == '__main__':
    unittest.main()
