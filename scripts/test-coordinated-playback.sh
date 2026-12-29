#!/usr/bin/env bash
set -euo pipefail

# Run on a disposable GitHub-hosted VM. Never select simulators on a shared host.
if [[ "${GITHUB_ACTIONS:-}" != true || "${RUNNER_ENVIRONMENT:-}" != github-hosted ]]; then
    echo "This test requires an isolated GitHub-hosted macOS runner." >&2
    exit 1
fi

evidence="$PWD/artifacts/coordinated"
mkdir -p "$evidence"
{
    git rev-parse HEAD
    xcodebuild -version
    shasum -a 256 Fixtures/media/sample.mp4
} > "$evidence/provenance.txt"

xcrun simctl list devices available -j > "$evidence/devices.json"
select_device() {
    python3 - "$evidence/devices.json" "$1" "$2" <<'PY'
import json
import sys

path, platform, prefix = sys.argv[1:]
with open(path) as source:
    devices = json.load(source)["devices"]
for runtime, entries in devices.items():
    if runtime.startswith("com.apple.CoreSimulator.SimRuntime." + platform + "-"):
        for device in entries:
            if device.get("isAvailable", True) and device["name"].startswith(prefix):
                print(device["udid"])
                sys.exit()
sys.exit(f"No available {prefix} in a {platform} runtime")
PY
}
phone=$(select_device iOS iPhone)
tv=$(select_device tvOS 'Apple TV')
printf 'iOS device %s\ntvOS device %s\n' "$phone" "$tv" >> "$evidence/provenance.txt"

fixture_pid=
tv_test_pid=
recording_pid=
sampler_pid=
pictures_pid=
cleanup() {
    if [[ -n "$pictures_pid" ]]; then
        kill "$pictures_pid" 2>/dev/null || true
        wait "$pictures_pid" 2>/dev/null || true
    fi
    if [[ -n "$sampler_pid" ]]; then
        kill "$sampler_pid" 2>/dev/null || true
        wait "$sampler_pid" 2>/dev/null || true
    fi
    if [[ -n "$recording_pid" ]]; then
        kill -INT "$recording_pid" 2>/dev/null || true
        wait "$recording_pid" 2>/dev/null || true
    fi
    if [[ -n "$tv_test_pid" ]]; then
        kill "$tv_test_pid" 2>/dev/null || true
        wait "$tv_test_pid" 2>/dev/null || true
    fi
    if [[ -n "$fixture_pid" ]]; then
        kill "$fixture_pid" 2>/dev/null || true
        wait "$fixture_pid" 2>/dev/null || true
    fi
}
trap cleanup EXIT

# Start and verify the fixture server before simulator cold-boot so first-boot
# Data Migration I/O cannot starve Python startup.
python3 -u scripts/serve-fixtures.py > "$evidence/fixture.log" 2>&1 &
fixture_pid=$!
if ! curl --fail --silent --show-error --retry 30 --retry-connrefused --retry-delay 1 --max-time 5 \
    http://127.0.0.1:8765/media/sample.mp4 | cmp Fixtures/media/sample.mp4 -; then
    echo "Fixture server failed to start or serve sample.mp4 (pid=$fixture_pid alive=$(kill -0 "$fixture_pid" 2>/dev/null && echo yes || echo no)):" >&2
    cat "$evidence/fixture.log" >&2 || true
    exit 1
fi

# Kick off simulator cold-boot (including first-boot Data Migration) before compilation
# so both simulators warm up concurrently with build-for-testing.
xcrun simctl boot "$tv" >/dev/null 2>&1 || true
xcrun simctl boot "$phone" >/dev/null 2>&1 || true

export TEST_RUNNER_OPENSCREEN_EXTERNAL_PHONE_TEST=1
run_test() {
    local action=$1 target=$2 scheme=$3 platform=$4 device=$5 only_test=$6
    local arguments=(-jobs 3 -project OpenScreen.xcodeproj -scheme "$scheme"
        -destination "platform=$platform Simulator,id=$device"
        -derivedDataPath "$RUNNER_TEMP/openscreen-$target"
        -parallel-testing-enabled NO "-only-testing:$only_test"
        CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=-)
    if [[ "$action" == test-without-building ]]; then
        arguments+=(-resultBundlePath "$evidence/$target.xcresult"
            -testLanguage en -testRegion US
            -collect-test-diagnostics never -test-timeouts-enabled YES
            -default-test-execution-time-allowance 1800)
    fi
    # Background callers set launcher=exec so the recorded PID is xcodebuild, not a wrapper shell.
    ${launcher:-} xcodebuild "${arguments[@]}" "$action"
}

# On busy runners xcodebuild sometimes lists no simulators at all or times out acquiring a
# RunningBoard background assertion on cold launch. Retry only those errors; any other failure is final.
run_test_logged() {
    local log=$1 attempt status
    shift
    for attempt in 1 2 3; do
        status=0
        run_test "$@" > "$log" 2>&1 || status=$?
        if [[ "$status" == 0 || "$attempt" == 3 ]] \
            || ! grep -qE 'Unable to find a device matching the provided destination specifier|Timed out while acquiring background assertion|XC_kAXXCAttributeFocusedApplications' "$log"; then
            return "$status"
        fi
        echo "xcodebuild hit a transient simulator launch error for $2 (attempt $attempt of 3), retrying" >&2
        cp "$log" "$log.attempt-$attempt"
        # The failed attempt can leave a result bundle behind, and xcodebuild refuses to overwrite it.
        rm -rf "$evidence/$2.xcresult"
        sleep 15
    done
}

wait_for_boot() {
    local device=$1 log=$2
    python3 - "$device" "$log" 600 <<'PY'
import subprocess
import sys

device, log_path, limit = sys.argv[1], sys.argv[2], int(sys.argv[3])
with open(log_path, "w") as log:
    try:
        subprocess.run(
            ["xcrun", "simctl", "bootstatus", device, "-b"],
            stdout=log,
            stderr=subprocess.STDOUT,
            timeout=limit,
            check=True,
        )
    except (subprocess.TimeoutExpired, subprocess.CalledProcessError) as error:
        sys.exit(f"Simulator {device} failed bootstatus (see {log_path}): {error}")
PY
}

tv_case=TVUITests/MultiviewUITests/testApproveExternalSimulatorSender
phone_case=BrowserUITests/CoordinatedPlaybackUITests/testNearbyTVPlaybackAndControls
if ! run_test_logged "$evidence/tv-build.log" build-for-testing tv OpenScreenTV tvOS "$tv" "$tv_case"; then
    tail -n 60 "$evidence/tv-build.log"
    exit 1
fi
if ! run_test_logged "$evidence/phone-build.log" build-for-testing phone OpenScreen iOS "$phone" "$phone_case"; then
    tail -n 60 "$evidence/phone-build.log"
    exit 1
fi

wait_for_boot "$tv" "$evidence/tv-boot.log" &
tv_boot_pid=$!
wait_for_boot "$phone" "$evidence/phone-boot.log" &
phone_boot_pid=$!
boot_failed=0
if ! wait "$tv_boot_pid"; then
    tail -n 40 "$evidence/tv-boot.log" || true
    boot_failed=1
fi
if ! wait "$phone_boot_pid"; then
    tail -n 40 "$evidence/phone-boot.log" || true
    boot_failed=1
fi
[[ "$boot_failed" == 0 ]]

xcrun simctl io "$tv" recordVideo --codec=h264 "$evidence/tv-visual.mp4" > "$evidence/recording.log" 2>&1 &
recording_pid=$!
(launcher=exec; run_test test-without-building tv OpenScreenTV tvOS "$tv" "$tv_case") > "$evidence/tv-test.log" 2>&1 &
tv_test_pid=$!
for _ in $(seq 1 90); do
    if grep -q 'Waiting .* for "Allow" Button' "$evidence/tv-test.log" 2>/dev/null; then
        break
    fi
    if ! kill -0 "$tv_test_pid" 2>/dev/null; then
        break
    fi
    sleep 1
done

if ! kill -0 "$tv_test_pid" 2>/dev/null; then
    tv_early_result=0
    wait "$tv_test_pid" || tv_early_result=$?
    tv_test_pid=
    echo "TV test exited before phone test started (status $tv_early_result)" >&2
    tail -n 60 "$evidence/tv-test.log" || true
    exit 1
fi

# XCTest retries a query when the app stops answering, and its log does not say why. Record what the app and the
# phone's home screen process are doing at each of the first retries, because an early one can be harmless.
sample_frozen_phone() {
    local name pid seen=0 count
    while (( seen < 6 )); do
        sleep 2
        count=$(grep -c '(retry ' "$evidence/phone-test.log" 2>/dev/null || true)
        (( ${count:-0} > seen )) || continue
        seen=$count
        for name in OpenScreen SpringBoard; do
            for pid in $(pgrep -x "$name"); do
                sample "$pid" 3 -file "$evidence/frozen-$seen-$name-$pid.txt" >/dev/null 2>&1 || true
            done
        done
    done
}
sample_frozen_phone &
sampler_pid=$!

# The phone test names each picture it wants in its log. Taking it here, with a time limit, keeps a stuck
# screenshot from ending the test.
python3 - "$evidence/phone-test.log" "$phone" "$evidence" > "$evidence/pictures.log" 2>&1 <<'PY' &
import pathlib
import re
import subprocess
import sys
import time

log, device, folder = pathlib.Path(sys.argv[1]), sys.argv[2], pathlib.Path(sys.argv[3])
taken = 0
while True:
    text = log.read_text(errors="replace") if log.exists() else ""
    # Only whole lines, so a name that is still being written is left for the next round.
    for name in re.findall(r"^ +t = +[0-9.]+s +Picture: (.+)\n", text, re.MULTILINE)[taken:]:
        taken += 1
        path = folder / f"phone-{taken:02}-{re.sub('[^A-Za-z0-9]+', '-', name)}.png"
        started = time.monotonic()
        try:
            subprocess.run(["xcrun", "simctl", "io", device, "screenshot", str(path)],
                           stdout=subprocess.DEVNULL, timeout=60, check=True)
            result = "taken"
        except (subprocess.TimeoutExpired, subprocess.CalledProcessError) as error:
            result = f"missing: {error}"
        print(f"{name}: {result} after {time.monotonic() - started:.1f} s", flush=True)
    time.sleep(0.5)
PY
pictures_pid=$!

phone_result=0
run_test_logged "$evidence/phone-test.log" test-without-building phone OpenScreen iOS "$phone" "$phone_case" || phone_result=$?

tv_result=0
if [[ "$phone_result" != 0 ]]; then
    # Allow a brief grace period for TV test to finish, otherwise avoid waiting for the 660s approval timeout.
    for _ in $(seq 1 10); do
        if ! kill -0 "$tv_test_pid" 2>/dev/null; then
            break
        fi
        sleep 1
    done
    if kill -0 "$tv_test_pid" 2>/dev/null; then
        kill "$tv_test_pid" 2>/dev/null || true
    fi
fi
wait "$tv_test_pid" || tv_result=$?
tv_test_pid=

if [[ "$phone_result" != 0 || "$tv_result" != 0 ]]; then
    grep -E 'error:|XCTAssert|Failing tests' "$evidence/phone-test.log" "$evidence/tv-test.log" | tail -n 20 || true
    tail -n 35 "$evidence/phone-test.log" "$evidence/tv-test.log"
    for target in phone tv; do
        if [[ -d "$evidence/$target.xcresult" ]]; then
            echo "=== $target xcresult summary ==="
            xcrun xcresulttool get test-results summary --path "$evidence/$target.xcresult" || true
        fi
    done
    exit 1
fi

# xcodebuild can exit zero for an opted-out or accidentally unselected test.
for target in phone tv; do
    xcrun xcresulttool get test-results summary --path "$evidence/$target.xcresult" > "$evidence/$target-summary.json"
    python3 - "$evidence/$target-summary.json" <<'PY'
import json
import sys

with open(sys.argv[1]) as source:
    counts = json.load(source)
if (counts["passedTests"], counts["failedTests"], counts["skippedTests"]) != (1, 0, 0):
    sys.exit(f"Expected exactly one passing test in {sys.argv[1]}")
PY
done
touch "$evidence/both-tests-passed"
