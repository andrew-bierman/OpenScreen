"""Check the committed ASC exports without installing Pillow or booting devices."""
import json
from pathlib import Path
import struct
import unittest


ROOT = Path(__file__).resolve().parents[2]


class ScreenshotTests(unittest.TestCase):
    def test_framed_exports(self):
        spec = json.loads((ROOT / 'scripts/screenshots.json').read_text())
        exports = ROOT / 'docs/app-store/screenshots'
        sizes = {'iphone-6-9': (1320, 2868), 'ipad-13': (2064, 2752), 'tvos': (1920, 1080)}
        self.assertEqual(set(spec['targets']), set(sizes))
        for key, target in spec['targets'].items():
            with self.subTest(target=key):
                self.assertEqual((target['width'], target['height']), sizes[key])
                slides = target.get('slides', spec['slides'])
                self.assertTrue(slides)
                self.assertCountEqual([slide['filename'] for slide in slides],
                                      [p.name for p in (exports / key).glob('*.png')])
                for slide in slides:
                    with (exports / key / slide['filename']).open('rb') as image:
                        self.assertEqual(image.read(16), b'\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR')
                        # 8-bit truecolor, no alpha channel.
                        self.assertEqual(struct.unpack('>IIBB', image.read(10)), (*sizes[key], 8, 2))
