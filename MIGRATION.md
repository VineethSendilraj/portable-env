# Migration guide

How to move an AI agent and developer setup between machines: macOS, Debian/Ubuntu Linux, and hosted agent platforms.

## Portability matrix

### 100% automatic (one command: `bash bootstrap.sh --profile all`)
| Item | How |
| --- | --- |
| OS packages (git, gh, tmux, jq, ripgrep, node, python3, uv) | Homebrew on macOS, apt on Debian/Ubuntu |
| Agent CLIs: claude, codex, gemini, **agy** | `npm install -g` if missing. **agy** (Google Antigravity CLI) is installed with `curl -fsSL https://antigravity.google/cli/install.sh \| bash` into `~/.local/bin/agy`; it replaces `gemini-cli` for personal / Google AI Pro accounts. grok: noted if missing; install it with its official installer |
| Skills | `bundle/skills` (created by `scripts/export-logic.sh`) symlinked into `~/.claude/skills`, `~/.cursor/skills`, `~/.codex/skills`, `~/.grok/skills`, and `SKILLS_DIR` if set |
| Local tool repos | `CODE_FACTORY_REPO=<git url>` clones into `$WORKSPACE_ROOT/code-factory`; otherwise restored from `bundle/tools/code-factory` if you exported it |
| Knowledge base | `git clone` if `KB_REPO=<git url>` is set (uses the gh CLI login once gh is signed in); skipped otherwise |
| MCP manifests | `scripts/export-mcp.py` writes client configs for Claude, Cursor, Codex, and a generic checklist |
| Media tools: ffmpeg, sox | `--profile media` or `all` |
| Secret tooling: age, Bitwarden CLI (`bw`), 1Password CLI where installable | `--profile all` or `--with-secrets-tools` (`bw`: `brew install bitwarden-cli` on macOS; official Linux binary into `~/.local/bin/bw`, npm `@bitwarden/cli` fallback) |
| Routines | `routines/manifest.example.json` (adapt to your own scheduler) |

Not exported: secret/auth/cookie files, symlinks, private directories (any `*-private` dir), anything named "confidential", and any paths or markers listed in your local `~/.config/portable-env/confidential-markers.txt`.

### 1-unlock automatic (API keys and service tokens)
| Item | How |
| --- | --- |
| GEMINI_API_KEY, XAI_API_KEY, ELEVENLABS_API_KEY, OPENAI_API_KEY, ANTHROPIC_API_KEY, GITHUB_TOKEN, optional SUPABASE_ACCESS_TOKEN / GOOGLE_OAUTH_ACCESS_TOKEN | **Bitwarden CLI (free):** `bw login`, `export BW_SESSION="$(bw unlock --raw)"`, then `bash scripts/hydrate-secrets.sh --backend bitwarden` reads the `bw://` references in `secrets/bitwarden.env.example`. **1Password CLI:** `bash scripts/hydrate-secrets.sh --backend 1password` runs `op inject` on `secrets/op-template.env`; one Touch ID / passkey / master-password unlock fills every key. **age:** `bash scripts/hydrate-secrets.sh --backend age` decrypts `~/.config/portable-env/env.age` with your age identity, SSH key, or passphrase. |
| Output | `~/.config/portable-env/.env` (mode 600, outside any repo). Load with `set -a; . ~/.config/portable-env/.env; set +a`. |

Note: CLI sign-ins (Claude, ChatGPT) are subscriptions tied to an account login, not API keys.
Putting ANTHROPIC_API_KEY / OPENAI_API_KEY in the env switches those CLIs to pay-per-token API billing instead.

### One-time OAuth / passkey per OS or platform (cannot be exported safely)
| Item | Why it doesn't port |
| --- | --- |
| Browser (Chrome) sessions and cookies | Cookie databases are encrypted with an OS-bound key (macOS Keychain vs Linux Secret Service / gnome-keyring), so a copied DB usually can't be decrypted on another OS. Google also flags copied session cookies used from a new device/OS and may sign them out or lock the account. Sign in again instead. |
| Claude Code | OAuth tokens live in the OS credential store / local credential file and are bound to the install; re-login is quick and avoids copying tokens. |
| Codex (ChatGPT) | Same: cached ChatGPT OAuth in `~/.codex/auth.json`, per machine. |
| Grok CLI | Cached login per machine. |
| gh CLI | Token stored in the OS keyring or gh config per machine. |
| MCP servers with OAuth (Gmail, Drive, Calendar, Notion, Vercel, Supabase, Slack, X) | Each client (Claude Code, Cursor, Codex) does its own OAuth grant per machine. |
| Hosted agent platform connectors | Platform-managed OAuth; reconnect in that platform's connector settings. Not exportable by design. |

## New machine checklist (under ~2 minutes of clicking once tools are installed)

1. `git clone <portable-env> && cd portable-env && bash bootstrap.sh --profile all`
2. Unlock your secret store, then hydrate:
   - Bitwarden (free): `bw login`, `export BW_SESSION="$(bw unlock --raw)"`, `bash scripts/hydrate-secrets.sh --backend bitwarden`
   - 1Password: sign in, `bash scripts/hydrate-secrets.sh --backend 1password`
   - age: place your age identity / encrypted bundle, `bash scripts/hydrate-secrets.sh --backend age`
3. `gh auth login` (choose GitHub.com, HTTPS, login with browser or passkey). To clone your
   knowledge base, set `KB_REPO=<git url>`; if it didn't clone because gh wasn't signed
   in yet, re-run `KB_REPO=<git url> bash bootstrap.sh --profile core`.
4. `claude` then `/login`.
5. `codex login` (or `codex login --device-auth` on a headless machine).
6. `grok login` (or `grok login --device-auth`), if you use the Grok CLI.
7. `agy login` (Google Antigravity CLI, Google AI Pro account). `agy` replaces `gemini-cli` for personal/Pro accounts; keep `GEMINI_API_KEY` only for API-key use.
8. MCP: `python3 scripts/export-mcp.py --target all --out ./out/mcp`, merge into each client,
   then approve the OAuth prompt once per remote server (`/mcp` in Claude Code, `codex mcp login <name>`).
9. `bash scripts/hydrate-secrets.sh --check` to confirm everything is green.
10. Browser: sign in to Google once in the new browser profile if you use web apps.

Using a password manager's passkeys makes steps 3-6 mostly one click each.

## Per target

### New Mac
```bash
xcode-select --install          # if git is missing
git clone <portable-env> ~/portable-env && cd ~/portable-env
bash bootstrap.sh --profile all # installs Homebrew if needed
```
Then the checklist above. Workspace defaults to `~/workspace` on a Mac.

### New Debian/Ubuntu box
```bash
git clone <portable-env> && cd portable-env && bash bootstrap.sh --profile all
```
If the machine keeps `/workspace` files across an OS refresh but loses apt packages,
`--profile all` restores apt packages, and `--check` shows whether logins survived.

### Hosted agent platforms
- Logic: give the platform your exported `bundle/skills`, `bundle/tools`, `bundle/docs` and your routines manifest.
- MCP: use `out/mcp/generic-mcp.json` as the checklist of servers, URLs and auth modes; reconnect native connectors in the platform UI.
- Secrets: enter API keys in the platform's own secret storage; do not paste them into files that sync to git.

## Personal data
`*-private` directories and anything matching your local confidential markers are
never exported. `bundle/` content is git-ignored by default because exported skills
and docs are personal; review it before committing, and keep any remote that holds
your bundle **private**.

## Configuration
| Variable | Default | Purpose |
| --- | --- | --- |
| `WORKSPACE_ROOT` | `/workspace` on Linux, `~/workspace` on macOS | Base folder for cloned repos. Override with `--workspace DIR` too. |
| `SKILLS_DIR` | export: first existing of `~/.claude/skills`, `~/.cursor/skills`, `$WORKSPACE_ROOT/skills` | Where `export-logic.sh` reads skills; `bootstrap.sh` also links bundled skills there if set. |
| `TOOLS` | empty | Space-separated tool directories for `export-logic.sh` to snapshot into `bundle/tools/`. |
| `DOCS_SRC` | empty | Directory whose top-level `*.md` files `export-logic.sh` copies into `bundle/docs/`. |
| `KB_REPO` | empty | Knowledge-base repo cloned into `$WORKSPACE_ROOT/kb`. |
| `CODE_FACTORY_REPO` | empty | Orchestrator repo cloned into `$WORKSPACE_ROOT/code-factory`. |
| `PORTABLE_ENV_HOME` | `~/.config/portable-env` | Where hydrated secrets and age files live. |
