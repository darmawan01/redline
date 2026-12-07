# redline

Comment on your Flutter widget previews, and let a coding agent fix what you marked.

redline builds on Flutter's built-in widget previewer (3.38+). It adds scenarios with fake state for GetX, Provider,
Riverpod or singletons, a tap-to-comment overlay that records the widget's source line and a screenshot, and an MCP
server that hands those comments to an agent.

Early days. Design: [docs/design.md](docs/design.md).
