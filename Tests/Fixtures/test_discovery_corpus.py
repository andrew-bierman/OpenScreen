"""Deterministic loopback HTTP corpus fixtures for discovery edge cases."""
import http.client
from http.server import ThreadingHTTPServer
import threading
import time
import unittest
import unittest.mock
from test_live_playlist import server


class DiscoveryCorpusTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.http = ThreadingHTTPServer(('127.0.0.1', 0), server.Handler)
        cls.thread = threading.Thread(target=cls.http.serve_forever, daemon=True)
        cls.thread.start()

    @classmethod
    def tearDownClass(cls):
        cls.http.shutdown()
        cls.http.server_close()
        cls.thread.join(timeout=2)

    def request(self, path, method='GET', headers=None):
        connection = http.client.HTTPConnection(*self.http.server_address, timeout=3)
        try:
            connection.request(method, path, headers=headers or {})
            response = connection.getresponse()
            return response.status, dict(response.getheaders()), response.read()
        finally:
            connection.close()

    def test_extensionless_stream_serves_expected_mime_and_bytes(self):
        sample = (server.ROOT / 'media/sample.mp4').read_bytes()
        master = (server.ROOT / 'media/master.m3u8').read_bytes()

        status, headers, body = self.request('/stream/extensionless?token=a%2Fb')
        self.assertEqual((status, headers['Content-Type'], body), (200, 'video/mp4', sample))

        status, headers, body = self.request('/stream/extensionless?format=hls&token=a%2Fb')
        self.assertEqual((status, headers['Content-Type'], body), (200, 'application/vnd.apple.mpegurl', master))

        status, headers, body = self.request('/stream/extensionless?format=dash')
        self.assertEqual((status, headers['Content-Type']), (200, 'application/dash+xml'))
        self.assertIn(b'<MPD', body)

    def test_redirect_chain_preserves_encoded_query_to_extensionless_media(self):
        status, headers, _ = self.request('/redirect-chain?token=a%2Fb&v=2')
        self.assertEqual(status, 302)
        self.assertEqual(headers['Location'], '/redirect-hop?token=a%2Fb&v=2')

        status, headers, _ = self.request(headers['Location'])
        self.assertEqual(status, 307)
        self.assertEqual(headers['Location'], '/stream/extensionless?token=a%2Fb&v=2')

        status, headers, body = self.request(headers['Location'])
        self.assertEqual((status, headers['Content-Type']), (200, 'video/mp4'))
        self.assertEqual(body, (server.ROOT / 'media/sample.mp4').read_bytes())

    def test_expiring_url_enforces_timestamp_boundary(self):
        now = int(time.time())
        self.assertEqual(self.request('/expiring.mp4')[0], 403)
        self.assertEqual(self.request('/expiring.mp4?exp=not-a-number')[0], 403)
        self.assertEqual(self.request(f'/expiring.mp4?exp={now - 10}')[0], 403)

        status, headers, body = self.request(f'/expiring.mp4?exp={now + 120}')
        self.assertEqual((status, headers['Content-Type']), (200, 'video/mp4'))
        self.assertEqual(body, (server.ROOT / 'media/sample.mp4').read_bytes())

    def test_slow_page_arrives_late_with_two_videos(self):
        with unittest.mock.patch.object(server.time, 'sleep') as sleep:
            status, _, body = self.request('/slow')
        sleep.assert_called_once_with(15)
        self.assertEqual((status, body.count(b'<video ')), (200, 2))

    def test_caption_pages_and_tracks(self):
        for code, text in (('en', 'English fixture caption'), ('es', 'Subtítulo de prueba')):
            status, headers, body = self.request(f'/media/captions-{code}.vtt')
            self.assertEqual((status, headers['Content-Type']), (200, 'text/vtt; charset=utf-8'))
            self.assertTrue(body.startswith(b'WEBVTT'))
            self.assertIn(text, body.decode())
        for query, has_source, has_tracks in (('', True, True), ('?late=tracks', True, False), ('?late=source', False, True)):
            markup = self.request('/captioned' + query)[2].split(b'</video>')[0]
            self.assertEqual((b' src="/media/long.m3u8"' in markup, markup.count(b'<track ')),
                             (has_source, 2 if has_tracks else 0), query)
        page = self.request('/captioned-frame')[2]
        self.assertIn(b'src="/media/long.m3u8?plain=1"', page)
        self.assertIn(b'<iframe src="/captioned"', page)
        self.assertNotIn(b'<track', page)
        self.assertIn(b'<video controls playsinline preload="none" style="width:100%" src="/media/long.m3u8"',
                      self.request('/captioned-frame?same')[2])

    def test_remote_page_has_three_long_videos(self):
        self.assertEqual(self.request('/remote')[2].count(b'<iframe '), 3)
        for number, tracks in ((1, 2), (2, 0), (3, 0)):
            page = self.request(f'/remote?video={number}')[2]
            self.assertIn(f'<title>Remote video {number}</title>'.encode(), page)
            self.assertEqual((page.count(b'<video '), page.count(b'<track ')), (1, tracks))
        for query, segments in (('', 60), ('?loops=150&video=2', 600), ('?loops=9999', 600), ('?loops=x', 60)):
            self.assertEqual(self.request('/media/long.m3u8' + query)[2].count(b'#EXTINF'), segments, query)

    def test_corpus_html_pages_include_extensionless_and_multi_embed_patterns(self):
        status, headers, body = self.request('/extensionless')
        self.assertEqual(status, 200)
        self.assertIn('text/html', headers['Content-Type'])
        self.assertIn(b'/stream/extensionless?format=hls&token=a%2Fb', body)

        status, headers, body = self.request('/embeds')
        self.assertEqual(status, 200)
        self.assertIn('text/html', headers['Content-Type'])
        self.assertIn(b'<video src=""', body)
        self.assertIn(b'srcdoc=', body)
        self.assertIn(b'blob:https://fixture.test/mse-demo', body)


if __name__ == '__main__':
    unittest.main()
