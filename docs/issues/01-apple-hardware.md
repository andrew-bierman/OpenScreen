# Qualify iPhone to Apple TV playback

Run system AirPlay and native receiver as separate routes. Record model/OS/build, authorized HLS/MP4 playback, seek, broken/expired sources, queue end, permission denial, disconnect/reconnect and at least a full-length playback/background endurance test. Never mark hardware parity from simulator output.

Acceptance: add reproducible test evidence, update compatibility implementation/simulator/hardware columns separately, and close only the gate actually exercised.

State: local issue brief; not filed in an external tracker.

2026-10-17: development-signed native receiver installed and tested on physical tvOS26.6. Four live players, one audio source, expand/restore/exit and four ready video layers passed TV-hosted UI checks. Physical capture includes only one video image; actual four-image presentation remains unconfirmed. Simulator-to-TV test compiled and skipped without a supplied current code; physical iPhone, AirPlay and endurance remain open.

2026-10-18: simulator sender to physical receiver passed MP4 time/pause/resume/queue and Multiview. Dedicated grid layout doubled video height to 255 points. Direct device captures show four images; actual remote menu interactions and sixteen seconds of fresh four-Playing status pass. Corrected a live fixture HLS discontinuity/window bug exposed by the longer run. This closes the basic native install/pair/control/presentation smoke gate, not physical iPhone/AirPlay/HD capacity/endurance.

The final simulator reconnect pass also preserves receiver item identity, two-item queue and paused position, then resumes time advancement. This covers explicit re-authentication while the TV remains active; it does not qualify physical-phone lock/background suspension.
