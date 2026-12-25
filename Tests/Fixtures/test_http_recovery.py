"""Real loopback HTTP fixture contracts; these do not qualify AVPlayer recovery."""
import http.client
from http.server import ThreadingHTTPServer
import re
import threading
import unittest
from test_live_playlist import server


class HTTPRecoveryTests(unittest.TestCase):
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

    def test_long_player_page_serves_its_playlist(self):
        status, _, page = self.request('/long')
        self.assertEqual(status, 200)
        self.assertIn(b'src="/media/long.m3u8"', page)
        status, headers, playlist = self.request('/media/long.m3u8')
        self.assertEqual((status, headers['Content-Type']), (200, 'application/vnd.apple.mpegurl'))
        self.assertEqual(playlist, server.long_playlist())

    def request(self, path, method='GET', headers=None):
        connection = http.client.HTTPConnection(*self.http.server_address, timeout=3)
        try:
            connection.request(method, path, headers=headers or {})
            response = connection.getresponse()
            return response.status, dict(response.getheaders()), response.read()
        finally:
            connection.close()

    def test_failure_then_fresh_media_remains_available(self):
        status, _, _ = self.request('/expired.mp4')
        self.assertEqual(status, 403)
        status, headers, data = self.request('/broken.mp4')
        self.assertEqual((status, headers['Content-Type'], data), (200, 'video/mp4', b'not media'))
        status, headers, data = self.request('/media/sample.mp4')
        self.assertEqual((status, headers['Content-Type']), (200, 'video/mp4'))
        self.assertEqual(data, (server.ROOT / 'media/sample.mp4').read_bytes())

    def test_signed_page_renews_its_expired_link_on_reload(self):
        statuses = []
        self.request('/signed?run=a', method='HEAD')
        for _ in range(2):
            page = self.request('/signed?run=a')[2].decode()
            statuses.append(self.request(re.search(r'src="(/media/expiring-long[^"]+)"', page)[1])[0])
        self.assertEqual(statuses, [403, 200])
        self.assertIn(b'Expired link', self.request('/signed?run=b')[2])

    def test_redirect_points_to_owned_playable_fixture(self):
        status, headers, _ = self.request('/redirect')
        self.assertEqual(status, 302)
        self.assertEqual(headers['Location'], '/media/sample.mp4')
        self.assertEqual(self.request(headers['Location'])[0], 200)

    def test_byte_ranges_and_head_support_player_probes(self):
        data = (server.ROOT / 'media/sample.mp4').read_bytes()
        status, headers, body = self.request('/media/sample.mp4', headers={'Range': 'bytes=4-15'})
        self.assertEqual((status, body), (206, data[4:16]))
        self.assertEqual(headers['Content-Range'], f'bytes 4-15/{len(data)}')
        status, headers, body = self.request('/media/sample.mp4', method='HEAD')
        self.assertEqual((status, body, int(headers['Content-Length'])), (200, b'', len(data)))
        self.assertEqual(self.request('/media/sample.mp4', headers={'Range': f'bytes={len(data)}-'})[0], 416)

    def test_session_fixture_rejects_anonymous_receiver(self):
        self.assertEqual(self.request('/session.mp4')[0], 403)
        self.assertEqual(self.request('/session.mp4', headers={'Cookie': 'fixture=authorized'})[0], 200)

    def test_signed_query_preserves_fixture_and_missing_media_is_404(self):
        self.assertEqual(self.request('/media/sample.mp4?token=a%2Fb')[2], self.request('/media/sample.mp4')[2])
        self.assertEqual(self.request('/media/missing.mp4')[0], 404)
        self.assertEqual(self.request('/media/../../Package.swift')[0], 404)
