"""Generate the original clips bundled for Demo Setup. Run with imageio-ffmpeg==0.6.0."""
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1] / 'Apps' / 'DemoMedia'
SECONDS = 60
SIZE = '640x360'
# Each clip looks and sounds different, so Multiview tiles and audio focus are easy to tell apart.
# File names match `DemoMedia.Clip` raw values.
CLIPS = {
    'demo-aurora': (f'gradients=size={SIZE}:rate=24:nb_colors=4:c0=#0B183A:c1=#126885:c2=#38BDF8:c3=#A78BFA:type=spiral:seed=7:speed=0.008', (220, 277.18, 329.63)),
    'demo-fractal': (f'mandelbrot=size={SIZE}:rate=24:end_pts=1600:maxiter=400', (196, 246.94, 293.66)),
    'demo-cells': (f'life=size=160x90:rate=12:seed=11:mold=10:life_color=#4FD1C5:death_color=#1A365D:mold_color=#0B183A,scale={SIZE}:flags=neighbor,fps=24', (174.61, 220, 261.63)),
    'demo-testcard': (f'testsrc2=size={SIZE}:rate=24', (261.63, 329.63, 392)),
}


def main() -> None:
    import imageio_ffmpeg
    ffmpeg = imageio_ffmpeg.get_ffmpeg_exe()
    ROOT.mkdir(parents=True, exist_ok=True)
    for name, (video, notes) in CLIPS.items():
        chord = '+'.join(f'0.05*sin(2*PI*{note}*t)' for note in notes)
        subprocess.run([
            ffmpeg, '-hide_banner', '-loglevel', 'error', '-y',
            '-f', 'lavfi', '-i', video,
            '-f', 'lavfi', '-i', f'aevalsrc=({chord})*(0.6+0.4*sin(2*PI*0.2*t)):s=44100',
            '-t', str(SECONDS),
            '-c:v', 'libx264', '-preset', 'slow', '-crf', '30', '-maxrate', '260k', '-bufsize', '520k',
            '-pix_fmt', 'yuv420p', '-profile:v', 'main', '-g', '48', '-threads', '2',
            '-c:a', 'aac', '-b:a', '48k', '-ac', '1',
            '-map_metadata', '-1', '-movflags', '+faststart', str(ROOT / f'{name}.mp4'),
        ], check=True)
    print('Generated original synthetic demo clips; no third-party media.')


if __name__ == '__main__':
    main()
