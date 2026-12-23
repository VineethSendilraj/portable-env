#!/usr/bin/env bash
# export-logic.sh - snapshot your agent "logic" into bundle/ for migration.
#
#   bash scripts/export-logic.sh [--dry-run] [--zip [FILE]]
#
# --zip also writes the finished bundle as a zip snapshot (default FILE:
# out/os-snapshot.zip, which is git-ignored). If python3's zipfile
# is unavailable the zip step is skipped with a warning.
#
# Source roots are derived from WORKSPACE_ROOT (default: /workspace on Linux,
# ~/workspace on macOS), each overridable individually.
#
# Copies (read-only on the sources):
#   - user skills   $SKILLS_DIR   (default: first existing of ~/.claude/skills,
#                                  ~/.cursor/skills, $WORKSPACE_ROOT/skills)   -> bundle/skills/
#   - tools         $TOOLS        (space-separated directories, default: none;
#                                  only source files, never node_modules/state/logs) -> bundle/tools/<name>/
#   - docs          $DOCS_SRC     (directory; its top-level *.md files, default: none) -> bundle/docs/
#
# Safety: secret/auth/cookie files are never copied (name denylist), symlinks are
# skipped. CONFIDENTIAL guard: any path containing "confidential" or inside a
# "*-private" directory, plus any extra private paths/markers listed in the local
# (uncommitted) file $CONFIDENTIAL_MARKERS, is never copied; the final bundle is
# re-checked and the export ABORTS if any slipped through.
#   CONFIDENTIAL_MARKERS (default ~/.config/portable-env/confidential-markers.txt), lines:
#     path:<glob>      skip files whose resolved path matches the glob (case-insensitive)
#     dir:<path>       skip everything under this directory (symlinks resolved)
#     content:<regex>  skip files whose contents match (case-insensitive ERE)
# A built-in regex secret scanner runs over bundle/ and ABORTS
# (leaving the previous bundle untouched) if anything looks like a token or key.
# Nothing is committed or pushed; bundle/ contents (except bundle/README.md) are
# git-ignored by default. Review bundle/ before committing any of it.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [ -z "${WORKSPACE_ROOT:-}" ]; then
  if [ "$(uname -s)" = Darwin ]; then WORKSPACE_ROOT="$HOME/workspace"; else WORKSPACE_ROOT="/workspace"; fi
fi
if [ -z "${SKILLS_DIR:-}" ]; then
  for c in "$HOME/.claude/skills" "$HOME/.cursor/skills" "$WORKSPACE_ROOT/skills"; do
    if [ -d "$c" ]; then SKILLS_DIR="$c"; break; fi
  done
  SKILLS_DIR="${SKILLS_DIR:-$HOME/.claude/skills}"
fi
TOOLS="${TOOLS:-}"
DOCS_SRC="${DOCS_SRC:-}"
CONFIDENTIAL_MARKERS="${CONFIDENTIAL_MARKERS:-$HOME/.config/portable-env/confidential-markers.txt}"
DRY=0; ZIP=0; ZIP_FILE="$ROOT/out/os-snapshot.zip"
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY=1 ;;
    --zip) ZIP=1; if [ $# -gt 1 ] && [ "${2#-}" = "$2" ]; then ZIP_FILE="$2"; shift; fi ;;
    --zip=*) ZIP=1; ZIP_FILE="${1#--zip=}" ;;
    -h|--help) sed -n '2,28p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
  shift
done

# Never copy files with these names.
DENY_NAMES=( -name '.env' -o -name '.env.*' -o -name '*.env' -o -name 'auth.json' -o -name '*credentials*.json'
             -o -name 'oauth_creds.json' -o -name 'hosts.yml' -o -name '.netrc' -o -name '*.pem' -o -name '*.key'
             -o -name '*.p12' -o -name '*.pfx' -o -name '*.age' -o -name 'id_rsa*' -o -name 'id_ed25519*'
             -o -name '*cookie*' -o -name 'Cookies*' -o -name '*.sqlite' -o -name '.library-fingerprint'
             -o -name '*secret*' -o -name '*_token*' -o -name '*operator_key*' -o -name '*.jsonl' )
DENY_DIRS=( -name .secrets -o -name .next -o -name .pytest_cache -o -name node_modules -o -name .git -o -name state -o -name logs -o -name worktrees -o -name venv -o -name .venv -o -name __pycache__ )

STAGE="$(mktemp -d "${TMPDIR:-/tmp}/portable-env-export.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
COPIED=0; SKIPPED=0

log() { printf '%s\n' "$*"; }

# Confidential markers: generic built-ins plus optional local (uncommitted) markers.
MARK_PATH=(); MARK_DIR=(); MARK_CONTENT=()
if [ -f "$CONFIDENTIAL_MARKERS" ]; then
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ''|'#'*) continue ;; esac
    kind="${line%%:*}"; val="${line#*:}"
    [ -n "$val" ] || continue
    case "$kind" in
      path)    MARK_PATH+=("$(printf '%s' "$val" | tr '[:upper:]' '[:lower:]')") ;;
      dir)     MARK_DIR+=("$val") ;;
      content) MARK_CONTENT+=("$val") ;;
      *) printf 'WARN: ignoring unknown marker kind in %s: %s\n' "$CONFIDENTIAL_MARKERS" "$kind" >&2 ;;
    esac
  done < "$CONFIDENTIAL_MARKERS"
fi

# any_match_content FILE REGEX... -> 0 if any regex matches the file contents
any_match_content() {
  local f="$1"; shift
  local re
  for re in "$@"; do grep -qiE "$re" "$f" 2>/dev/null && return 0; done
  return 1
}

realpath_of() { python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$1"; }

# is_confidential PATH -> 0 if the file must never be exported
is_confidential() {
  local f="$1" real lower
  real="$(realpath_of "$f")"
  lower="$(printf '%s' "$real" | tr '[:upper:]' '[:lower:]')"
  case "$lower" in
    *confidential*|*-private|*-private/*) return 0 ;;
  esac
  local g d
  for g in ${MARK_PATH[@]+"${MARK_PATH[@]}"}; do case "$lower" in $g) return 0 ;; esac; done
  for d in ${MARK_DIR[@]+"${MARK_DIR[@]}"}; do
    case "$real" in "$(realpath_of "$d")"|"$(realpath_of "$d")"/*) return 0 ;; esac
  done
  [ -f "$f" ] || return 1
  any_match_content "$f" ${MARK_CONTENT[@]+"${MARK_CONTENT[@]}"} && return 0
  return 1
}

# source_blocked PATH -> refuse whole sources that are private/confidential locations
source_blocked() {
  local real lower; real="$(realpath_of "$1")"; lower="$(printf '%s' "$real" | tr '[:upper:]' '[:lower:]')"
  case "$lower" in *confidential*|*-private|*-private/*) return 0 ;; esac
  local g d
  for g in ${MARK_PATH[@]+"${MARK_PATH[@]}"}; do case "$lower" in $g) return 0 ;; esac; done
  for d in ${MARK_DIR[@]+"${MARK_DIR[@]}"}; do
    case "$real" in "$(realpath_of "$d")"|"$(realpath_of "$d")"/*) return 0 ;; esac
  done
  return 1
}

# copy_tree SRC DST : regular files only, honoring denylists + confidential guard
copy_tree() {
  local src="$1" dst="$2" f rel
  [ -d "$src" ] || { log "  (missing, skipped) $src"; return 0; }
  if source_blocked "$src"; then log "  BLOCKED confidential source, skipped: $src"; return 0; fi
  while IFS= read -r -d '' f; do
    rel="${f#"$src"/}"
    if [ -L "$f" ]; then log "  skip symlink: $rel"; SKIPPED=$((SKIPPED+1)); continue; fi
    if is_confidential "$f"; then log "  skip confidential: $rel"; SKIPPED=$((SKIPPED+1)); continue; fi
    if [ "$DRY" = 1 ]; then log "  would copy $rel"; else mkdir -p "$dst/$(dirname "$rel")"; cp -p "$f" "$dst/$rel"; fi
    COPIED=$((COPIED+1))
  done < <(find "$src" \( -type d \( "${DENY_DIRS[@]}" \) -prune \) -o \( -type f -o -type l \) ! \( "${DENY_NAMES[@]}" \) -print0)
}

copy_file() {
  local f="$1" dst="$2"
  [ -f "$f" ] && [ ! -L "$f" ] || { log "  (missing, skipped) $f"; return 0; }
  if source_blocked "$f" || is_confidential "$f"; then log "  skip confidential: $f"; SKIPPED=$((SKIPPED+1)); return 0; fi
  if [ "$DRY" = 1 ]; then log "  would copy $(basename "$f")"; else mkdir -p "$dst"; cp -p "$f" "$dst/"; fi
  COPIED=$((COPIED+1))
}

log "==> skills ($SKILLS_DIR)"
copy_tree "$SKILLS_DIR" "$STAGE/skills"

if [ -n "$TOOLS" ]; then
  for t in $TOOLS; do
    log "==> tool $t"
    copy_tree "${t%/}" "$STAGE/tools/$(basename "${t%/}")"
  done
fi

if [ -n "$DOCS_SRC" ]; then
  log "==> docs ($DOCS_SRC)"
  if [ -d "$DOCS_SRC" ]; then
    for f in "$DOCS_SRC"/*.md; do [ -e "$f" ] && copy_file "$f" "$STAGE/docs"; done
  else
    log "  (missing, skipped) $DOCS_SRC"
  fi
fi

log "==> copied $COPIED file(s), skipped $SKIPPED symlink(s)/confidential file(s)"
if [ "$DRY" = 1 ]; then log "==> dry run: nothing written"; exit 0; fi

log "==> confidential guard re-check of staged bundle"
CONF_HITS=0
while IFS= read -r -d '' f; do
  if is_confidential "$f"; then log "  confidential: ${f#"$STAGE"/}" >&2; CONF_HITS=$((CONF_HITS+1)); fi
done < <(find "$STAGE" -type f -print0)
if [ "$CONF_HITS" -gt 0 ]; then
  log "ABORT: $CONF_HITS confidential file(s) in staged bundle. bundle/ was NOT changed." >&2
  exit 1
fi
log "  confidential guard: clean"

log "==> secret scan of staged bundle"
if ! python3 "$ROOT/scripts/secret-scan.py" "$STAGE"; then
  log "ABORT: secret scanner found something in the export. bundle/ was NOT changed." >&2
  exit 1
fi

# Manifest of what is in the bundle (paths + sha256), for diffing exports.
( cd "$STAGE" && find . -type f ! -name MANIFEST.sha256 | LC_ALL=C sort | while read -r f; do
    if command -v sha256sum >/dev/null 2>&1; then sha256sum "$f"; else shasum -a 256 "$f"; fi
  done ) > "$STAGE/MANIFEST.sha256"

# Keep the committed bundle/README.md (explains the layout); otherwise write a short one.
if [ -f "$ROOT/bundle/README.md" ]; then cp -p "$ROOT/bundle/README.md" "$STAGE/README.md"
else
  { echo "# Logic bundle"; echo; echo "Generated by scripts/export-logic.sh. Secret-scanned. See MANIFEST.sha256."; } > "$STAGE/README.md"
fi

rm -rf "$ROOT/bundle"
mv "$STAGE" "$ROOT/bundle"
trap - EXIT
log "==> bundle written to $ROOT/bundle ($(find "$ROOT/bundle" -type f | wc -l | tr -d ' ') files)"

log "==> secret scan of whole repo (git view)"
python3 "$ROOT/scripts/secret-scan.py" --repo

if [ "$ZIP" = 1 ]; then
  log "==> zip snapshot"
  mkdir -p "$(dirname "$ZIP_FILE")"
  if python3 - "$ROOT/bundle" "$ZIP_FILE" <<'PY'
import os, sys, zipfile
src, dst = sys.argv[1], sys.argv[2]
tmp = dst + ".tmp"
with zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED) as z:
    for d, dirs, files in os.walk(src):
        dirs.sort()
        for f in sorted(files):
            full = os.path.join(d, f)
            z.write(full, os.path.join("bundle", os.path.relpath(full, src)))
os.replace(tmp, dst)
PY
  then log "  wrote $ZIP_FILE"; else log "  WARN: zip snapshot not written" >&2; fi
fi
