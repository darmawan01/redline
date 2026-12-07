---
name: redline-comments
description: Address open redline comments on Flutter widget previews, check the rendered fix, and reply or resolve the comment.
---

Use the redline MCP tools for the preview comment loop:

1. Call `list_comments` with status `open` (optionally filter by preview).
2. Call `get_comment(id)` to read the request, widget source and screenshot.
3. Use `previewId` to locate the preview factory and scenario. Follow `source.file` and its one-based line into the app widget; source paths can be file URIs. Read the surrounding code before editing.
4. If the requested result is unclear, call `reply(id, note)` with one specific question and leave the comment open.
5. Edit the widget or scenario for a clear request. Keep the running `redline preview` session and browser preview visible. Allow its reload watcher to pick up the edit, then call `capture(previewId)` to inspect the fresh rendered result. Compare it with the request and original screenshot; repeat the edit and capture if needed.
6. Call `resolve(id, note, status: "fixed")` only after checking the fix, with a one-sentence note describing what changed. Use `wontfix` with a reason only when the user has decided to leave the behavior as it is.

Capture requires the sidecar and an open browser preview. If capture times out, tell the user which preview did not answer, ask them to open it, and leave the comment open. A screenshot response shows the current painted content; confirm the expected edit appears before resolving. Changes to injector initialization can require remounting the preview.

MCP must use the same store root as the running sidecar. This plugin defaults to `${CLAUDE_PROJECT_DIR}`; when the store is in a companion subdirectory, configure that absolute directory as `--root` before working on comments. Use `--sidecar` for a nondefault port.
