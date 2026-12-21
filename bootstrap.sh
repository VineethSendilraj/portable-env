#!/usr/bin/env bash
# bootstrap.sh - rebuild a portable AI agent environment on a fresh machine.
#
#   bash bootstrap.sh [--dry-run] [--profile core|media|all] [--skip-repos] [--skip-skills]
#                     [--force-skills] [--with-secrets-tools] [--workspace DIR]
#
# WORKSPACE_ROOT defaults to /workspace on Linux and ~/workspace on macOS.
#
# Supports macOS (Homebrew) and Debian/Ubuntu (apt). Idempotent: safe to re-run.
#   core   git gh tmux uv jq ripgrep node python3 + claude, codex, agy (Antigravity), gemini CLIs (+ grok if missing)
#   media  core + ffmpeg and sox (audio/video processing)
#   all    same as media, plus optional secret tooling (age, Bitwarden CLI; 1Password CLI where installable)
#
# Optional repos (cloned only when set):
#   KB_REPO             git URL of your knowledge-base repo, cloned into $WORKSPACE_ROOT/kb
#   CODE_FACTORY_REPO   git URL of a local agent-orchestrator repo, cloned into $WORKSPACE_ROOT/code-factory
# Optional skills directory to also link bundled skills into: SKILLS_DIR
# Never reads, writes, or copies credentials. CLI sign-ins are listed at the end.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DRY=0; PROFILE="core"; SKIP_REPOS=0; SKIP_SKILLS=0; FORCE_SKILLS=0; SECRETS_TOOLS=0
# WORKSPACE_ROOT: /workspace on Linux, ~/workspace on macOS (override with WORKSPACE_ROOT=... or --workspace).
# PORTABLE_WORKSPACE is kept as a backwards-compatible alias.
if [ -n "${WORKSPACE_ROOT:-}" ]; then WORKSPACE="$WORKSPACE_ROOT"
elif [ -n "${PORTABLE_WORKSPACE:-}" ]; then WORKSPACE="$PORTABLE_WORKSPACE"
elif [ "$(uname -s)" = Darwin ]; then WORKSPACE="$HOME/workspace"
else WORKSPACE="/workspace"; fi
KB_REPO="${KB_REPO:-}"   # optional: git URL of your knowledge-base repo
CODE_FACTORY_REPO="${CODE_FACTORY_REPO:-}"   # optional; otherwise restored from bundle/tools/code-factory if exported

usage() { sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'; }
log()  { printf '%s\n' "$*"; }
warn() { printf 'WARN: %s\n' "$*" >&2; }
have() { command -v "$1" >/dev/null 2>&1; }

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY=1 ;;
    --profile) PROFILE="${2:-}"; shift ;;
    --profile=*) PROFILE="${1#*=}" ;;
    --skip-repos) SKIP_REPOS=1 ;;
    --skip-skills) SKIP_SKILLS=1 ;;
    --force-skills) FORCE_SKILLS=1 ;;
    --with-secrets-tools) SECRETS_TOOLS=1 ;;
    --workspace) WORKSPACE="${2:-}"; WORKSPACE_ROOT="$WORKSPACE"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown arg: $1" >&2; usage; exit 2 ;;
  esac
  shift
done
case "$PROFILE" in core|media|all) ;; *) echo "bad --profile: $PROFILE (core|media|all)" >&2; exit 2 ;; esac
[ "$PROFILE" = all ] && SECRETS_TOOLS=1

# run CMD... : execute, or print when dry-running
run() {
  if [ "$DRY" = 1 ]; then printf '  [dry-run]'; printf ' %q' "$@"; printf '\n'; else "$@"; fi
}
# run_sh STRING : same for a shell snippet (pipes)
run_sh() {
  if [ "$DRY" = 1 ]; then printf '  [dry-run] %s\n' "$1"; else bash -c "$1"; fi
}

case "$(uname -s)" in
  Darwin) OS=macos ;;
  Linux)
    if [ -r /etc/os-release ] && grep -qiE '^(ID|ID_LIKE)=.*(debian|ubuntu)' /etc/os-release; then OS=debian
    else OS=linux-other; fi ;;
  *) OS=unsupported ;;
esac
[ "$OS" = unsupported ] && { echo "unsupported OS: $(uname -s)" >&2; exit 1; }
[ "$OS" = linux-other ] && warn "non Debian/Ubuntu Linux: system packages must be installed manually; continuing with user-level installs"

# Use the gh CLI's stored login for github.com clones when gh is signed in (no secrets copied).
GIT_AUTH=()
if have gh && gh auth status >/dev/null 2>&1; then
  GIT_AUTH=(-c credential.https://github.com.helper= -c 'credential.https://github.com.helper=!gh auth git-credential')
fi
SUDO=""
if [ "$(id -u)" -ne 0 ]; then SUDO="sudo"; fi
log "==> portable-env bootstrap  os=$OS  profile=$PROFILE  workspace=$WORKSPACE  dry-run=$DRY"

# ---------------------------------------------------------------- system packages
APT_UPDATED=0
apt_install() {
  [ "$OS" = debian ] || { warn "skipping apt install: $*"; return 0; }
  local missing=() p
  for p in "$@"; do
    # installed via apt, or the tool is already on PATH from another source (e.g. gh in /usr/local/bin)
    if dpkg -s "$p" >/dev/null 2>&1; then continue; fi
    case "$p" in python3-pip) have pip3 && continue ;; esac
    case "$p" in git|gh|tmux|jq|curl|python3|ffmpeg|sox|dvisvgm) have "$p" && continue ;; ripgrep) have rg && continue ;; esac
    missing+=("$p")
  done
  [ ${#missing[@]} -eq 0 ] && { log "  apt: already installed: $*"; return 0; }
  if [ "$APT_UPDATED" = 0 ]; then run $SUDO env DEBIAN_FRONTEND=noninteractive apt-get update -qq || warn "apt-get update failed"; APT_UPDATED=1; fi
  run $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${missing[@]}" || warn "apt install failed: ${missing[*]}"
}
brew_install() {
  local missing=() p
  for p in "$@"; do brew list --formula "$p" >/dev/null 2>&1 || missing+=("$p"); done
  [ ${#missing[@]} -eq 0 ] && { log "  brew: already installed: $*"; return 0; }
  run brew install "${missing[@]}" || warn "brew install failed: ${missing[*]}"
}

if [ "$OS" = macos ] && ! have brew; then
  if [ "$DRY" = 1 ]; then log "  [dry-run] install Homebrew (https://brew.sh)"; else
    /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
    [ -x /opt/homebrew/bin/brew ] && eval "$(/opt/homebrew/bin/brew shellenv)"
  fi
fi

log "==> core system packages"
if [ "$OS" = debian ]; then
  apt_install git gh tmux jq ripgrep curl ca-certificates python3 python3-venv python3-pip
elif [ "$OS" = macos ]; then
  brew_install git gh tmux jq ripgrep python
fi

log "==> node"
if have node && have npm; then log "  node present: $(node --version)"
elif [ "$OS" = debian ]; then
  # Distro node can be old; use NodeSource LTS if node is missing.
  run_sh "curl -fsSL https://deb.nodesource.com/setup_lts.x | $SUDO -E bash - && $SUDO apt-get install -y nodejs"
elif [ "$OS" = macos ]; then brew_install node
fi

log "==> uv"
if have uv || [ -x "$HOME/.local/bin/uv" ]; then log "  uv present"
else run_sh "curl -LsSf https://astral.sh/uv/install.sh | sh"; fi

# ---------------------------------------------------------------- agent CLIs (npm, user prefix fallback)
npm_global() { # npm_global BIN PACKAGE
  local bin="$1" pkg="$2"
  if have "$bin"; then log "  $bin present: $(command -v "$bin")"; return 0; fi
  if [ "$DRY" = 1 ]; then log "  [dry-run] npm install -g $pkg   # installs $bin"; return 0; fi
  have npm || { warn "npm missing; cannot install $pkg"; return 0; }
  npm install -g "$pkg" >/dev/null 2>&1 || npm install -g --prefix "$HOME/.local" "$pkg" >/dev/null 2>&1 \
    || warn "failed to install $pkg"
  have "$bin" || [ -x "$HOME/.local/bin/$bin" ] && log "  $bin installed" || warn "$bin still not on PATH (add ~/.local/bin and npm's global bin to PATH)"
}
log "==> agent CLIs"
npm_global claude @anthropic-ai/claude-code
npm_global codex  @openai/codex
npm_global gemini @google/gemini-cli
# Google Antigravity CLI (agy) replaces gemini-cli for personal / Google AI Pro accounts.
if have agy || [ -x "$HOME/.local/bin/agy" ]; then log "  agy present"
else
  log "  installing agy (Google Antigravity CLI) -> ~/.local/bin/agy"
  run_sh "curl -fsSL https://antigravity.google/cli/install.sh | bash" || warn "agy install failed; install manually from https://antigravity.google/cli"
fi
if have grok || [ -x "$HOME/.local/bin/grok" ]; then log "  grok present"
else warn "grok (Grok Build CLI) not found: install it with the official Grok Build installer for this OS, then run 'grok login'"; fi

install_bw_linux() {
  local arch asset tag tmpd
  case "$(uname -m)" in
    x86_64|amd64) arch=linux ;;
    aarch64|arm64) arch=linux-arm64 ;;
    *) arch="" ;;
  esac
  if [ "$DRY" = 1 ]; then
    log "  [dry-run] install official Bitwarden CLI (${arch:-linux}) from https://github.com/bitwarden/clients/releases into ~/.local/bin/bw (fallback: npm install -g @bitwarden/cli)"
    return 0
  fi
  if [ -n "$arch" ] && have unzip && have curl; then
    tmpd="$(mktemp -d)"
    tag="$(curl -fsSL 'https://api.github.com/repos/bitwarden/clients/releases?per_page=30' 2>/dev/null \
      | { if have jq; then jq -r '[.[] | select(.tag_name | startswith("cli-v"))][0].tag_name // empty'; else grep -o '"tag_name": *"cli-v[^"]*"' | head -1 | sed 's/.*"\(cli-v[^"]*\)"/\1/'; fi; } || true)"
    if [ -n "$tag" ]; then
      asset="bw-oss-$arch-${tag#cli-v}.zip"
      if curl -fsSL -o "$tmpd/$asset" "https://github.com/bitwarden/clients/releases/download/$tag/$asset" \
         && unzip -oq "$tmpd/$asset" -d "$tmpd" && [ -f "$tmpd/bw" ]; then
        mkdir -p "$HOME/.local/bin" && install -m 755 "$tmpd/bw" "$HOME/.local/bin/bw" && log "  bw installed: $HOME/.local/bin/bw ($tag)"
      fi
    fi
    rm -rf "$tmpd"
  fi
  if ! have bw && [ ! -x "$HOME/.local/bin/bw" ]; then npm_global bw @bitwarden/cli; fi
  have bw || [ -x "$HOME/.local/bin/bw" ] || warn "Bitwarden CLI not installed; see https://bitwarden.com/help/cli/"
}

# ---------------------------------------------------------------- secret tooling (optional)
if [ "$SECRETS_TOOLS" = 1 ]; then
  log "==> optional secret tooling (age, Bitwarden CLI, 1Password CLI)"
  if have age; then log "  age present"
  elif [ "$OS" = debian ]; then apt_install age
  elif [ "$OS" = macos ]; then brew_install age; fi
  if have op; then log "  op present"
  elif [ "$OS" = macos ]; then run brew install --cask 1password-cli || warn "1password-cli install failed"
  else log "  1Password CLI: install manually from https://developer.1password.com/docs/cli/get-started/ (needs 1Password's apt repo)"; fi
  # Bitwarden CLI (free, open-source password manager): Homebrew on macOS; on Linux the
  # official standalone binary from GitHub releases into ~/.local/bin, falling back to npm.
  if have bw || [ -x "$HOME/.local/bin/bw" ]; then log "  bw (Bitwarden CLI) present"
  elif [ "$OS" = macos ]; then run brew install bitwarden-cli || warn "bitwarden-cli install failed"
  else install_bw_linux; fi
fi

# ---------------------------------------------------------------- media tools
if [ "$PROFILE" = media ] || [ "$PROFILE" = all ]; then
  log "==> media tools (ffmpeg, sox)"
  if [ "$OS" = debian ]; then apt_install ffmpeg sox
  elif [ "$OS" = macos ]; then brew_install ffmpeg sox; fi
fi

# ---------------------------------------------------------------- repos
ensure_repo() { # ensure_repo NAME URL DIR
  local name="$1" url="$2" dir="$3"
  if [ -d "$dir/.git" ]; then
    log "  $name present at $dir; fetching updates"
    run git "${GIT_AUTH[@]}" -C "$dir" fetch --quiet origin || warn "$name fetch failed (offline or no access)"
  elif [ -e "$dir" ]; then
    log "  $name exists at $dir (not a git repo); leaving as is"
  elif [ -n "$url" ]; then
    log "  cloning $name -> $dir"
    run git "${GIT_AUTH[@]}" clone --quiet "$url" "$dir" || warn "$name clone failed (private repo: run 'gh auth login' first)"
  else
    return 1
  fi
}
if [ "$SKIP_REPOS" = 0 ]; then
  log "==> repos"
  if [ -n "$KB_REPO" ]; then ensure_repo kb "$KB_REPO" "$WORKSPACE/kb" || true
  else log "  KB_REPO not set; skipping knowledge-base clone"; fi
  if ! ensure_repo code-factory "$CODE_FACTORY_REPO" "$WORKSPACE/code-factory"; then
    if [ -d "$ROOT/bundle/tools/code-factory" ]; then
      log "  restoring code-factory from bundle/tools -> $WORKSPACE/code-factory"
      run mkdir -p "$WORKSPACE/code-factory"
      run cp -Rp "$ROOT/bundle/tools/code-factory/." "$WORKSPACE/code-factory/"
    fi
  fi
  if [ -f "$WORKSPACE/code-factory/package.json" ]; then
    if [ -d "$WORKSPACE/code-factory/node_modules" ]; then log "  code-factory node_modules present"
    elif [ "$DRY" = 1 ]; then log "  [dry-run] (cd $WORKSPACE/code-factory && npm install)   # local claude/codex/gemini"
    elif have npm; then (cd "$WORKSPACE/code-factory" && npm install --silent) || warn "code-factory npm install failed"; fi
  fi
fi

# ---------------------------------------------------------------- skills
link_skills() { # link_skills DEST_DIR
  local dest="$1" s name target
  run mkdir -p "$dest"
  for s in "$ROOT"/bundle/skills/*/; do
    [ -d "$s" ] || continue
    name="$(basename "$s")"; target="$dest/$name"
    if [ -L "$target" ] && [ "$(readlink "$target")" = "${s%/}" ]; then continue; fi
    if [ -e "$target" ] || [ -L "$target" ]; then
      if [ "$FORCE_SKILLS" = 1 ]; then run rm -rf "$target"
      else log "  exists, kept (use --force-skills to replace): $target"; continue; fi
    fi
    run ln -s "${s%/}" "$target"
  done
}
if [ "$SKIP_SKILLS" = 0 ]; then
  log "==> skills"
  if [ ! -d "$ROOT/bundle/skills" ]; then
    log "  no bundle/skills in this checkout (run scripts/export-logic.sh on your source machine to bundle your skills); skipping"
  else
    link_skills "$HOME/.claude/skills"
    link_skills "$HOME/.cursor/skills"
    [ -d "$HOME/.codex" ] && link_skills "$HOME/.codex/skills"
    [ -d "$HOME/.grok" ] && link_skills "$HOME/.grok/skills"
    if [ -n "${SKILLS_DIR:-}" ]; then link_skills "$SKILLS_DIR"; fi
  fi
fi

# ---------------------------------------------------------------- MCP configs
log "==> MCP client configs (generated into $ROOT/out/mcp, not installed automatically)"
if [ "$DRY" = 1 ]; then log "  [dry-run] python3 scripts/export-mcp.py --target all --out $ROOT/out/mcp"
else python3 "$ROOT/scripts/export-mcp.py" --target all --out "$ROOT/out/mcp" >/dev/null && log "  generated"; fi

# ---------------------------------------------------------------- summary
log "==> summary"
for c in git gh tmux uv jq rg node python3 claude codex agy gemini grok op bw age ffmpeg pdflatex dvisvgm; do
  p="$(command -v "$c" 2>/dev/null || true)"
  [ -z "$p" ] && [ -x "$HOME/.local/bin/$c" ] && p="$HOME/.local/bin/$c"
  printf '  %-9s %s\n' "$c" "${p:-missing}"
done
if [ "$DRY" = 1 ]; then log "==> dry run complete (nothing changed)"; exit 0; fi
log "==> sign-ins (one time per OS/platform):"
bash "$ROOT/scripts/hydrate-secrets.sh" --check || true
log "==> done. See MIGRATION.md for the <2 minute login checklist."
