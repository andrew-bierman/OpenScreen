"""The looping owned live fixture must preserve HLS identity across reloads."""
import importlib.util
from pathlib import Path
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('fixture_server', Path(__file__).resolve().parents[2] / 'scripts/serve-fixtures.py')
server = importlib.util.module_from_spec(spec)
spec.loader.exec_module(server)


def playlist_at(sequence):
    # Capture the real handler response; this also characterizes the old inline implementation.
    handler = object.__new__(server.Handler)
    handler.path = '/media/live.m3u8'
    handler.headers = {}
    result = []
    handler.send_bytes = lambda status, data, mime, body: result.append(data.decode())
    with patch.object(server.time, 'monotonic', return_value=server.START + sequence * 2):
        handler.respond(True)
    return result[0]


def parse(text):
    sequence = 0
    discontinuity = 0
    duration = 0
    target = 0
    segments = {}
    for line in text.splitlines():
        if line.startswith('#EXT-X-MEDIA-SEQUENCE:'):
            sequence = int(line.split(':')[1])
        elif line.startswith('#EXT-X-DISCONTINUITY-SEQUENCE:'):
            discontinuity = int(line.split(':')[1])
        elif line == '#EXT-X-DISCONTINUITY':
            discontinuity += 1
        elif line.startswith('#EXT-X-TARGETDURATION:'):
            target = int(line.split(':')[1])
        elif line.startswith('#EXTINF:'):
            duration += float(line.split(':')[1].rstrip(','))
        elif line and not line.startswith('#'):
            segments[sequence] = (line, discontinuity)
            sequence += 1
    return target, duration, segments


class LivePlaylistTests(unittest.TestCase):
    def test_sliding_window_retains_at_least_three_target_durations(self):
        for sequence in range(100):
            target, duration, _ = parse(playlist_at(sequence))
            self.assertGreaterEqual(duration, target * 3)

    def test_window_retains_ten_segments_for_slow_runners(self):
        for sequence in range(100):
            _, duration, segments = parse(playlist_at(sequence))
            self.assertGreaterEqual(duration, 20)
            self.assertIn(sequence + 6, segments)

    def test_overlapping_segments_keep_discontinuity_identity(self):
        previous = {}
        for sequence in range(100):
            _, _, current = parse(playlist_at(sequence))
            for number in previous.keys() & current.keys():
                self.assertEqual(previous[number], current[number], f'segment {number}')
            previous = current

    def test_absolute_segment_urls_and_discontinuities_follow_actual_loop(self):
        for sequence in range(100):
            _, _, segments = parse(playlist_at(sequence))
            for number, (uri, discontinuity) in segments.items():
                self.assertEqual(uri, f'live-segment/{number}.ts')
                self.assertEqual(discontinuity, number // 4)

    def test_absolute_segments_serve_the_owned_bytes(self):
        for number in (0, 3, 4, 5, 101):
            handler = object.__new__(server.Handler)
            handler.path = f'/media/live-segment/{number}.ts'
            handler.headers = {}
            result = []
            handler.send_bytes = lambda status, data, mime, body: result.append((status, data, mime))
            handler.respond(True)
            self.assertEqual(result, [(200, (server.ROOT / 'media' / f'segment{number % 4:02}.ts').read_bytes(), 'video/mp2t')])

    def test_stall_playlist_serves_early_segments_and_hangs_later_ones(self):
        text = server.stall_playlist().decode()
        self.assertNotIn('#EXT-X-ENDLIST', text)
        _, duration, segments = parse(text)
        self.assertEqual(duration, 8)
        for number in range(3):
            handler = object.__new__(server.Handler)
            handler.path = f'/media/stall-segment/{number}.ts'
            handler.headers = {}
            result = []
            handler.send_bytes = lambda status, data, mime, body: result.append((status, data, mime))
            handler.respond(True)
            self.assertEqual(result, [(200, (server.ROOT / 'media' / f'segment{number:02}.ts').read_bytes(), 'video/mp2t')])
        handler = object.__new__(server.Handler)
        handler.path = '/media/stall-segment/3.ts'
        handler.headers = {}
        slept = []
        with patch.object(server.time, 'sleep', side_effect=slept.append):
            handler.respond(True)
        self.assertEqual(slept, [600])

    def test_stall_vod_playlist_serves_early_segments_and_stalls_later_segment_once(self):
        result = []
        handler = object.__new__(server.Handler)
        handler.path = '/media/stall-vod.m3u8?run=unit'
        handler.headers = {}
        handler.send_bytes = lambda status, data, mime, body: result.append((status, data, mime))
        handler.respond(True)
        self.assertEqual(result[0][0], 200)
        self.assertEqual(result[0][2], 'application/vnd.apple.mpegurl')
        text = result[0][1].decode()
        self.assertTrue(text.endswith('#EXT-X-ENDLIST\n'))
        _, duration, segments = parse(text)
        self.assertEqual(duration, 8)
        for number, (uri, _) in segments.items():
            self.assertEqual(uri, f'stall-vod-segment/{number}.ts?run=unit')
        self.assertIn('stall-vod-segment/2.ts?run=unit', text)
        with patch.object(server, 'STALL_VOD_SEEN', set()):
            handler = object.__new__(server.Handler)
            handler.path = '/media/stall-vod-segment/0.ts?run=unit'
            handler.headers = {}
            result = []
            handler.send_bytes = lambda status, data, mime, body: result.append((status, data, mime))
            handler.respond(True)
            self.assertEqual(result, [(200, (server.ROOT / 'media' / 'segment00.ts').read_bytes(), 'video/mp2t')])

            handler = object.__new__(server.Handler)
            handler.path = '/media/stall-vod-segment/2.ts?run=unit'
            handler.headers = {}
            result = []
            handler.send_bytes = lambda status, data, mime, body: result.append((status, data, mime))
            slept = []
            with patch.object(server.time, 'sleep', side_effect=slept.append):
                handler.respond(True)
            self.assertEqual(slept, [600])
            self.assertEqual(result, [])

            handler = object.__new__(server.Handler)
            handler.path = '/media/stall-vod-segment/2.ts?run=unit'
            handler.headers = {}
            result = []
            handler.send_bytes = lambda status, data, mime, body: result.append((status, data, mime))
            with patch.object(server.time, 'sleep', side_effect=slept.append):
                handler.respond(True)
            self.assertEqual(slept, [600])
            self.assertEqual(result, [(200, (server.ROOT / 'media' / 'segment02.ts').read_bytes(), 'video/mp2t')])

            handler = object.__new__(server.Handler)
            handler.path = '/media/stall-vod-segment/2.ts?run=other'
            handler.headers = {}
            result = []
            handler.send_bytes = lambda status, data, mime, body: result.append((status, data, mime))
            with patch.object(server.time, 'sleep', side_effect=slept.append):
                handler.respond(True)
            self.assertEqual(slept, [600, 600])
            self.assertEqual(result, [])

    def test_long_vod_outlasts_coordinated_controls_and_marks_every_loop(self):
        text = server.long_playlist().decode()
        _, duration, segments = parse(text)
        self.assertEqual(duration, 120)
        self.assertTrue(text.endswith('#EXT-X-ENDLIST\n'))
        for number, (uri, discontinuity) in segments.items():
            self.assertEqual(uri, f'segment{number % 4:02}.ts')
            self.assertEqual(discontinuity, number // 4)


if __name__ == '__main__':
    unittest.main()
