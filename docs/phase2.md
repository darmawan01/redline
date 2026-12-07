# Phase 2 and 0.1.0 release

The release follows the requested HTTP capture contract and companion asset injector design.
Capture requests live in the sidecar process; MCP connects over HTTP. The existing comment store stays shared on disk.

- Add capture store, expiry and bounded HTTP uploads, then MCP polling and fake-sidecar tests.
- Extend the overlay poll to answer captures after a painted frame; test with its fake HTTP client.
- Add companion asset remapping and font loading, an asset example, and bundle tests. Inspect Flutter's dependency asset and preview scaffold builders.
- Extend companion init ignores and print a scenario derived from the app pubspec. Add Scenario.alignTop.
- Add the Claude Code plugin, agent setup documentation, MIT license, changelog and stable Flutter CI.
- Run the requested package checks, review `git diff phase1...HEAD`, fix findings and commit locally.

Check deadlines, unknown capture IDs, late uploads, unavailable sidecars, prefixed asset keys and missing asset fallbacks. CLI tests are written for the orchestrator; standalone Dart is unavailable in this sandbox. Browser validation remains with the orchestrator.

## Verification

`flutter analyze` reported zero issues in `packages/redline`, `packages/redline_getx`, `example`,
`previews_companion` and `packages/redline_cli`.

`flutter test` passed:

| Package | Tests |
|---|---:|
| packages/redline | 21 |
| packages/redline_getx | 7 |
| example | 3 |
| previews_companion | 2 |
| packages/redline_cli | 45 |

The CLI tests ran through `flutter test` in this sandbox. The orchestrator still runs `dart test` and live
browser checks. No new live-browser or reload timing claim is made for this release. Tests cover queue expiry,
HTTP uploads and status, MCP with a fake sidecar (including an unresponsive server), content-only overlay capture,
reload capture, asset manifest variants, Image.asset rendering, font registration/retry and companion bundling.

`claude plugin validate claude-plugin` passed; its optional directory listing check notes the missing store icon.
`claude plugin validate .` passed for the local marketplace. The separate Python skill validator could not run
because PyYAML is absent; the Claude plugin validator discovered the skill and MCP server successfully.

Three helpers prepared the capture overlay and asset injector changes; their shell calls were blocked by the
environment hook. All executable verification above ran in the main session. The CLI helper made no changes.
