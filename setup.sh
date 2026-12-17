#!/usr/bin/env bash
set -euo pipefail

# Oracle Setup Script — Install tools + skills for Oracle system
# Usage: ./setup.sh [--check-only] [--skip-mcp] [--skip-skills]

# Pinned versions — override with env vars, e.g. ARRA_ORACLE_REF=v26.12.9 ./setup.sh
# Find newer ones: gh release list -R Soul-Brews-Studio/oracle-skills-cli
#                  gh release list -R Soul-Brews-Studio/arra-oracle
# (arra-oracle's `main` branch is stale; releases are cut from `alpha`.)
ORACLE_SKILLS_REF="${ORACLE_SKILLS_REF:-v26.7.25}"
ARRA_ORACLE_REF="${ARRA_ORACLE_REF:-v26.12.8-alpha.1521}"

is_windows=false
case "${OSTYPE:-}" in msys*|cygwin*|win32*) is_windows=true ;; esac

GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

check_only=false
skip_mcp=false
skip_skills=false

for arg in "$@"; do
  case $arg in
    --check-only) check_only=true ;;
    --skip-mcp) skip_mcp=true ;;
    --skip-skills) skip_skills=true ;;
  esac
done

ok()   { echo -e "  ${GREEN}✓${NC} $1"; }
fail() { echo -e "  ${RED}✗${NC} $1"; }
warn() { echo -e "  ${YELLOW}!${NC} $1"; }
info() { echo -e "  ${BLUE}→${NC} $1"; }

echo ""
echo "========================================="
echo "  Oracle Setup — Tool Check"
echo "========================================="
echo ""

missing=()

# Check each prerequisite
if command -v node &>/dev/null; then
  ok "Node.js $(node --version)"
else
  fail "Node.js — not found"
  missing+=("node")
fi

if command -v bun &>/dev/null; then
  ok "Bun $(bun --version 2>/dev/null || echo '?')"
else
  fail "Bun — not found"
  missing+=("bun")
fi

if command -v git &>/dev/null; then
  ok "Git $(git --version | cut -d' ' -f3)"
else
  fail "Git — not found"
  missing+=("git")
fi

if command -v gh &>/dev/null; then
  ok "GitHub CLI $(gh --version | head -1 | cut -d' ' -f3)"
  if gh auth status &>/dev/null 2>&1; then
    ok "GitHub CLI — authenticated"
  else
    warn "GitHub CLI — not logged in (run: gh auth login)"
  fi
else
  fail "GitHub CLI — not found"
  missing+=("gh")
fi

if command -v claude &>/dev/null; then
  ok "Claude Code $(claude --version 2>/dev/null || echo '?')"
else
  fail "Claude Code — not found"
  missing+=("claude")
fi

if command -v tmux &>/dev/null; then
  ok "tmux $(tmux -V | cut -d' ' -f2)"
else
  warn "tmux — not found (optional, needed for multi-oracle)"
fi

if $is_windows; then
  ps_policy=$(powershell.exe -NoProfile -Command "Get-ExecutionPolicy -Scope CurrentUser; Get-ExecutionPolicy -Scope LocalMachine" 2>/dev/null | tr -d '\r' | grep -v Undefined | head -1 || true)
  if [ -z "$ps_policy" ] || [ "$ps_policy" = "Restricted" ]; then
    warn "PowerShell execution policy is Restricted — npm commands (npm.ps1, claude.ps1) won't run in PowerShell."
    echo "    Use npm.cmd / claude.cmd, or: Set-ExecutionPolicy -Scope CurrentUser RemoteSigned"
  fi
fi

echo ""

if [ ${#missing[@]} -eq 0 ]; then
  echo -e "${GREEN}All prerequisites installed!${NC}"
else
  echo -e "${YELLOW}Missing: ${missing[*]}${NC}"
fi

if $check_only; then
  echo ""
  echo "Run without --check-only to install missing tools."
  exit 0
fi

# Install missing tools
if [[ " ${missing[*]} " == *" bun "* ]]; then
  echo ""
  info "Installing Bun..."
  if $is_windows; then
    powershell.exe -NoProfile -Command "irm bun.sh/install.ps1 | iex"
  else
    curl -fsSL https://bun.sh/install | bash
  fi
  export BUN_INSTALL="$HOME/.bun"
  export PATH="$BUN_INSTALL/bin:$PATH"
  ok "Bun installed"
fi

if [[ " ${missing[*]} " == *" node "* ]]; then
  echo ""
  warn "Node.js not found. Install via:"
  echo "  curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v0.40.3/install.sh | bash"
  echo "  nvm install --lts"
  echo ""
  echo "Then re-run this script."
  exit 1
fi

if [[ " ${missing[*]} " == *" claude "* ]]; then
  echo ""
  info "Installing Claude Code..."
  if $is_windows; then
    # Native installer → claude.exe. npm's claude.ps1 shim is blocked by PowerShell's
    # default "Restricted" execution policy, so `claude` wouldn't run in PowerShell.
    powershell.exe -NoProfile -Command "irm https://claude.ai/install.ps1 | iex"
    export PATH="$HOME/.local/bin:$PATH"
  else
    npm install -g @anthropic-ai/claude-code
  fi
  ok "Claude Code installed"
fi

if [[ " ${missing[*]} " == *" gh "* ]]; then
  echo ""
  warn "GitHub CLI not found. Install:"
  if [[ "$OSTYPE" == "darwin"* ]]; then
    echo "  brew install gh"
  elif $is_windows; then
    echo "  winget install --id GitHub.cli -e"
    echo "  (then open a new terminal so gh is on PATH)"
  else
    echo "  See https://cli.github.com/"
  fi
fi

# Install oracle-skills-cli
if ! $skip_skills; then
  echo ""
  echo "========================================="
  echo "  Installing Oracle Skills"
  echo "========================================="
  echo ""

  # oracle-skills is not published on npm — run it straight from its GitHub release.
  skills_pkg="oracle-skills@github:Soul-Brews-Studio/oracle-skills-cli#${ORACLE_SKILLS_REF}"
  info "Installing standard + soul skills globally (${ORACLE_SKILLS_REF})..."
  if bunx --bun "$skills_pkg" install -g -y -p standard +soul; then
    ok "Skills installed"
  else
    warn "Skills install failed — retry manually:"
    echo "    bunx --bun \"$skills_pkg\" install -g -y -p standard +soul"
    cert_hint=true
  fi
fi

# Add oracle-v2 MCP
if ! $skip_mcp; then
  echo ""
  echo "========================================="
  echo "  Adding oracle-v2 MCP Server"
  echo "========================================="
  echo ""

  # Install once instead of `bunx` at launch: bunx re-resolves ~400 deps (~100 s) on
  # every start, past Claude Code's 30 s MCP startup timeout.
  arra_pkg="arra-oracle@github:Soul-Brews-Studio/arra-oracle#${ARRA_ORACLE_REF}"
  arra_entry="${BUN_INSTALL:-$HOME/.bun}/install/global/node_modules/arra-oracle/bin/arra.ts"

  info "Installing arra-oracle ${ARRA_ORACLE_REF} (first time takes 1-2 minutes)..."
  if bun add -g "$arra_pkg" && [ -f "$arra_entry" ]; then
    ok "arra-oracle installed"

    info "Registering oracle-v2 with Claude Code (user scope, stdio MCP mode)..."
    claude mcp remove oracle-v2 -s user &>/dev/null || true
    if claude mcp add oracle-v2 -s user -- "$(command -v bun)" "$arra_entry" mcp; then
      ok "oracle-v2 MCP added — check it with: claude mcp list"
    else
      warn "MCP add failed — add manually:"
      echo "    claude mcp add oracle-v2 -s user -- \"$(command -v bun)\" \"$arra_entry\" mcp"
    fi
  else
    warn "arra-oracle install failed — retry manually: bun add -g \"$arra_pkg\""
    cert_hint=true
  fi
fi

if ${cert_hint:-false}; then
  echo ""
  warn "If the error above says UNABLE_TO_GET_ISSUER_CERT_LOCALLY, your network inspects TLS."
  echo "    Don't turn off SSL checks — set NODE_EXTRA_CA_CERTS to a PEM file of your trusted"
  echo "    root certificates and re-run. See Step 3 in CLAUDE.md for a Windows export snippet."
fi

echo ""
echo "========================================="
echo -e "  ${GREEN}Setup Complete!${NC}"
echo "========================================="
echo ""
echo "Next steps:"
echo "  1. Create your Oracle repo: gh repo create my-oracle --public --clone"
echo "  2. Open Claude Code in it: cd my-oracle && claude"
echo "  3. Tell Claude: \"ช่วยสร้าง Oracle ให้หน่อย\""
echo ""
echo "Or let Claude do everything — open this repo in Claude Code"
echo "and say: \"Help me set up my Oracle\""
echo ""
