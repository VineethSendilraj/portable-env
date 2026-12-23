# portable-env

A generic, cross-OS bootstrap kit for an AI coding-agent and developer environment.
One command sets up **macOS** or **Debian/Ubuntu Linux** with the common AI coding
CLIs and dev tools, generates MCP client configs from one manifest, and hydrates
static API keys from Bitwarden, 1Password or `age` — without ever putting a credential in git.

- **1-command bootstrap** for `claude`, `codex`, `agy` (Google Antigravity), `gemini`, `gh`, `uv`, `tmux`, node, python3, jq and ripgrep.
- **MCP config generator**: one `mcp/manifest.json` produces Claude Code, Cursor, Codex and generic configs with `${ENV_VAR}` placeholders only.
- **Secret hydration**: `scripts/hydrate-secrets.sh` fills `~/.config/portable-env/.env` (mode 600, outside the repo) from Bitwarden (free, `bw` CLI), 1Password (`op inject`) or an `age`-encrypted bundle.
- **OAuth re-login flow**: CLI and MCP sign-ins are never copied between machines; `--check` lists exactly which one-time logins are left.
- **Zero secrets in git**: the repo holds names and references only, and a built-in secret scanner checks every export.

> Honesty first: files, tools, logic and API keys move automatically. Browser
> cookies and CLI/platform OAuth sessions do **not** move safely; those are a
> one-time sign-in per OS/platform. See [MIGRATION.md](MIGRATION.md).

## Layout

| Path | What it is |
| --- | --- |
| `bootstrap.sh` | Idempotent installer for macOS (Homebrew) and Debian/Ubuntu (apt). `--dry-run`, `--profile core\|media\|all`. |
| `mcp/manifest.json` | Single source of truth for the MCP stack: transport, URL/package, env var **names**, auth mode, notes. |
| `scripts/export-mcp.py` | Generates `claude-mcp.json`, `cursor-mcp.json`, `codex-mcp.toml`, `generic-mcp.json` with `${ENV_VAR}` placeholders (stdlib only). |
| `scripts/export-logic.sh` | Snapshots your own skills, optional tool sources and docs into `bundle/`, then secret-scans it and checks for confidential files. |
| `scripts/secret-scan.py` | Regex secret scanner (token/key patterns, private keys, secret files, literal secret assignments). Prints locations only, never values. |
| `scripts/hydrate-secrets.sh` | `--check` login/env status; `--backend bitwarden` (`bw://` references), `--backend 1password` (`op inject`) or `--backend age` (decrypt), plus `--backend age --encrypt`. |
| `secrets/.env.template` | Every env var name the setup uses, with comments on where each is used. No values. |
| `secrets/op-template.env` | 1Password `op://` references so one unlock hydrates every key. |
| `secrets/bitwarden.env.example` | Bitwarden `bw://<item>[/<field>]` references so one unlock hydrates every key. |
| `secrets/age-recipients.example` | How to list age/SSH public keys that may decrypt the age bundle. |
| `bundle/` | Where `export-logic.sh` writes your local snapshot. Only `bundle/README.md` is committed; exported content is git-ignored by default. |
| `routines/manifest.example.json` | Example scheduled routines (a morning brief and a PR digest) to adapt to your own scheduler. |
| `MIGRATION.md` | Portability matrix and the new-machine checklist. |
| `docs/content-tools.md` | Optional media, publishing and dashboard tools: install notes, env var names, and the `--zip` snapshot. |

## Quick start on a new machine

```bash
git clone https://github.com/<owner>/portable-env && cd portable-env
bash bootstrap.sh --dry-run --profile all     # preview
bash bootstrap.sh --profile all               # install
bash scripts/hydrate-secrets.sh --backend bitwarden   # or: --backend 1password / --backend age
bash scripts/hydrate-secrets.sh --check       # what's signed in / missing
```

Then finish the one-time logins listed by `--check` (see MIGRATION.md).

Profiles: `core` (default) installs the base tools and agent CLIs; `media` adds
`ffmpeg` and `sox`; `all` adds `media` plus optional secret tooling (`age`, Bitwarden CLI, 1Password CLI).

Optional: `KB_REPO=<git url>` clones your knowledge-base repo into `$WORKSPACE_ROOT/kb`;
`CODE_FACTORY_REPO=<git url>` clones a local orchestrator repo; `SKILLS_DIR=<dir>` links bundled skills into an extra directory.

## Bundling your own logic (on the source machine)

```bash
bash scripts/export-logic.sh --dry-run   # preview
bash scripts/export-logic.sh             # snapshot $SKILLS_DIR (and TOOLS / DOCS_SRC if set) into bundle/
TOOLS="$PWD/../my-tool" DOCS_SRC="$PWD/../my-kb" bash scripts/export-logic.sh
python3 scripts/secret-scan.py --repo    # scan everything git would commit
```

Exported bundle content is git-ignored by default because skills and docs are
personal. Commit it only after reviewing it, and only to a private remote.

## MCP configs

```bash
python3 scripts/export-mcp.py --target all --out ./out/mcp
# Claude Code: merge out/mcp/claude-mcp.json into ~/.claude.json (or: claude mcp add-json ...)
# Cursor:      merge out/mcp/cursor-mcp.json into ~/.cursor/mcp.json
# Codex:       append out/mcp/codex-mcp.toml tables to ~/.codex/config.toml
# Other clients / hosted platforms: use out/mcp/generic-mcp.json as the checklist
#              of servers, URLs and auth modes, translating field names as needed.
```

Load hydrated keys into a shell before starting a client that uses `${ENV_VAR}`:
```bash
set -a; . ~/.config/portable-env/.env; set +a
```

## Bitwarden (free option)

Bitwarden Free is an open-source, end-to-end encrypted password manager that works well
for both logins and API keys. Store each API key as a login password, a secure note, or a
custom field, then map env var names to items in `secrets/bitwarden.env.example`:

```bash
bw login                                   # once per machine
export BW_SESSION="$(bw unlock --raw)"     # once per shell session
bash scripts/hydrate-secrets.sh --backend bitwarden
# custom mapping kept outside the repo:
#   bash scripts/hydrate-secrets.sh --backend bitwarden --template ~/.config/portable-env/bitwarden.env
bw lock                                    # when done
```

References: `bw://<item>` (password, or notes for secure notes), `bw://<item>/password`,
`bw://<item>/notes`, `bw://<item>/username`, `bw://<item>/<custom-field>`. If any item
cannot be resolved, nothing is written. `BW_SESSION` is a vault key for the current shell;
never commit it or write it to a file in the repo.

## Security rules

- The repo holds **names and references only**. `.gitignore` excludes `.env*`, `*.age`,
  key files, `auth.json`, credentials JSON, cookie stores and CLI config dirs.
- OAuth CLI logins (`claude`, `codex`, `agy`, `grok`, `gh`) are never exported or copied;
  on a new machine you re-login once (see MIGRATION.md). Static API keys are hydrated from
  Bitwarden, 1Password or an `age`-encrypted bundle with `scripts/hydrate-secrets.sh`.
- Extra confidential path/content markers for `export-logic.sh` live outside the repo in
  `~/.config/portable-env/confidential-markers.txt`.
- `hydrate-secrets.sh` refuses to write hydrated secrets inside the repo and writes them
  with mode 600 under `~/.config/portable-env/`.
- Never copy browser cookie databases or CLI credential files between machines.

## License

[MIT](LICENSE)
