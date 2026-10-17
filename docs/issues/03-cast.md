# Integrate official Google Cast sender

Use the maintained native iOS SDK, audit SDK terms/privacy/transitives, implement default receiver and native controls, then test Cast/Google TV hardware, CORS/auth/codec differences, queues/live/reconnect. No unsupported wrapper.

Acceptance: add reproducible test evidence, update compatibility implementation/simulator/hardware columns separately, and close only the gate actually exercised.

State: local issue brief; not filed in an external tracker.

Implemented: pinned official SDK, Default Media Receiver, native picker/mini/expanded controls, explicit load/enqueue/control commands, private-source rejection and analytics/logger configuration.

Still open: actual Cast hardware playback, queueInsert after initial single-item load, connected request/session callbacks, codec/CORS/auth/live/redirect/expiry behavior and background/reconnect. Private support requires a qualified restoration/storage-clearing policy. Simulator builder/UI checks cannot close these gates.
