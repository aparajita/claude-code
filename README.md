# Claude Code Commands

Shared Claude Code skills and configurations for use across projects.

## Commands

### plan-manager

Manage hierarchical plans with linked sub-plans and branches. Maintains a master plan as the single source of truth while supporting sub-plans for complex phases and branch plans for unexpected issues.

[README](commands/plan-manager/README.md)

### worktree

Manage git worktrees with consistent naming and directory placement conventions. Keeps all worktrees in a sibling directory allows flexible branch naming.

[README](commands/worktree/README.md)

## Status Line

`claude-status-line.sh` is a shell script for Claude Code's `statusLine` command integration. It generates a compact, color-coded status line showing key session information at a glance.

![Status line example](status-line.png)

### Features

The first line shows the session:

- **Model name** — Displays the current model, with the active effort level in brackets when the model has one (e.g., `Opus 5.6 [medium]`).
- **Working directory** — Displays the name of the current directory. Appends a 🌲 indicator when inside a git worktree.
- **Git branch** — Shows the current branch (or short commit hash in detached HEAD state). Appends a red `*` when there are uncommitted changes.

The second line shows usage. Every item except the context is left out when Claude Code does not report it:

- **Context** — Context window usage: green (≤40%), yellow (≤50%), red (>50%).
- **Cache** — Minutes until the prompt cache expires: green (>10m), yellow (>2m), red (≤2m or expired).
- **5h** — Usage of the five-hour limit: green (≤60%), yellow (≤80%), red (>80%). `5h: 1%/5% (4h 46m)` means 1% used, 5% of the period elapsed, and 4h 46m until the reset.
- **Week** — Usage of the weekly limit, in the same form. The color comes from your pace, which is the usage projected to the end of the week: green (≤94%), yellow (≤100%), red (>100%). It has no color in the first 12 hours of the week.

### Installation

Requires `jq` and git 2.31 or later. Make the script executable with `chmod +x claude-status-line.sh`, then add the following to `~/.claude/settings.json`, replacing the path with the full path to the script:

```json
"statusLine": {
  "type": "command",
  "command": "/path/to/claude-status-line.sh",
  "padding": 0,
  "refreshInterval": 10
}
```

`refreshInterval` re-runs the script every 10 seconds, which keeps the times current while the session is idle.

## Contributing

Contributions welcome! This is a collection of useful Claude Code skills and configurations.

## License

MIT
