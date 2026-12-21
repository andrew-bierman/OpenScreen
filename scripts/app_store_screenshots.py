# /// script
# requires-python = ">=3.10"
# dependencies = ["Pillow==11.3.0"]
# ///
"""Capture real simulator screens and frame them using Cirque's ASC layout."""
import argparse
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import time

from PIL import Image, ImageDraw, ImageFont, ImageOps

ROOT = Path(__file__).resolve().parents[1]
SPEC = json.loads(Path(__file__).with_name("screenshots.json").read_text())
RAW = ROOT / "artifacts/app-store/raw"
OUTPUT = ROOT / "docs/app-store/screenshots"


def sim(*args):
    return subprocess.check_output(["xcrun", "simctl", *args], text=True).strip()


def capture(key, target, build):
    tv = target["device_family"] == "tv"
    platform, sdk = ("tvOS", "appletvsimulator") if tv else ("iOS", "iphonesimulator")
    scheme = target.get("scheme", SPEC["app"]["scheme"])
    expected_bundle = target.get("bundle_id", SPEC["app"]["bundle_id"])
    derived = ROOT / ".build" / platform.lower()
    if build:
        subprocess.run([
            "nice", "-n", "10", "xcodebuild", "-jobs", "3", "-project", "OpenScreen.xcodeproj",
            "-scheme", scheme, "-destination", f"generic/platform={platform} Simulator",
            "-configuration", "Debug", "-derivedDataPath", derived,
            "CODE_SIGNING_ALLOWED=YES", "CODE_SIGN_IDENTITY=-", "build",
        ], check=True)
    app = derived / "Build/Products" / f"Debug-{sdk}" / f"{scheme}.app"
    with (app / "Info.plist").open("rb") as plist:
        bundle = plistlib.load(plist)["CFBundleIdentifier"]
    if bundle != expected_bundle:
        raise ValueError(f"{scheme}: update screenshots.json for {bundle}")
    device = "com.apple.CoreSimulator.SimDeviceType." + target["device"]
    runtime = os.getenv(platform.upper() + "_RUNTIME")
    udid = sim("create", "OpenScreen-" + key, device, *([runtime] if runtime else []))
    try:
        sim("boot", udid)
        sim("bootstatus", udid, "-b")
        sim("install", udid, app)
        sim("get_app_container", udid, bundle, "app")
        if not tv:
            sim("status_bar", udid, "override", "--time", "9:41", "--batteryLevel", "100")
        # Warm up the first launch before capturing. A successful simctl launch
        # can still leave the simulator displaying a blank launch screen.
        sim("launch", udid, bundle)
        time.sleep(30)
        (RAW / key).mkdir(parents=True, exist_ok=True)
        running = []
        for slide in target.get("slides", SPEC["slides"]):
            arguments = target.get("arguments", {}).get(slide["id"], slide.get("arguments", []))
            # Relaunch only when the slide needs different arguments. On tvOS, terminating the running app sends
            # the simulator to the home screen and the relaunch does not bring the app back to the front.
            if arguments != running:
                print(sim("launch", "--terminate-running-process", udid, bundle, *arguments))
                running = arguments
            time.sleep(int(os.getenv("SETTLE_SECONDS", "20")))
            sim("io", udid, "screenshot", RAW / key / slide["filename"])
    finally:
        subprocess.run(["xcrun", "simctl", "shutdown", udid])
        sim("delete", udid)


def frame(key, target, slide):
    width, height = target["width"], target["height"]
    with Image.open(RAW / key / slide["filename"]) as raw:
        if raw.size != (width, height):
            raise ValueError(f"{key}: unexpected simulator dimensions {raw.size}")
        screen = raw.convert("RGB")
    center = screen.crop((width // 10, height // 10, width * 9 // 10, height * 9 // 10))
    if max(high - low for low, high in center.getextrema()) < 12:
        raise ValueError(f"{key}: blank screen in {slide['filename']}, increase SETTLE_SECONDS")
    colors = SPEC["background"]["gradient"]
    gradient = Image.linear_gradient("L").resize((1, height))
    canvas = ImageOps.colorize(gradient, colors[0], colors[2], mid=colors[1]).resize(screen.size)
    draw = ImageDraw.Draw(canvas)
    # Cirque's landscape, tablet and phone type scales, without glow or shadow.
    unit = min(width, height)
    scale = {"iphone": .068, "ipad": .052, "tv": .056}[target["device_family"]]
    y = int(height * .05)
    for field, factor, font_name in [("title", 1, "Arial Bold.ttf"), ("subtitle", .49, "Arial.ttf")]:
        font = ImageFont.truetype(font_name, int(unit * scale * factor))
        while font.getlength(slide[field]) > width * .90:
            font = font.font_variant(size=font.size - 1)
        draw.text((width // 2, y), slide[field], font=font, anchor="mt", fill="white")
        y += font.size + int(height * .012)
    y += int(height * .025)
    bezel, radius = target["bezel_width"], target["corner_radius"]
    screen.thumbnail((int(width * .84) - 2 * bezel, int(height * .95) - y - 2 * bezel),
                     Image.Resampling.LANCZOS)
    x = (width - screen.width) // 2
    y += bezel
    draw.rounded_rectangle((x - bezel, y - bezel, x + screen.width + bezel - 1,
                            y + screen.height + bezel - 1), radius + bezel, "#090E19")
    mask = Image.new("L", screen.size)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, screen.width - 1, screen.height - 1), radius, 255)
    canvas.paste(screen, (x, y), mask)
    (OUTPUT / key).mkdir(parents=True, exist_ok=True)
    canvas.save(OUTPUT / key / slide["filename"])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--skip-build", action="store_true")
    parser.add_argument("--skip-capture", action="store_true")
    parser.add_argument("--target", choices=SPEC["targets"])
    args = parser.parse_args()
    os.chdir(ROOT)
    scratch = ROOT / ".build/screenshots/tmp"
    scratch.mkdir(parents=True, exist_ok=True)
    os.environ["TMPDIR"] = str(scratch)
    if not args.skip_capture and not args.skip_build:
        subprocess.run([sys.executable, "scripts/generate-project.py"], check=True)
    built = set()
    for key, target in SPEC["targets"].items():
        if args.target and key != args.target:
            continue
        scheme = target.get("scheme", SPEC["app"]["scheme"])
        if not args.skip_capture:
            capture(key, target, not args.skip_build and scheme not in built)
            built.add(scheme)
        for slide in target.get("slides", SPEC["slides"]):
            frame(key, target, slide)


if __name__ == "__main__":
    main()
