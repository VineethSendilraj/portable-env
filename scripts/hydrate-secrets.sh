#!/usr/bin/env bash
# hydrate-secrets.sh - zero-plaintext secret hydration + login status check.
#
#   bash scripts/hydrate-secrets.sh --check [--strict]
#       Report which env vars are set (shell or hydrated file) and whether each
#       CLI (claude, codex, gh, grok, agy, gemini) is signed in. NEVER prints values.
#       --strict: exit 1 if any required var is unset or any CLI is not signed in.
#
#   bash scripts/hydrate-secrets.sh --backend 1password [--out FILE] [--force]
#       op inject -i secrets/op-template.env -o FILE   (one Touch ID / passkey unlock)
#
#   bash scripts/hydrate-secrets.sh --backend age [--in FILE.age] [--identity FILE] [--out FILE] [--force]
#       Decrypt an age-encrypted .env (passphrase, age identity, or SSH key).
#
#   bash scripts/hydrate-secrets.sh --backend age --encrypt [--in PLAINTEXT.env] [--recipients FILE]
#       Create the encrypted bundle (default out: ~/.config/portable-env/env.age, outside the repo).
#
# Default --out: ${PORTABLE_ENV_HOME:-~/.config/portable-env}/.env (chmod 600).
# The output is refused if it would land inside this git repo.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PE_HOME="${PORTABLE_ENV_HOME:-$HOME/.config/portable-env}"
TEMPLATE="$ROOT/secrets/.env.template"
OP_TEMPLATE="$ROOT/secrets/op-template.env"
OUT="$PE_HOME/.env"
BACKEND=""; MODE="hydrate"; IN=""; IDENTITY=""; RECIPIENTS="$PE_HOME/age-recipients.txt"
FORCE=0; STRICT=0

usage() { sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//'; }
die() { echo "hydrate-secrets: $*" >&2; exit 1; }

while [ $# -gt 0 ]; do
  case "$1" in
    --check) MODE="check" ;;
    --strict) STRICT=1 ;;
    --backend) BACKEND="${2:-}"; shift ;;
    --backend=*) BACKEND="${1#*=}" ;;
    --out) OUT="${2:-}"; shift ;;
    --in) IN="${2:-}"; shift ;;
    --identity) IDENTITY="${2:-}"; shift ;;
    --recipients) RECIPIENTS="${2:-}"; shift ;;
    --encrypt) MODE="encrypt" ;;
    --force) FORCE=1 ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown arg: $1 (see --help)" ;;
  esac
  shift
done

var_names() { grep -E '^[A-Z][A-Z0-9_]*=' "$TEMPLATE" | cut -d= -f1; }

# Look up NAME in the hydrated file without printing its value. Prints "set"/"empty"/"absent".
file_state() {
  local name="$1" f="$2" line
  [ -f "$f" ] || { echo absent; return; }
  line="$(grep -E "^(export )?$name=" "$f" | tail -1 || true)"
  [ -n "$line" ] || { echo absent; return; }
  local val="${line#*=}"
  val="${val%\"}"; val="${val#\"}"; val="${val%\'}"; val="${val#\'}"
  [ -n "$val" ] && echo set || echo empty
}

check() {
  local problems=0 name shell_s file_s status
  echo "== Environment variables (values are never shown)"
  printf '  %-26s %-10s %-12s %s\n' "NAME" "SHELL" "HYDRATED" "STATUS"
  for name in $(var_names); do
    if [ -n "${!name:-}" ]; then shell_s="set"; else shell_s="unset"; fi
    file_s="$(file_state "$name" "$OUT")"
    if [ "$shell_s" = set ] || [ "$file_s" = set ]; then status="ok"; else status="missing"; fi
    printf '  %-26s %-10s %-12s %s\n' "$name" "$shell_s" "$file_s" "$status"
  done
  [ -f "$OUT" ] && echo "  hydrated file: $OUT" || echo "  hydrated file: $OUT (not present)"

  echo "== CLI logins"
  local tool state
  for tool in gh claude codex grok agy gemini; do
    state="$(cli_state "$tool")"
    printf '  %-8s %s\n' "$tool" "$state"
    case "$state" in "NOT signed in"*|"not installed"*) problems=$((problems+1)) ;; esac
  done

  echo "== Secret tooling"
  for tool in op age age-keygen sops; do
    printf '  %-10s %s\n' "$tool" "$(command -v "$tool" >/dev/null 2>&1 && echo installed || echo "not installed")"
  done

  echo "== Next steps"
  echo "  gh:     gh auth login"
  echo "  claude: claude   (then /login with your Claude Max account)"
  echo "  codex:  codex login   (or: codex login --device-auth on headless machines)"
  echo "  grok:   grok login   (or: grok login --device-auth)"
  echo "  agy:    agy login   (Google AI Pro account; agy replaces gemini-cli for personal/Pro accounts)"
  echo "  gemini: export GEMINI_API_KEY=... from the hydrated .env (free AI Studio key; API-key use only)"
  if [ "$STRICT" = 1 ] && [ "$problems" -gt 0 ]; then return 1; fi
  return 0
}

cli_state() {
  local tool="$1" out
  command -v "$tool" >/dev/null 2>&1 || { echo "not installed"; return; }
  case "$tool" in
    gh)
      if out="$(gh auth status 2>&1)" && printf '%s' "$out" | grep -q 'Logged in'; then
        echo "signed in ($(printf '%s' "$out" | sed -nE 's/.*account ([^ ]+).*/\1/p' | head -1))"
      else echo "NOT signed in -> gh auth login"; fi ;;
    claude)
      out="$(claude auth status 2>/dev/null || true)"
      if printf '%s' "$out" | grep -Eq '"loggedIn": *true'; then
        echo "signed in ($(printf '%s' "$out" | sed -nE 's/.*"authMethod": *"([^"]+)".*/\1/p' | head -1))"
      elif [ -n "${ANTHROPIC_API_KEY:-}" ]; then echo "using ANTHROPIC_API_KEY from env"
      else echo "NOT signed in -> claude, then /login"; fi ;;
    codex)
      out="$(codex login status 2>&1 || true)"
      if [ -n "$out" ] && ! printf '%s' "$out" | grep -qi 'not logged in'; then
        echo "signed in ($(printf '%s' "$out" | tail -1 | cut -c1-40))"
      elif [ -n "${OPENAI_API_KEY:-}" ]; then echo "using OPENAI_API_KEY from env"
      else echo "NOT signed in -> codex login"; fi ;;
    grok)
      # Only checks that a cached credential file exists; never reads it.
      if [ -s "$HOME/.grok/auth.json" ]; then echo "signed in (cached credentials present)"
      elif [ -n "${XAI_API_KEY:-}" ]; then echo "using XAI_API_KEY from env"
      else echo "NOT signed in -> grok login"; fi ;;
    agy)
      command -v agy >/dev/null 2>&1 || PATH="$HOME/.local/bin:$PATH"
      if ! command -v agy >/dev/null 2>&1; then echo "not installed"
      else
        # Only inspect the status text; never print account details.
        out="$(agy login --status 2>&1 || true)"
        if printf '%s' "$out" | grep -qi 'not signed in\|not logged in\|sign in'; then echo "NOT signed in -> agy login"
        elif [ -n "$out" ]; then echo "signed in"
        else echo "status unknown -> agy login --status"; fi
      fi ;;
    gemini)
      if [ -n "${GEMINI_API_KEY:-}" ] || [ "$(file_state GEMINI_API_KEY "$OUT")" = set ]; then echo "API key available (env or hydrated file)"
      elif [ -s "$HOME/.gemini/oauth_creds.json" ] || [ -s "$HOME/.gemini/gemini-credentials.json" ]; then echo "cached Google login present (personal OAuth may be discontinued in gemini-cli; API key recommended)"
      else echo "NOT signed in -> set GEMINI_API_KEY"; fi ;;
  esac
}

guard_out() {
  local abs; abs="$(mkdir -p "$(dirname "$OUT")" && cd "$(dirname "$OUT")" && pwd)/$(basename "$OUT")"
  case "$abs/" in "$ROOT"/*) die "refusing to write secrets inside the repo ($abs); choose --out outside $ROOT" ;; esac
  if [ -e "$OUT" ] && [ "$FORCE" != 1 ]; then die "$OUT already exists (use --force to overwrite)"; fi
}

hydrate_1password() {
  command -v op >/dev/null 2>&1 || die "1Password CLI (op) not installed. macOS: brew install --cask 1password-cli; Debian/Ubuntu: see https://developer.1password.com/docs/cli/get-started/"
  guard_out
  local tmp; tmp="$(mktemp "$PE_HOME/.hydrate.XXXXXX")"
  chmod 600 "$tmp"
  if ! op inject -i "$OP_TEMPLATE" -o "$tmp" -f >/dev/null; then rm -f "$tmp"; die "op inject failed (is the 1Password app unlocked / signed in, and do the op:// items exist?)"; fi
  mv "$tmp" "$OUT"; chmod 600 "$OUT"
  echo "hydrated $OUT via 1Password (values not shown)"
}

hydrate_age() {
  command -v age >/dev/null 2>&1 || die "age not installed. macOS: brew install age; Debian/Ubuntu: sudo apt-get install age"
  [ -n "$IN" ] || IN="$PE_HOME/env.age"
  [ -f "$IN" ] || die "encrypted bundle not found: $IN (create one with --backend age --encrypt, or pass --in)"
  guard_out
  local args=(-d -o "$OUT")
  if [ -n "$IDENTITY" ]; then args+=(-i "$IDENTITY")
  elif [ -f "$PE_HOME/age-identity.txt" ]; then args+=(-i "$PE_HOME/age-identity.txt")
  fi
  # With no identity, age prompts for the passphrase (if the file was encrypted with -p).
  age "${args[@]}" "$IN" || die "age decryption failed"
  chmod 600 "$OUT"
  echo "hydrated $OUT via age (values not shown)"
}

encrypt_age() {
  command -v age >/dev/null 2>&1 || die "age not installed"
  [ -n "$IN" ] || IN="$OUT"
  [ -f "$IN" ] || die "plaintext env not found: $IN"
  local dest="${PE_HOME}/env.age"
  mkdir -p "$PE_HOME"; chmod 700 "$PE_HOME"
  if [ -f "$RECIPIENTS" ]; then
    age -R "$RECIPIENTS" -o "$dest" "$IN"
  else
    echo "no recipients file at $RECIPIENTS; encrypting with a passphrase instead"
    age -p -o "$dest" "$IN"
  fi
  chmod 600 "$dest"
  echo "encrypted bundle written to $dest (keep it out of git; move it via USB/1Password/secure copy)"
}

case "$MODE" in
  check) check ;;
  encrypt) [ "$BACKEND" = age ] || die "--encrypt requires --backend age"; encrypt_age ;;
  hydrate)
    mkdir -p "$PE_HOME"; chmod 700 "$PE_HOME" 2>/dev/null || true
    case "$BACKEND" in
      1password|op) hydrate_1password ;;
      age) hydrate_age ;;
      "") die "choose --backend 1password|age, or use --check" ;;
      *) die "unknown backend: $BACKEND" ;;
    esac ;;
esac
