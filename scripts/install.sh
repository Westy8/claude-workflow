#!/bin/bash
# claude-workflow installer — adds source line to .zshrc

CWFL_DIR="${CWFL_DIR:-$HOME/claude-workflow}"
SOURCE_LINE="source \"\$HOME/claude-workflow/zsh/claude-workflow.zsh\""

echo "╔══════════════════════════════════════╗"
echo "║  Claude Workflow — Install           ║"
echo "╚══════════════════════════════════════╝"
echo ""

# Check if already sourced
if grep -q "claude-workflow.zsh" ~/.zshrc 2>/dev/null; then
  echo "Already installed in ~/.zshrc"
  echo "Run 'source ~/.zshrc' to reload, or open a new terminal."
  exit 0
fi

# Add to .zshrc
echo "" >> ~/.zshrc
echo "# Claude Workflow — parallel AI agent orchestration" >> ~/.zshrc
echo "$SOURCE_LINE" >> ~/.zshrc

echo "Added to ~/.zshrc:"
echo "  $SOURCE_LINE"
echo ""
echo "Run 'source ~/.zshrc' to activate, or open a new terminal."
echo ""
echo "Next steps:"
echo "  1. cd into your project"
echo "  2. Run: cwfl-setup    (creates CLAUDE.md for your project)"
echo "  3. Run: cwfl-doctor   (validates everything is working)"
echo "  4. Run: prd \"your idea\"  (creates a GitHub issue)"
echo "  5. Run: impl <number>    (implements the issue)"
