# Phase 1 results

Implemented scope-owned GetX factories, dependency watching with companion reload stamps, package initialization,
MCP stdio tools, normalized widget-box pins, hot-reload selection cleanup and the companion setup guide.

## Verification

Ran with `$FLUTTER_ROOT/bin/flutter` on 2026-12-07:

| Package | `flutter analyze` | `flutter test --reporter expanded` |
|---|---|---|
| `packages/redline` | 0 issues | 7 passed, 0 failed |
| `packages/redline_getx` | 0 issues | 3 passed, 0 failed |
| `example` | 0 issues | 2 passed, 0 failed |
| `previews_companion` | 0 issues | 1 passed, 0 failed |
| `packages/redline_cli` | 0 issues | Not run: pure Dart suite reserved for orchestrator |

Total Flutter tests: **13 passed, 0 failed**. The CLI has **25 tests written** (10 sidecar/store, 11 MCP,
4 initialization/watcher tests). Run `dart test --reporter expanded` in `packages/redline_cli` where standalone
Dart starts successfully. No standalone Dart command, widget previewer or browser was run for Phase 1.

An initial run of `comment tap selects an element and does not activate the target` hung because the test awaited
reassembly before pumping its scheduled frame. Corrected the pump order, reran the complete suite successfully
with the results above, and interrupted the obsolete hung run.

The GetX tests cover three scopes reading the same type in both `initState` and `build`, repeated scope rebuilds,
one scope's disposal, tagged dependencies, one fake creation per scope and lifecycle counts. Overlay tests cover
HTTP submission with a real PNG, normalized hit geometry, legacy anchors, latest-note tooltips and reload cleanup.

Reviewed `git diff spike/phase0...HEAD`. Fixed timestamp sorting for mixed fractional precision and prevented
pending watcher events from nudging after shutdown; both have regression tests in the CLI suite.

## Remaining limits

- GetX remains a global registry. Timers, callbacks and descendant-only rebuilds can see a sibling's registration.
  Hold the injected instance, use scoped injection, or mount only one GetX preview at a time.
- Phase 1 live preview behavior and the CLI runtime suite still need the orchestrator's checks. The measured
  Phase 0 browser results remain in `docs/spike.md`; no new live timing is claimed here.
- Pins retain comment-time geometry. Fake initialization edits may require remounting. Fresh MCP capture is Phase 2.
- The event log locks cooperating reader/writer processes. A crash can leave an orphan PNG; corrupt JSONL needs repair.
