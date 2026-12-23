# Optional content and publishing tools

Generic notes for tools that a short-form video or content workflow often adds on top of the
core kit. Nothing here is installed by `bootstrap.sh` automatically, and no credential values
belong in this repo: record only names, and hydrate values with `scripts/hydrate-secrets.sh`.

## Media toolchain
- `bash bootstrap.sh --profile media` installs `ffmpeg` (includes `ffprobe`) and `sox`.
- Blender (headless `bpy` rendering) is optional: install it with your package manager or from the
  official tarball, then check with `blender --version`.
- Bundle your own media skills (for example Blender or ffmpeg playbooks) with
  `SKILLS_DIR=<dir> bash scripts/export-logic.sh`.

## Snapshot zip
```bash
bash scripts/export-logic.sh --zip                 # bundle/ plus out/os-snapshot.zip
bash scripts/export-logic.sh --zip ~/my-snapshot.zip
```
The zip holds `bundle/` (skills, tools, docs, `MANIFEST.sha256`). `out/` is git-ignored.
If you keep snapshots in a private knowledge-base repo that ignores `*.zip`, commit the unpacked
folder there instead of the zip. The export never copies `.env` files, cookie stores, `.secrets/`
directories, files named `*secret*`, `*_token*` or `*operator_key*`, and it aborts on any secret-scan hit.

## Terminal client that reuses a browser login (example: muse-bot)
Some CLIs have no sign-in of their own and copy a login from a local browser profile.
`muse-bot` (npm package `muse-bot`, Node.js >= 24) is one example:
```bash
npm install -g muse-bot
muse-bot auth export          # copies the muse.ai login from local Google Chrome or ego lite
muse-bot status
```
The browser profile must be signed in for the export to find the login. The copied session is
stored locally (for muse-bot, `~/.config/muse-bot/cookies.txt`). Treat it like a password:
never commit it, never put it in a bundle, and re-run the export on each new machine.

## Publishing CLI for short videos
A small publisher CLI (YouTube Shorts, Instagram Reels, TikTok) typically keeps its credentials in
a git-ignored `.secrets/` directory or in environment variables. Names commonly used:
`IG_ACCESS_TOKEN`, `IG_USER_ID`, `IG_GRAPH_BASE`, `TIKTOK_CLIENT_KEY`, `TIKTOK_CLIENT_SECRET`,
`TIKTOK_REFRESH_TOKEN`, `TIKTOK_REDIRECT_URI`, and a secrets-directory override such as
`PUBLISH_SECRETS_DIR`. OAuth client files and tokens (`youtube_client_secret.json`,
`youtube_token.json`) stay out of git. Export the CLI source with `TOOLS=<path to the CLI>`;
`.secrets/` is skipped automatically.

## Analytics / publishing dashboard (Next.js on Vercel)
Keep a committed `.env.example` with variable names only, and set real values in the host's
environment settings. Common names: per-brand `<SLUG>_<PLATFORM>_<KEY>` credentials
(`YOUTUBE_CLIENT_ID`, `YOUTUBE_CLIENT_SECRET`, `YOUTUBE_REFRESH_TOKEN`,
`INSTAGRAM_ACCESS_TOKEN`, `INSTAGRAM_USER_ID`, `TIKTOK_CLIENT_KEY`, `TIKTOK_CLIENT_SECRET`,
`TIKTOK_REFRESH_TOKEN`), an operator key for upload endpoints, a private blob-store token,
a cron secret, and an optional scheduling-service API key. Only non-secret display settings
should use a `NEXT_PUBLIC_` prefix.

## Production rules worth bundling as docs
If your workflow has written production rules (script fidelity, safe zones, caption format,
cover images, per-video records), put them in Markdown and export them with `DOCS_SRC=<dir>`.
