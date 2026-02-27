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

_cwfl_err() { echo "Error: $*" >&2; }

_cwfl_require_git() {
  if ! git rev-parse --is-inside-work-tree &>/dev/null; then
    _cwfl_err "Not inside a git repository."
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

_cwfl_fill_prompt() {
  local file="$1" issue_num="$2" worktree="$3" repo="$4" prod_url="$5"
  sed \
    -e "s|__ISSUE_NUM__|${issue_num}|g" \
    -e "s|__WORKTREE_PATH__|${worktree}|g" \
    -e "s|__REPO__|${repo}|g" \
    -e "s|__PROD_URL__|${prod_url}|g" \
    "$file"
}

# Run a claude -p agent with prompt from stdin
# Output streams to terminal in real-time AND is saved to a temp file
# Usage: _cwfl_run_agent <prompt_file> <budget> <issue_num> <worktree> <repo> <prod_url> <task_message>
# Returns: sets CWFL_LAST_OUTPUT to the agent's output
CWFL_LAST_OUTPUT=""
_cwfl_run_agent() {
  local prompt_file="$1" budget="$2" issue_num="$3" worktree="$4" repo="$5" prod_url="$6" task_msg="$7"

  local filled_prompt
  filled_prompt=$(_cwfl_fill_prompt "$prompt_file" "$issue_num" "$worktree" "$repo" "$prod_url")

  local full_input="${filled_prompt}

---
YOUR TASK: ${task_msg}"

  local tmpfile="/tmp/cwfl-agent-$$.out"

  # Pipe prompt via stdin. Use tee to show output in real-time AND capture it.
  echo "$full_input" | (cd "$worktree" && claude -p \
    --model "$CWFL_MODEL" \
    --dangerously-skip-permissions \
    --max-budget-usd "$budget") 2>&1 | tee "$tmpfile"

  CWFL_LAST_OUTPUT=$(cat "$tmpfile")
  rm -f "$tmpfile"
}

_cwfl_set_title() { printf "\e]1;%s\a\e]2;%s\a" "$1" "$1"; }

# ── prd — Create a GitHub issue via interactive Q&A ────────────
# Usage: just type "prd" — no arguments needed

prd() {
  _cwfl_require_git || return 1

  local repo=$(_cwfl_get_repo)
  if [ -z "$repo" ]; then
    _cwfl_err "Could not determine GitHub repo. Make sure 'gh' is configured."
    return 1
  fi

  local user_prompt="$*"

  _cwfl_set_title "PRD"

  local system_prompt
  system_prompt=$(cat "$CWFL_DIR/prompts/prd-agent.md")

  local initial_msg="Project repo: $repo."
  if [ -n "$user_prompt" ]; then
    initial_msg="$initial_msg The user's initial idea: $user_prompt"
  else
    initial_msg="$initial_msg Start by reading the codebase, then ask what I'd like to build."
  fi

  claude --model "$CWFL_MODEL" \
    --system-prompt "$system_prompt" \
    "$initial_msg"
}

# ── impl — Full autonomous implementation pipeline ─────────────
# Shell script IS the orchestrator. Each agent is a separate claude -p
# process with its own context window (unbiased QA, fresh perspective).

impl() {
  _cwfl_require_git || return 1

  local issue_num="$1"
  if [ -z "$issue_num" ]; then
    echo "Usage: impl <issue-number>"
    return 1
  fi

  # Validate issue exists
  if ! gh issue view "$issue_num" &>/dev/null; then
    _cwfl_err "Issue #$issue_num not found."
    return 1
  fi

  local repo=$(_cwfl_get_repo)
  if [ -z "$repo" ]; then
    _cwfl_err "Could not determine GitHub repo."
    return 1
  fi

  local project_root
  project_root=$(git rev-parse --show-toplevel)

  local prod_url
  prod_url=$(_cwfl_get_prod_url)

  local branch_name="issue-${issue_num}"
  local worktree_path="${project_root}/.worktrees/${branch_name}"

  echo "╔══════════════════════════════════════════════════╗"
  echo "║  Claude Workflow — Issue #${issue_num}"
  echo "╚══════════════════════════════════════════════════╝"
  echo ""
  echo "  Repository:  $repo"
  echo "  Branch:      $branch_name"
  echo "  Worktree:    $worktree_path"
  echo "  Prod URL:    ${prod_url:-"(not set)"}"
  echo ""

  # ── Step 0: Create worktree ──
  echo "▶ Creating worktree..."
  if git branch --list "$branch_name" | grep -q "$branch_name"; then
    git worktree add "$worktree_path" "$branch_name" 2>&1 || {
      _cwfl_err "Could not create worktree. Try: cwfl-clean"; return 1
    }
  else
    git worktree add -b "$branch_name" "$worktree_path" 2>&1 || {
      _cwfl_err "Could not create worktree."; return 1
    }
  fi

  # Symlink node_modules
  if [ -d "$project_root/node_modules" ] && [ ! -d "$worktree_path/node_modules" ]; then
    ln -s "$project_root/node_modules" "$worktree_path/node_modules"
  fi

  # Copy .env files
  for envfile in .env .env.local .env.development.local; do
    if [ -f "$project_root/$envfile" ] && [ ! -f "$worktree_path/$envfile" ]; then
      cp "$project_root/$envfile" "$worktree_path/$envfile"
    fi
  done

  # Copy untracked docs
  for docfile in CLAUDE.md AGENTS.md; do
    if [ -f "$project_root/$docfile" ] && [ ! -f "$worktree_path/$docfile" ]; then
      cp "$project_root/$docfile" "$worktree_path/$docfile"
    fi
  done

  echo "  Worktree ready."
  echo ""

  # ── Step 1: Plan (interactive — user approves) ──
  echo "═══════════════════════════════════════════════════"
  echo "  PHASE 1: PLANNING"
  echo "═══════════════════════════════════════════════════"
  echo ""
  _cwfl_set_title "Plan #$issue_num"

  local issue_body
  issue_body=$(gh issue view "$issue_num" --json title,body,labels 2>&1)

  echo "Issue #$issue_num loaded. Generating implementation plan..."
  echo ""

  _cwfl_run_agent \
    "$CWFL_DIR/prompts/orchestrator.md" \
    "$CWFL_MAX_BUDGET" \
    "$issue_num" "$worktree_path" "$repo" "$prod_url" \
    "Read CLAUDE.md in the worktree, then fetch issue #${issue_num} with 'gh issue view ${issue_num} --json title,body,labels'. Propose a concise implementation plan. List: 1) requirements, 2) files to modify, 3) tests to add, 4) risks. Output ONLY the plan, nothing else."

  echo ""
  echo "─────────────────────────────────────────────────"
  echo -n "Approve this plan? (y/n): "
  read -r approval
  if [[ "$approval" != "y" && "$approval" != "Y" ]]; then
    echo "Pipeline aborted."
    return 0
  fi

  # Post pipeline start comment
  gh issue comment "$issue_num" --body "[orchestrator] Pipeline started for Issue #${issue_num}." 2>/dev/null

  # ── Step 2: Dev Agent (own context window) ──
  local attempt=0
  local qa_result="FAIL"
  local qa_report=""

  while [[ "$qa_result" == "FAIL" && $attempt -lt $CWFL_MAX_QA_RETRIES ]]; do
    attempt=$((attempt + 1))

    echo ""
    echo "═══════════════════════════════════════════════════"
    echo "  PHASE 2: DEV AGENT (attempt $attempt/$CWFL_MAX_QA_RETRIES)"
    echo "═══════════════════════════════════════════════════"
    echo ""
    _cwfl_set_title "Dev #$issue_num ($attempt)"

    local dev_extra=""
    if [[ -n "$qa_report" ]]; then
      dev_extra="

IMPORTANT — This is retry attempt $attempt. The QA agent found these issues on the previous attempt. Fix ALL of them:

$qa_report"
    fi

    echo "Dev agent working... (this may take several minutes)"
    echo ""

    _cwfl_run_agent \
      "$CWFL_DIR/prompts/dev-agent.md" \
      "$CWFL_DEV_BUDGET" \
      "$issue_num" "$worktree_path" "$repo" "$prod_url" \
      "Implement GitHub issue #${issue_num}. Read CLAUDE.md first for project context.${dev_extra}"

    # Post dev completion comment
    gh issue comment "$issue_num" --body "[dev agent] Implementation complete (attempt $attempt).

$(echo "$CWFL_LAST_OUTPUT" | tail -20)" 2>/dev/null

    # ── Step 3: QA Agent (fresh context — unbiased) ──
    echo ""
    echo "═══════════════════════════════════════════════════"
    echo "  PHASE 3: QA AGENT (attempt $attempt/$CWFL_MAX_QA_RETRIES)"
    echo "═══════════════════════════════════════════════════"
    echo ""
    _cwfl_set_title "QA #$issue_num ($attempt)"

    echo "QA agent verifying... (fresh context, independent review)"
    echo ""

    _cwfl_run_agent \
      "$CWFL_DIR/prompts/qa-agent.md" \
      "$CWFL_QA_BUDGET" \
      "$issue_num" "$worktree_path" "$repo" "$prod_url" \
      "Run QA verification for GitHub issue #${issue_num}. Read CLAUDE.md first. You are an independent QA agent — verify the implementation from scratch. Check the code changes with 'gh pr diff' or 'git diff main', run the tests, and give a verdict: PASS, PASS-WITH-NITS, or FAIL. If FAIL, provide a numbered fix list."

    # Determine verdict from captured output
    if echo "$CWFL_LAST_OUTPUT" | grep -qi "PASS-WITH-NITS\|verdict.*PASS"; then
      qa_result="PASS"
    elif echo "$CWFL_LAST_OUTPUT" | grep -qi "PASS"; then
      qa_result="PASS"
    else
      qa_result="FAIL"
      qa_report="$CWFL_LAST_OUTPUT"
    fi

    # Post QA comment
    gh issue comment "$issue_num" --body "[qa agent] Verdict: $qa_result (attempt $attempt).

$(echo "$CWFL_LAST_OUTPUT" | tail -20)" 2>/dev/null

    if [[ "$qa_result" == "FAIL" && $attempt -lt $CWFL_MAX_QA_RETRIES ]]; then
      echo ""
      echo "⚠ QA FAILED — Looping back to Dev agent (attempt $((attempt + 1)))"
    fi
  done

  # Check if QA ultimately passed
  if [[ "$qa_result" == "FAIL" ]]; then
    echo ""
    echo "═══════════════════════════════════════════════════"
    echo "  ❌ QA FAILED after $CWFL_MAX_QA_RETRIES attempts"
    echo "═══════════════════════════════════════════════════"
    gh issue comment "$issue_num" --body "[orchestrator] ❌ QA failed after $CWFL_MAX_QA_RETRIES attempts. Manual intervention needed." 2>/dev/null
    echo ""
    echo "Worktree preserved at: $worktree_path"
    return 1
  fi

  # ── Step 4: Merge Agent (own context window) ──
  echo ""
  echo "═══════════════════════════════════════════════════"
  echo "  PHASE 4: MERGE AGENT"
  echo "═══════════════════════════════════════════════════"
  echo ""
  _cwfl_set_title "Merge #$issue_num"

  echo "Merge agent working..."
  echo ""

  _cwfl_run_agent \
    "$CWFL_DIR/prompts/merge-agent.md" \
    "$CWFL_MERGE_BUDGET" \
    "$issue_num" "$worktree_path" "$repo" "$prod_url" \
    "Merge the PR for GitHub issue #${issue_num}. Find the PR with 'gh pr list --head issue-${issue_num}', wait for CI checks, then merge with --squash --delete-branch."

  gh issue comment "$issue_num" --body "[merge agent] PR merged.

$(echo "$CWFL_LAST_OUTPUT" | tail -10)" 2>/dev/null

  # ── Step 5: Production QA (own context window) ──
  if [ -n "$prod_url" ]; then
    echo ""
    echo "═══════════════════════════════════════════════════"
    echo "  PHASE 5: PRODUCTION QA"
    echo "═══════════════════════════════════════════════════"
    echo ""
    _cwfl_set_title "Prod-QA #$issue_num"

    echo "Waiting for deployment, then verifying production..."
    echo ""

    _cwfl_run_agent \
      "$CWFL_DIR/prompts/production-qa-agent.md" \
      "$CWFL_PRODQA_BUDGET" \
      "$issue_num" "$worktree_path" "$repo" "$prod_url" \
      "Run production QA for GitHub issue #${issue_num} against ${prod_url}. Wait for deployment, then run Playwright tests against the production URL. Close the issue if everything passes."

    gh issue comment "$issue_num" --body "[prod-qa agent] Production verification complete.

$(echo "$CWFL_LAST_OUTPUT" | tail -10)" 2>/dev/null
  fi

  # ── Done ──
  echo ""
  echo "═══════════════════════════════════════════════════"
  echo "  ✅ PIPELINE COMPLETE — Issue #${issue_num}"
  echo "═══════════════════════════════════════════════════"
  echo ""
  _cwfl_set_title "Done #$issue_num"

  gh issue comment "$issue_num" --body "[orchestrator] ✅ Pipeline complete for Issue #${issue_num}. Implemented, tested, merged, and verified." 2>/dev/null

  # Return to project root
  cd "$project_root"
  echo "Worktree at: $worktree_path"
  echo "To clean up: cwfl-clean"
}

# ── cwfl-doctor — Validate prerequisites ───────────────────────

cwfl-doctor() { bash "$CWFL_DIR/scripts/doctor.sh"; }

# ── cwfl-setup — Create CLAUDE.md in current project ──────────

cwfl-setup() {
  _cwfl_require_git || return 1

  if [ -f "CLAUDE.md" ]; then
    echo "CLAUDE.md already exists."
    echo -n "Overwrite? (y/N) "
    read -r response
    [[ "$response" == "y" || "$response" == "Y" ]] || { echo "Aborted."; return 0; }
  fi

  local project_name repo
  if [ -f "package.json" ]; then
    project_name=$(grep '"name"' package.json | head -1 | sed 's/.*: *"\(.*\)".*/\1/')
  fi
  project_name="${project_name:-$(basename "$(pwd)")}"
  repo=$(_cwfl_get_repo)

  echo "╔══════════════════════════════════════╗"
  echo "║  Claude Workflow — Project Setup     ║"
  echo "╚══════════════════════════════════════╝"
  echo ""
  echo "Project: $project_name"
  echo ""

  echo -n "Dev server command [npm run dev]: "; read -r dev_cmd; dev_cmd="${dev_cmd:-npm run dev}"
  echo -n "Build command [npm run build]: "; read -r build_cmd; build_cmd="${build_cmd:-npm run build}"
  echo -n "Test command [npx playwright test]: "; read -r test_cmd; test_cmd="${test_cmd:-npx playwright test}"
  echo -n "Lint command [npm run lint]: "; read -r lint_cmd; lint_cmd="${lint_cmd:-npm run lint}"
  echo -n "Production URL (e.g., https://myapp.vercel.app): "; read -r prod_url
  echo -n "Framework (e.g., Next.js, React, Node.js): "; read -r framework
  echo -n "Brief project description: "; read -r description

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
  echo "Created CLAUDE.md — review and add architecture details."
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
      echo "Removing: $(basename "$wt")"
      git worktree remove "$wt" --force 2>/dev/null
    done
    echo "Done."
  fi
}
