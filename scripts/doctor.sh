#!/bin/bash
# claude-workflow doctor — validates all prerequisites

CWFL_DIR="${CWFL_DIR:-$HOME/claude-workflow}"

PASS=0
FAIL=0
WARN=0

check() {
  local name="$1"
  local cmd="$2"
  local required="${3:-true}"

  if eval "$cmd" &>/dev/null; then
    echo "  ✅ $name"
    PASS=$((PASS + 1))
  elif [ "$required" = "true" ]; then
    echo "  ❌ $name"
    FAIL=$((FAIL + 1))
  else
    echo "  ⚠️  $name (optional)"
    WARN=$((WARN + 1))
  fi
}

echo "╔══════════════════════════════════════╗"
echo "║  Claude Workflow — Doctor            ║"
echo "╚══════════════════════════════════════╝"
echo ""

echo "CLI Tools:"
check "claude CLI installed" "command -v claude"
check "gh CLI installed" "command -v gh"
check "git installed" "command -v git"
check "uuidgen installed" "command -v uuidgen"
check "node installed" "command -v node"
check "npm installed" "command -v npm"

echo ""
echo "Authentication:"
check "gh authenticated" "gh auth status"

echo ""
echo "Prompt Files:"
for prompt in prd-agent orchestrator dev-agent qa-agent merge-agent production-qa-agent; do
  check "prompts/$prompt.md exists" "[ -f '$CWFL_DIR/prompts/$prompt.md' ]"
done

echo ""
echo "Shell Integration:"
check "claude-workflow.zsh exists" "[ -f '$CWFL_DIR/zsh/claude-workflow.zsh' ]"
check "Sourced in .zshrc" "grep -q 'claude-workflow.zsh' ~/.zshrc 2>/dev/null"

echo ""
echo "Terminal:"
# Check if Warp is the default terminal
DEFAULT_TERM=$(defaults read com.apple.LaunchServices/com.apple.launchservices.secure LSHandlers 2>/dev/null | grep -A2 'public.command' | grep -o 'dev.warp.*' | head -1)
if [ -n "$DEFAULT_TERM" ]; then
  echo "  ✅ Warp is default terminal for .command files"
  PASS=$((PASS + 1))
else
  echo "  ⚠️  Warp may not be default terminal for .command files"
  echo "     Set in: System Settings > Desktop & Dock > Default Terminal Application > Warp"
  echo "     Or ensure .command files open in Warp via Finder > Get Info"
  WARN=$((WARN + 1))
fi

echo ""
echo "Project (current directory):"
if git rev-parse --is-inside-work-tree &>/dev/null; then
  check "In a git repo" "true"
  check "CLAUDE.md exists" "[ -f CLAUDE.md ]" "false"
  check "GitHub remote configured" "gh repo view --json name" "false"
else
  echo "  ⚠️  Not in a git repository (run from a project directory for full check)"
  WARN=$((WARN + 1))
fi

echo ""
echo "────────────────────────────────"
echo "Results: ✅ $PASS passed, ❌ $FAIL failed, ⚠️  $WARN warnings"

if [ $FAIL -gt 0 ]; then
  echo ""
  echo "Fix the ❌ items above before using claude-workflow."
  exit 1
else
  echo ""
  echo "All required checks passed! 🎉"
  exit 0
fi
