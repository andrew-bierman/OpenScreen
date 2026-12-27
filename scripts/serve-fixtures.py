#!/usr/bin/env python3
"""Owned media fixtures. Local by default; --lan explicitly exposes authorized media to TVs."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit
import argparse, re, threading, time
ROOT = Path(__file__).resolve().parents[1] / 'Fixtures'
START = time.monotonic()
SLOW_SEEN = set()
SLOW_LOCK = threading.Lock()
STALL_VOD_SEEN = set()
STALL_VOD_LOCK = threading.Lock()
SIGNED_SEEN = set()
SIGNED_LOCK = threading.Lock()
def live_playlist(sequence):
    """Loop owned VOD bytes, preserving HLS identity as the ten-segment live window slides."""
    # RFC 8216 §6.2.2: retain >=3 target durations and count removed discontinuities.
    lines = ['#EXTM3U', '#EXT-X-VERSION:3', '#EXT-X-TARGETDURATION:2',
             f'#EXT-X-MEDIA-SEQUENCE:{sequence}',
             f'#EXT-X-DISCONTINUITY-SEQUENCE:{max(0, (sequence - 1) // 4)}']
    for number in range(sequence, sequence + 10):
        # The copied four-segment VOD has continuous timestamps until its next loop.
        if number > 0 and number % 4 == 0:
            lines.append('#EXT-X-DISCONTINUITY')
        lines += ['#EXTINF:2.0,', f'live-segment/{number}.ts']
    return ('\n'.join(lines) + '\n').encode()
def stall_playlist():
    """Live playlist whose first segments play and whose next segment never arrives."""
    lines = ['#EXTM3U', '#EXT-X-VERSION:3', '#EXT-X-TARGETDURATION:2', '#EXT-X-MEDIA-SEQUENCE:0']
    for number in range(4):
        lines += ['#EXTINF:2.0,', f'stall-segment/{number}.ts']
    return ('\n'.join(lines) + '\n').encode()
def stall_vod_playlist(query=''):
    """VOD playlist whose early segments play and whose next segment stalls once per run."""
    suffix = f'?{query}' if query else ''
    lines = ['#EXTM3U', '#EXT-X-VERSION:3', '#EXT-X-TARGETDURATION:2', '#EXT-X-PLAYLIST-TYPE:VOD', '#EXT-X-MEDIA-SEQUENCE:0']
    for number in range(4):
        lines += ['#EXTINF:2.0,', f'stall-vod-segment/{number}.ts{suffix}']
    return ('\n'.join(lines) + '\n#EXT-X-ENDLIST\n').encode()
def long_playlist(loops=15):
    """VOD of eight seconds a loop from the same owned segments, so slow simulators can pause before it ends."""
    lines = ['#EXTM3U', '#EXT-X-VERSION:3', '#EXT-X-TARGETDURATION:2', '#EXT-X-PLAYLIST-TYPE:VOD']
    for number in range(loops * 4):
        if number and number % 4 == 0:
            lines.append('#EXT-X-DISCONTINUITY')
        lines += ['#EXTINF:2.0,', f'segment{number % 4:02}.ts']
    return ('\n'.join(lines) + '\n#EXT-X-ENDLIST\n').encode()
PAGE = b'''<!doctype html><meta name="viewport" content="width=device-width"><title>OpenScreen test cinema</title>
<style>body{font:18px system-ui;margin:24px;background:#f4f6f8;color:#172434}video{width:100%;max-width:640px}button,a{display:inline-block;margin:8px;padding:12px}</style>
<h1>Test cinema</h1><p>Original synthetic video. No third-party tracking or media.</p>
<video controls playsinline preload="metadata" src="/media/sample.mp4"></video>
<p><a href="/hls">HLS adaptive player</a><a href="/dynamic">Dynamic player</a><a href="/embedded">Embedded player</a><a href="/live">Live HLS</a></p>
<p><a href="/redirect">Redirect video</a><a href="/expired.mp4">Expired source</a><a href="/broken.mp4">Broken source</a><a target="_blank" href="/">Intentional new window</a></p>
<button onclick="window.open('/popup')">Attempt a pop-up</button>
<script src="/advertising/banner.js"></script>'''
class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_): pass # Never log signed fixture URLs/cookies.
    def do_HEAD(self): self.respond(False)
    def do_GET(self): self.respond(True)
    def respond(self, body):
        parts = urlsplit(self.path)
        path = parts.path
        query = parse_qs(parts.query, keep_blank_values=True)
        if path == '/redirect':
            self.send_response(302); self.send_header('Location', '/media/sample.mp4'); self.end_headers(); return
        if path == '/redirect-chain':
            suffix = f'?{parts.query}' if parts.query else '?hop=1'
            self.send_response(302); self.send_header('Location', f'/redirect-hop{suffix}'); self.end_headers(); return
        if path == '/redirect-hop':
            suffix = f'?{parts.query}' if parts.query else ''
            self.send_response(307); self.send_header('Location', f'/stream/extensionless{suffix}'); self.end_headers(); return
        if path == '/expiring.mp4':
            try: exp = int(query.get('exp', [''])[0])
            except ValueError: exp = -1
            if exp < int(time.time()):
                self.send_bytes(403,b'Source expired or missing expiry','text/plain',body); return
            path='/media/sample.mp4'
        if path == '/media/expiring-long.m3u8':
            try: exp = int(query.get('exp', [''])[0])
            except ValueError: exp = -1
            if exp < int(time.time()):
                self.send_bytes(403,b'Source expired or missing expiry','text/plain',body); return
            path='/media/long.m3u8'
        if path == '/expired.mp4' or (path == '/session.mp4' and 'fixture=authorized' not in self.headers.get('Cookie','')):
            self.send_bytes(403,b'Source expired or session required','text/plain',body); return
        if path == '/session.mp4': path='/media/sample.mp4'
        if path == '/stream/extensionless':
            fmt = query.get('format', ['mp4'])[0]
            if fmt == 'hls':
                self.send_bytes(200,(ROOT / 'media/master.m3u8').read_bytes(),'application/vnd.apple.mpegurl',body); return
            if fmt == 'dash':
                self.send_bytes(200,b'<?xml version="1.0"?><MPD xmlns="urn:mpeg:dash:schema:mpd:2011"></MPD>','application/dash+xml',body); return
            self.send_bytes(200,(ROOT / 'media/sample.mp4').read_bytes(),'video/mp4',body); return
        if path == '/broken.mp4': self.send_bytes(200,b'not media','video/mp4',body); return
        if path in ['/advertising/banner.js', '/vendor/doubleclick.min.js']: self.send_bytes(200,b'window.fixtureAdvertisementLoaded = true','text/javascript',body); return
        if path == '/popup': self.send_bytes(200,b'<title>Unwanted window</title><h1>Pop-up fixture</h1>','text/html',body); return
        if path == '/unfinished-redirect':
            self.send_response(302); self.send_header('Location', '/unfinished'); self.end_headers(); return
        if path == '/unfinished': self.send_unfinished_page(body); return
        if path == '/': data=PAGE
        elif path == '/discovery': data=b"""<!doctype html><title>Authorized fixture</title><video src='/media/sample.mp4?token=one'></video><video src='/media/sample.mp4?token=one'></video><video src='/media/sample.mp4?token=two'></video><iframe srcdoc="<video src='/media/master.m3u8'></video>"></iframe><script>setTimeout(()=>{let v=document.createElement('video');v.src='/media/sample.mp4?dynamic=1';document.body.append(v)},100)</script>"""
        elif path == '/multiview': data=('<!doctype html><meta name="viewport" content="width=device-width"><title>Multiview fixtures</title><h1>Four original live streams</h1>' + ''.join(f'<p>Fixture stream {n+1}</p><video controls playsinline preload="none" style="width:100%;max-width:320px" src="/media/live.m3u8?view={n}"></video>' for n in range(4))).encode()
        elif path == '/element-hiding': data=b"""<!doctype html><meta name="viewport" content="width=device-width"><title>Maintained cleanup fixture</title><main><div id="empty-ad" class="ad-container--leaderboard"></div><section><div id="video-ad" class="ad-container--leaderboard"><video controls playsinline preload="metadata" src="/media/sample.mp4"></video></div></section><p>Original media fixture</p></main>"""
        elif path == '/production-protection': data=PAGE.replace(b'/advertising/banner.js',b'/vendor/doubleclick.min.js')
        elif path == '/hls': data=PAGE.replace(b'/media/sample.mp4',b'/media/master.m3u8')
        elif path == '/live': data=PAGE.replace(b'/media/sample.mp4',b'/media/live.m3u8')
        elif path == '/dynamic': data=PAGE.replace(b'<video controls playsinline preload="metadata" src="/media/sample.mp4"></video>', b'<div id="mount"></div><script>setTimeout(()=>{let v=document.createElement("video");v.controls=true;v.src="/media/sample.mp4?dynamic=1";document.querySelector("#mount").append(v)},500)</script>')
        elif path == '/long': data=PAGE.replace(b'/media/sample.mp4',b'/media/long.m3u8')
        elif path == '/captioned':
            # ?late=tracks or ?late=source delays that part, so either can reach the app first.
            late = query.get('late', [''])[0]
            source = ' src="/media/long.m3u8"' if late != 'source' else ''
            tracks = ''.join(f'<track kind="captions" srclang="{code}" label="{name}" src="/media/captions-{code}.vtt">'
                             for code, name in (('en', 'English'), ('es', 'Spanish')))
            change = {'tracks': f"v.insertAdjacentHTML('beforeend', '{tracks}')", 'source': "v.src = '/media/long.m3u8'"}.get(late)
            script = f'<script>setTimeout(() => {{ const v = document.querySelector("video"); {change} }}, 1000)</script>' if change else ''
            data=f'<!doctype html><meta name="viewport" content="width=device-width"><title>Captioned fixture</title><video controls playsinline preload="none" style="width:100%"{source}>{"" if late == "tracks" else tracks}</video>{script}'.encode()
        elif path == '/captioned-frame':
            # ?same puts the framed video's source on the page as well.
            source = '/media/long.m3u8' if 'same' in query else '/media/long.m3u8?plain=1'
            late = query.get('late', [''])[0]
            suffix = f'?late={late}' if late in ('tracks', 'source') else ''
            data=f'<!doctype html><meta name="viewport" content="width=device-width"><title>Plain fixture</title><video controls playsinline preload="none" style="width:100%" src="{source}"></video><iframe src="/captioned{suffix}" title="Captioned video" style="width:100%;height:300px"></iframe>'.encode()
        elif path == '/remote':
            # Three videos, each in its own frame with its own title. Only the first has captions.
            # They last 20 minutes, so a slow simulator can finish the whole remote-control journey.
            number = query.get('video', [''])[0]
            if number in ('1', '2', '3'):
                tracks = ''.join(f'<track kind="captions" srclang="{code}" label="{name}" src="/media/captions-{code}.vtt">'
                                 for code, name in (('en', 'English'), ('es', 'Spanish'))) if number == '1' else ''
                data=f'<!doctype html><title>Remote video {number}</title><video controls playsinline preload="none" style="width:100%" src="/media/long.m3u8?loops=150&amp;video={number}">{tracks}</video>'.encode()
            else:
                frames = ''.join(f'<iframe src="/remote?video={video}" title="Remote video {video}" style="width:100%;height:250px"></iframe>' for video in range(1, 4))
                data=f'<!doctype html><meta name="viewport" content="width=device-width"><title>Remote fixture</title>{frames}'.encode()
        elif path == '/slow':
            time.sleep(15) # Long enough to type an address before this page arrives.
            data=b'<!doctype html><meta name="viewport" content="width=device-width"><title>Slow page fixture</title><video controls playsinline preload="none" src="/media/sample.mp4?slow=1"></video><video controls playsinline preload="none" src="/media/sample.mp4?slow=2"></video>'
        elif path == '/signed':
            # The first load for each query links to an expired source; later loads sign a new link.
            with SIGNED_LOCK:
                renewed = parts.query in SIGNED_SEEN
                if body: SIGNED_SEEN.add(parts.query)
            exp = int(time.time()) + (3600 if renewed else -60)
            data=f'<!doctype html><meta name="viewport" content="width=device-width"><title>Signed source fixture</title><h1>{"Renewed link" if renewed else "Expired link"}</h1><video controls playsinline preload="none" style="width:100%" src="/media/expiring-long.m3u8?exp={exp}"></video><video controls playsinline preload="none" style="width:100%" src="/media/sample.mp4?next=1"></video>'.encode()
        elif path == '/embedded': data=b'<title>Embedded player</title><iframe src="http://localhost:8765/hls" title="Cross-origin video" style="width:100%;height:600px"></iframe>'
        elif path == '/extensionless': data=b'<!doctype html><title>Extensionless media fixture</title><video controls playsinline><source src="/stream/extensionless?format=hls&token=a%2Fb" type="application/vnd.apple.mpegurl"><source src="/stream/extensionless?token=a%2Fb" type="video/mp4"></video><script>fetch("/stream/extensionless?fetch=1")</script>'
        elif path == '/embeds': data=b'<!doctype html><title>Multiple embedding patterns</title><video src=""></video><video controls playsinline><source src="/media/sample.mp4?embed=source" type="video/mp4"></video><iframe srcdoc="<video src=\'/media/master.m3u8?embed=srcdoc\'></video>"></iframe><video src="blob:https://fixture.test/mse-demo"></video>'
        elif path == '/media/long.m3u8':
            loops = query.get('loops', ['15'])[0]
            self.send_bytes(200,long_playlist(min(int(loops), 150) if loops.isdecimal() else 15),'application/vnd.apple.mpegurl',body);return
        elif path == '/media/never.m3u8':
            time.sleep(600);return # Keeps a player loading for longer than any test.
        elif path == '/media/stall-live.m3u8':
            self.send_bytes(200,stall_playlist(),'application/vnd.apple.mpegurl',body);return
        elif path == '/media/stall-vod.m3u8':
            self.send_bytes(200,stall_vod_playlist(parts.query),'application/vnd.apple.mpegurl',body);return
        elif path == '/media/slow-live.m3u8':
            # Delay only the first reply for each query past the two-second target duration.
            with SLOW_LOCK:
                first = parts.query not in SLOW_SEEN
                SLOW_SEEN.add(parts.query)
            if first: time.sleep(3)
            seq=int((time.monotonic()-START)//2)
            self.send_bytes(200,live_playlist(seq),'application/vnd.apple.mpegurl',body);return
        elif path == '/media/live.m3u8':
            seq=int((time.monotonic()-START)//2)
            self.send_bytes(200,live_playlist(seq),'application/vnd.apple.mpegurl',body);return
        elif path.startswith('/media/'):
            live_segment = re.fullmatch(r'/media/live-segment/([0-9]{1,16})\.ts', path)
            if live_segment:
                path = f'/media/segment{int(live_segment[1]) % 4:02}.ts'
            stall_segment = re.fullmatch(r'/media/stall-segment/([0-9]{1,16})\.ts', path)
            if stall_segment:
                number = int(stall_segment[1])
                if number >= 3: time.sleep(600);return # Started playing, then buffers forever.
                path = f'/media/segment{number % 4:02}.ts'
            stall_vod_segment = re.fullmatch(r'/media/stall-vod-segment/([0-9]{1,16})\.ts', path)
            if stall_vod_segment:
                number = int(stall_vod_segment[1])
                key = (parts.query, number)
                with STALL_VOD_LOCK:
                    first = key not in STALL_VOD_SEEN
                    STALL_VOD_SEEN.add(key)
                if number == 2 and first: time.sleep(600);return # First load stalls mid-playback; reload succeeds.
                path = f'/media/segment{number % 4:02}.ts'
            file=(ROOT / path.lstrip('/')).resolve()
            if not file.is_relative_to(ROOT.resolve()) or not file.is_file(): self.send_bytes(404,b'Missing media','text/plain',body);return
            mime='application/vnd.apple.mpegurl' if file.suffix=='.m3u8' else 'video/mp2t' if file.suffix=='.ts' else 'text/vtt; charset=utf-8' if file.suffix=='.vtt' else 'video/mp4'
            self.send_bytes(200,file.read_bytes(),mime,body);return
        else: self.send_bytes(404,b'Not found','text/plain',body);return
        self.send_bytes(200,data,'text/html; charset=utf-8',body)
    def send_unfinished_page(self,body):
        """A page that shows its text and then never finishes loading."""
        data=b'<!doctype html><meta name="viewport" content="width=device-width"><title>Unfinished page</title><h1>Unfinished page</h1>'+b'<p>This page never finishes loading.</p>'*50
        self.send_response(200);self.send_header('Content-Type','text/html; charset=utf-8');self.send_header('Cache-Control','no-store')
        self.send_header('Content-Length',str(len(data)+1));self.end_headers()
        if not body: return
        try:self.wfile.write(data);self.wfile.flush()
        except (BrokenPipeError,ConnectionResetError):return
        time.sleep(600)
    def send_bytes(self,status,data,mime,body):
        match=re.fullmatch(r'bytes=(\d+)-(\d*)',self.headers.get('Range',''))
        total=len(data);start=0;end=total-1
        if match and status==200:
            start=int(match[1]);end=min(int(match[2]) if match[2] else end,end)
            if start>=total or end<start:
                self.send_response(416);self.send_header('Content-Range',f'bytes */{total}');self.end_headers();return
            status=206
        self.send_response(status)
        self.send_header('Content-Type',mime);self.send_header('Access-Control-Allow-Origin','*')
        self.send_header('Cache-Control','no-store');self.send_header('Accept-Ranges','bytes')
        if status==206: self.send_header('Content-Range',f'bytes {start}-{end}/{total}')
        chunk=data[start:end+1];self.send_header('Content-Length',str(len(chunk)));self.end_headers()
        if body:
            try:self.wfile.write(chunk)
            except (BrokenPipeError,ConnectionResetError):pass
if __name__=='__main__':
    parser=argparse.ArgumentParser();parser.add_argument('--lan',action='store_true');parser.add_argument('--port',type=int,default=8765);args=parser.parse_args()
    print(f'Owned fixtures: http://127.0.0.1:{args.port} (LAN={args.lan})',flush=True)
    ThreadingHTTPServer(('0.0.0.0' if args.lan else '127.0.0.1',args.port),Handler).serve_forever()
