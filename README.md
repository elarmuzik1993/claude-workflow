# claude-workflow

The `workflow` plugin for Claude Code and a set of personal slash commands, published for cloud
sessions to install. **Generated:** every merge to `main` of a private dotfiles repo rewrites this
repo whole, so changes made here are lost. Issues and PRs here aren't watched.

| Path | What |
|---|---|
| `plugin/` | the `workflow` plugin: session-start checks, `<type>/<work>` branch guard, `/workflow:handoff`, `/workflow:kit` |
| `commands/` | personal slash commands (`/plain`, `/status`, `/prmerge`, …) |
| `install.sh` | installs both into `~/.claude` (plugin as `~/.claude/skills/workflow`) |
| `setup-block.sh` | the block for a Claude Code cloud environment's Setup script |
| `workflow.tar.gz` | all of the above in one file: cloud sessions download it through raw.githubusercontent.com |
| `workflow.tar.gz.sha256` | its checksum: a session downloads the bundle only when this differs from the one installed |

To use it in Claude Code cloud sessions, paste `setup-block.sh` into the environment's Setup
script once. The plugin then checks this repo at every session start and refreshes itself when
the bundle changed.
