# Logic bundle (generated locally)

This folder is intentionally empty in the public kit. It is where
`scripts/export-logic.sh` writes **your own** agent "logic" so you can carry it
to another machine:

```bash
# On your source machine (paths are configurable, see below):
bash scripts/export-logic.sh --dry-run     # preview what would be copied
bash scripts/export-logic.sh               # write bundle/
python3 scripts/secret-scan.py --repo      # scan everything git would commit
bash scripts/export-logic.sh --zip         # also write out/os-snapshot.zip
```

After an export, `bundle/` can contain:

- `skills/`     your user skills (one `SKILL.md` per folder), linked by `bootstrap.sh`
                 into `~/.claude/skills`, `~/.cursor/skills`, `~/.codex/skills`, `~/.grok/skills`
                 and `SKILLS_DIR` if set.
- `tools/<name>/` optional local tool source trees listed in `TOOLS` (never node_modules, state or logs).
- `docs/`       optional Markdown docs listed in `DOCS_SRC` (for example knowledge-base docs).
- `MANIFEST.sha256` paths and hashes of everything exported, for diffing exports.

Source locations (all overridable):

| Variable | Default |
| --- | --- |
| `WORKSPACE_ROOT` | `/workspace` on Linux, `~/workspace` on macOS |
| `SKILLS_DIR` | first existing of `~/.claude/skills`, `~/.cursor/skills`, `$WORKSPACE_ROOT/skills` |
| `TOOLS` | empty (space-separated list of directories to snapshot into `tools/`) |
| `DOCS_SRC` | empty (directory whose top-level `*.md` files are copied into `docs/`) |

**Personal data stays out of git by default.** Everything under `bundle/` except
this README is git-ignored. Exported skills and docs are personal; only commit
them if you have reviewed them and your remote is private. The export skips
secret/auth/cookie files, symlinks, `*-private` directories, anything named
"confidential", and any paths or markers listed in your local
`~/.config/portable-env/confidential-markers.txt`. It aborts if the secret
scanner finds anything.
