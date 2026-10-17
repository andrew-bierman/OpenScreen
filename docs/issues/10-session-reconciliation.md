# Reconcile remote sessions and multiple controllers

Add explicit session identity/revisions, command operation IDs and takeover UX only as needed to synchronize sender edits with receiver-owned queues. A reconnect must read actual status and must not replay loads. Stress stale responses, controller conflict and long background intervals.

Acceptance: add reproducible test evidence, update compatibility implementation/simulator/hardware columns separately, and close only the gate actually exercised.

State: local issue brief; not filed in an external tracker.
