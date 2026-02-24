# Claude Workflow

Parallel AI agent orchestration for Claude Code. Type one command, and multiple Claude agents spin up in separate Warp tabs — implementing, testing, merging, and deploying code autonomously.

## Quick Start

```bash
# Install
bash ~/claude-workflow/scripts/install.sh
source ~/.zshrc

# Set up your project
cd /path/to/your/project
cwfl-setup          # Creates CLAUDE.md for your project
cwfl-doctor         # Validates prerequisites

# Use it
prd "Add dark mode support"    # Creates a detailed GitHub issue
impl 42                         # Full pipeline: Dev → QA → Merge → Deploy → Prod QA
```

## Commands

| Command | Description |
|---------|-------------|
| `prd "idea"` | Creates a detailed GitHub issue from a rough idea |
| `impl <number>` | Runs the full implementation pipeline for an issue |
| `cwfl-doctor` | Validates all prerequisites are met |
| `cwfl-setup` | Creates CLAUDE.md in the current project |
| `cwfl-clean` | Removes worktrees for completed issues |

## How It Works

```
impl 42
  │
  ├─ Current terminal: Orchestrator (interactive)
  │   Reads issue, proposes plan, gets your approval
  │
  ├─ Warp Tab 2: Dev Agent
  │   Implements code, writes tests, opens PR
  │
  ├─ Warp Tab 3: QA Agent
  │   Runs Playwright, verifies every requirement
  │   (loops back to Dev if tests fail, up to 3x)
  │
  ├─ Warp Tab 4: Merge Agent
  │   Merges PR via gh, deletes branch
  │
  └─ Warp Tab 5: Prod QA Agent
      Runs Playwright against production URL
```

Each agent runs in a **separate, visible Warp tab**. You can click between tabs and watch each agent working. Agents coordinate via sentinel files (`.claude-workflow/dev.done`, `qa.done`, etc.).

## Prerequisites

- [Claude Code CLI](https://docs.anthropic.com/en/docs/claude-code) (`claude`)
- [GitHub CLI](https://cli.github.com/) (`gh`) — authenticated
- [Warp terminal](https://www.warp.dev/) — set as default terminal app
- Git, Node.js, npm

Run `cwfl-doctor` to check all prerequisites.

## Configuration

Set these environment variables to customize behavior:

| Variable | Default | Description |
|----------|---------|-------------|
| `CWFL_MODEL` | `opus` | Claude model to use |
| `CWFL_MAX_BUDGET` | `5.00` | Max budget for orchestrator |
| `CWFL_DEV_BUDGET` | `5.00` | Max budget for dev agent |
| `CWFL_QA_BUDGET` | `3.00` | Max budget for QA agent |
| `CWFL_MERGE_BUDGET` | `1.00` | Max budget for merge agent |
| `CWFL_PRODQA_BUDGET` | `2.00` | Max budget for prod QA agent |
| `CWFL_MAX_QA_RETRIES` | `3` | Max Dev↔QA retry loops |

## Project Setup

For each project you want to use with claude-workflow:

1. `cd` into the project
2. Run `cwfl-setup` — interactive wizard creates `CLAUDE.md`
3. Review and customize `CLAUDE.md` with architecture details

The `CLAUDE.md` file is the only project-specific configuration. All prompts reference it for project context.

## How Multiple Issues Work

Run `impl 42` in one terminal and `impl 43` in another. Each creates its own git worktree and set of Warp tabs, so they're fully isolated.

## Troubleshooting

- **`.command` files don't open in Warp**: Set Warp as default terminal in System Settings > Desktop & Dock > Default Terminal Application
- **Worktree conflicts**: Run `cwfl-clean` to remove old worktrees
- **Agent stuck**: Check the sentinel files in `.claude-workflow/` in the worktree
- **QA keeps failing**: Check `.claude-workflow/qa.report` for details
