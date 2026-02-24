#!/usr/bin/env zsh
# claude-workflow — Parallel AI agent orchestration for Claude Code
# Source this file in your .zshrc

# ── Configuration ──────────────────────────────────────────────
export CWFL_DIR="${CWFL_DIR:-$HOME/claude-workflow}"
export CWFL_MODEL="${CWFL_MODEL:-opus}"
export CWFL_MAX_BUDGET="${CWFL_MAX_BUDGET:-5.00}"
export CWFL_DEV_BUDGET="${CWFL_DEV_BUDGET:-5.00}"
export CWFL_QA_BUDGET="${CWFL_QA_BUDGET:-3.00}"
export CWFL_MERGE_BUDGET="${CWFL_MERGE_BUDGET:-1.00}"
export CWFL_PRODQA_BUDGET="${CWFL_PRODQA_BUDGET:-2.00}"
export CWFL_MAX_QA_RETRIES="${CWFL_MAX_QA_RETRIES:-3}"

# ── Helpers ────────────────────────────────────────────────────

_cwfl_require_git() {
  if ! git rev-parse --is-inside-work-tree &>/dev/null; then
    echo "Error: Not inside a git repository." >&2
    return 1
  fi
}

_cwfl_require_clean() {
  if ! git diff --quiet HEAD 2>/dev/null; then
    echo "Error: Working tree has uncommitted changes. Commit or stash first." >&2
    return 1
  fi
}

_cwfl_get_repo() {
  gh repo view --json nameWithOwner --jq '.nameWithOwner' 2>/dev/null
}

_cwfl_get_prod_url() {
  if [ -f "CLAUDE.md" ]; then
    grep -i "production.*url\|prod.*url\|PROD_URL\|production_url" CLAUDE.md | head -1 | grep -oE 'https?://[^ ]+' | head -1
  fi
}

_cwfl_fill_template() {
  local template="$1"
  local issue_num="$2"
  local worktree_path="$3"
  local repo="$4"
  local prod_url="$5"

  sed \
    -e "s|__ISSUE_NUM__|${issue_num}|g" \
    -e "s|__WORKTREE_PATH__|${worktree_path}|g" \
    -e "s|__REPO__|${repo}|g" \
    -e "s|__PROD_URL__|${prod_url}|g" \
    -e "s|__CWFL_DIR__|${CWFL_DIR}|g" \
    -e "s|__MODEL__|${CWFL_MODEL}|g" \
    -e "s|__DEV_BUDGET__|${CWFL_DEV_BUDGET}|g" \
    -e "s|__QA_BUDGET__|${CWFL_QA_BUDGET}|g" \
    -e "s|__MERGE_BUDGET__|${CWFL_MERGE_BUDGET}|g" \
    -e "s|__PRODQA_BUDGET__|${CWFL_PRODQA_BUDGET}|g" \
    "$template"
}

# ── prd — Create a GitHub issue from a rough idea ──────────────

prd() {
  _cwfl_require_git || return 1

  local idea="$*"
  if [ -z "$idea" ]; then
    echo "Usage: prd \"your feature idea or bug description\""
    return 1
  fi

  local repo=$(_cwfl_get_repo)
  if [ -z "$repo" ]; then
    echo "Error: Could not determine GitHub repo. Make sure 'gh' is configured." >&2
    return 1
  fi

  echo "Starting PRD agent for: $idea"
  echo "Repository: $repo"
  echo ""

  local system_prompt
  system_prompt=$(cat "$CWFL_DIR/prompts/prd-agent.md")

  claude --model "$CWFL_MODEL" \
    --system-prompt "$system_prompt" \
    "Project repo: $repo. Create a detailed GitHub issue for the following idea: $idea"
}

# ── impl — Full autonomous implementation pipeline ─────────────

impl() {
  _cwfl_require_git || return 1

  local issue_num="$1"
  if [ -z "$issue_num" ]; then
    echo "Usage: impl <issue-number>"
    return 1
  fi

  # Validate issue exists
  if ! gh issue view "$issue_num" &>/dev/null; then
    echo "Error: Issue #$issue_num not found." >&2
    return 1
  fi

  local repo=$(_cwfl_get_repo)
  if [ -z "$repo" ]; then
    echo "Error: Could not determine GitHub repo." >&2
    return 1
  fi

  local project_root
  project_root=$(git rev-parse --show-toplevel)

  local prod_url
  prod_url=$(_cwfl_get_prod_url)

  local branch_name="issue-${issue_num}"
  local worktree_path="${project_root}/.worktrees/${branch_name}"

  echo "╔══════════════════════════════════════════════╗"
  echo "║  Claude Workflow — Implementing Issue #${issue_num}    "
  echo "╚══════════════════════════════════════════════╝"
  echo ""
  echo "  Repository:  $repo"
  echo "  Branch:      $branch_name"
  echo "  Worktree:    $worktree_path"
  echo "  Prod URL:    ${prod_url:-"(not set — run cwfl-setup)"}"
  echo ""

  # Create worktree
  echo "Creating worktree..."
  git worktree add -b "$branch_name" "$worktree_path" 2>/dev/null || {
    # Branch might already exist
    git worktree add "$worktree_path" "$branch_name" 2>/dev/null || {
      echo "Error: Could not create worktree. Branch might already be checked out." >&2
      return 1
    }
  }

  # Create sentinel directory
  mkdir -p "$worktree_path/.claude-workflow"

  # Symlink node_modules if it exists (avoids re-installing)
  if [ -d "$project_root/node_modules" ] && [ ! -d "$worktree_path/node_modules" ]; then
    echo "Symlinking node_modules..."
    ln -s "$project_root/node_modules" "$worktree_path/node_modules"
  fi

  # Copy .env files if they exist
  for envfile in .env .env.local .env.development.local; do
    if [ -f "$project_root/$envfile" ] && [ ! -f "$worktree_path/$envfile" ]; then
      cp "$project_root/$envfile" "$worktree_path/$envfile"
    fi
  done

  # Generate orchestrator prompt with all placeholders filled
  local orch_prompt
  orch_prompt=$(_cwfl_fill_template "$CWFL_DIR/prompts/orchestrator.md" \
    "$issue_num" "$worktree_path" "$repo" "$prod_url")

  echo ""
  echo "Launching orchestrator..."
  echo "─────────────────────────────────────────────"
  echo ""

  # Launch orchestrator interactively in current terminal
  cd "$worktree_path"
  claude --model "$CWFL_MODEL" \
    --system-prompt "$orch_prompt" \
    --dangerously-skip-permissions \
    --max-budget-usd "$CWFL_MAX_BUDGET" \
    "Begin the implementation pipeline for issue #${issue_num}. Read CLAUDE.md first, then fetch the issue and propose a plan."

  # Cleanup after orchestrator finishes
  echo ""
  echo "─────────────────────────────────────────────"
  echo "Orchestrator finished."
  echo ""

  # Return to project root
  cd "$project_root"

  # Offer to clean up worktree
  echo "Worktree is at: $worktree_path"
  echo "To remove it: git worktree remove $worktree_path"
}

# ── cwfl-doctor — Validate prerequisites ───────────────────────

cwfl-doctor() {
  bash "$CWFL_DIR/scripts/doctor.sh"
}

# ── cwfl-setup — Create CLAUDE.md in current project ──────────

cwfl-setup() {
  _cwfl_require_git || return 1

  if [ -f "CLAUDE.md" ]; then
    echo "CLAUDE.md already exists in this project."
    echo -n "Overwrite? (y/N) "
    read -r response
    if [[ "$response" != "y" && "$response" != "Y" ]]; then
      echo "Aborted."
      return 0
    fi
  fi

  local project_name repo

  # Detect project name
  if [ -f "package.json" ]; then
    project_name=$(grep '"name"' package.json | head -1 | sed 's/.*: *"\(.*\)".*/\1/')
  fi
  if [ -z "$project_name" ]; then
    project_name=$(basename "$(pwd)")
  fi

  repo=$(_cwfl_get_repo)

  echo "╔══════════════════════════════════════╗"
  echo "║  Claude Workflow — Project Setup     ║"
  echo "╚══════════════════════════════════════╝"
  echo ""
  echo "Project: $project_name"
  echo ""

  # Ask questions
  echo -n "Dev server command [npm run dev]: "
  read -r dev_cmd
  dev_cmd="${dev_cmd:-npm run dev}"

  echo -n "Build command [npm run build]: "
  read -r build_cmd
  build_cmd="${build_cmd:-npm run build}"

  echo -n "Test command [npx playwright test]: "
  read -r test_cmd
  test_cmd="${test_cmd:-npx playwright test}"

  echo -n "Lint command [npm run lint]: "
  read -r lint_cmd
  lint_cmd="${lint_cmd:-npm run lint}"

  echo -n "Production URL (e.g., https://myapp.vercel.app): "
  read -r prod_url

  echo -n "Framework (e.g., Next.js, React, Node.js): "
  read -r framework

  echo -n "Brief project description: "
  read -r description

  # Generate CLAUDE.md from template
  sed \
    -e "s|__PROJECT_NAME__|${project_name}|g" \
    -e "s|__REPO__|${repo}|g" \
    -e "s|__DEV_CMD__|${dev_cmd}|g" \
    -e "s|__BUILD_CMD__|${build_cmd}|g" \
    -e "s|__TEST_CMD__|${test_cmd}|g" \
    -e "s|__LINT_CMD__|${lint_cmd}|g" \
    -e "s|__PROD_URL__|${prod_url}|g" \
    -e "s|__FRAMEWORK__|${framework}|g" \
    -e "s|__DESCRIPTION__|${description}|g" \
    "$CWFL_DIR/templates/CLAUDE.md.template" > CLAUDE.md

  echo ""
  echo "Created CLAUDE.md"
  echo "Review it and add project-specific architecture details."
}

# ── cwfl-clean — Remove worktrees for completed issues ─────────

cwfl-clean() {
  _cwfl_require_git || return 1

  local project_root
  project_root=$(git rev-parse --show-toplevel)

  if [ ! -d "$project_root/.worktrees" ]; then
    echo "No worktrees to clean."
    return 0
  fi

  echo "Existing worktrees:"
  ls "$project_root/.worktrees/" 2>/dev/null

  echo ""
  echo -n "Remove all worktrees? (y/N) "
  read -r response
  if [[ "$response" == "y" || "$response" == "Y" ]]; then
    for wt in "$project_root/.worktrees"/*/; do
      [ -d "$wt" ] || continue
      local name=$(basename "$wt")
      echo "Removing worktree: $name"
      git worktree remove "$wt" --force 2>/dev/null
    done
    echo "Done."
  fi
}
