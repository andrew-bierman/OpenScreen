"""Generate owned synthetic H264/AAC MP4 and HLS. Run with imageio-ffmpeg==0.6.0."""
from pathlib import Path
import subprocess
import imageio_ffmpeg
root = Path(__file__).resolve().parents[1] / 'Fixtures' / 'media'
root.mkdir(parents=True, exist_ok=True)
ffmpeg = imageio_ffmpeg.get_ffmpeg_exe()
subprocess.run([ffmpeg, '-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', 'testsrc2=size=320x180:rate=24', '-f', 'lavfi', '-i', 'sine=frequency=440:sample_rate=44100', '-t', '8', '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-profile:v', 'baseline', '-g', '48', '-threads', '1', '-c:a', 'aac', '-b:a', '64k', '-movflags', '+faststart', str(root/'sample.mp4')], check=True)
subprocess.run([ffmpeg, '-hide_banner', '-loglevel', 'error', '-y', '-i', str(root/'sample.mp4'), '-c', 'copy', '-hls_time', '2', '-hls_playlist_type', 'vod', '-hls_segment_filename', str(root/'segment%02d.ts'), str(root/'vod.m3u8')], check=True)
(root/'master.m3u8').write_text('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=600000,RESOLUTION=320x180\nvod.m3u8\n')
print('Generated original synthetic fixtures; no third-party media.')
