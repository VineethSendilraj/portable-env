#!/usr/bin/env python3
"""Secret scanner for portable-env. Standard library only.

  python3 scripts/secret-scan.py PATH [PATH...]   scan files/directories
  python3 scripts/secret-scan.py --repo          scan everything git would commit here
  python3 scripts/secret-scan.py --stdin         scan stdin (e.g. a git diff)

Exit 0 = clean, 1 = findings, 2 = usage error.
Findings print file:line and the rule name only, never the matched text.
A line ending in "scan:allow" is skipped. This file builds its patterns from
fragments so it never matches itself.
"""
import os
import re
import subprocess
import sys

SK = "s" + "k-"
XAI = "xa" + "i-"
AIZA = "AI" + "za"

RULES = [
    ("private key block", r"-----BEGIN [A-Z ]*PRIVATE KEY-----"),
    ("openssh private key", r"-----BEGIN OPEN" + r"SSH"),
    ("age secret key", r"AGE-SECRET-KEY-1[0-9A-Z]{10,}"),
    ("anthropic/openai style key", r"\b" + SK + r"(?:ant-|proj-|svcacct-)?[A-Za-z0-9_-]{20,}"),
    ("github token", r"\b(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})"),
    ("xai api key", r"\b" + XAI + r"[A-Za-z0-9_-]{16,}"),
    ("google api key", r"\b" + AIZA + r"[0-9A-Za-z_-]{30,}"),
    ("google oauth token", r"\bya29\.[0-9A-Za-z_-]{20,}"),
    ("google oauth refresh token", r"\b1//0[0-9A-Za-z_-]{20,}"),
    ("slack token", r"\bxox[abprs]-[A-Za-z0-9-]{10,}"),
    ("aws access key", r"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b"),
    ("stripe key", r"\b(?:sk|rk)_(?:live|test)_[A-Za-z0-9]{16,}"),
    ("elevenlabs style key", r"\b" + SK + r"_[0-9a-f]{40,}"),
    ("jwt", r"\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\."),
    ("bearer token", r"(?i)\bbearer\s+(?!\$\{)[A-Za-z0-9._~+/=-]{24,}"),
    ("1password service account token", r"\bops_[A-Za-z0-9_-]{20,}"),
]
COMPILED = [(n, re.compile(p)) for n, p in RULES]

# secret-ish assignment with a literal value (placeholders, op:// refs, and empty values are fine)
ASSIGN = re.compile(
    r"(?i)\b(?:password|passwd|api[_-]?key|secret|access[_-]?token|refresh[_-]?token|client[_-]?secret)\b"
    r"\s*[:=]\s*['\"]?([^\s'\"<>,]{8,})")
PLACEHOLDER = re.compile(r"^(\$\{?[A-Z_]+\}?|op://.*|<[^>]*>|your[-_].*|xxx+|\.\.\.|changeme|replace[-_]?me|example.*)$", re.I)

BAD_NAMES = re.compile(
    r"(^|/)(\.env(\..*)?|auth\.json|.*credentials.*\.json|oauth_creds\.json|hosts\.yml|\.netrc|"
    r".*\.(pem|key|p12|pfx|age)|id_(rsa|ed25519|ecdsa).*|[Cc]ookies.*|.*cookie.*\.json)$")
TEMPLATE_OK = re.compile(r"(\.env\.template|\.env\.example|op-template\.env)$")
SKIP_DIRS = {".git", "node_modules", "__pycache__", "venv", ".venv"}


def scan_text(label, text, hits):
    for n, line in enumerate(text.splitlines(), 1):
        if line.rstrip().endswith("scan:allow"):
            continue
        for name, rx in COMPILED:
            if rx.search(line):
                hits.append("%s:%d: %s" % (label, n, name))
        m = ASSIGN.search(line)
        if m and not PLACEHOLDER.match(m.group(1)):
            hits.append("%s:%d: literal secret assignment" % (label, n))


def scan_file(path, label, hits):
    base = os.path.basename(path)
    if BAD_NAMES.search(path.replace(os.sep, "/")) and not TEMPLATE_OK.search(base):
        hits.append("%s: forbidden secret/auth file type" % label)
        return
    try:
        if os.path.getsize(path) > 5_000_000:
            hits.append("%s: file larger than 5 MB" % label)
            return
        with open(path, "rb") as f:
            raw = f.read()
    except OSError as e:
        hits.append("%s: unreadable (%s)" % (label, e.__class__.__name__))
        return
    if b"\0" in raw[:8192]:
        return
    scan_text(label, raw.decode("utf-8", "replace"), hits)


def walk(paths, hits):
    count = 0
    for p in paths:
        if os.path.isdir(p):
            for d, dirs, files in os.walk(p):
                dirs[:] = [x for x in dirs if x not in SKIP_DIRS]
                for fn in files:
                    fp = os.path.join(d, fn)
                    if os.path.islink(fp):
                        continue
                    scan_file(fp, os.path.relpath(fp, p) if os.path.abspath(p) != os.path.abspath(fp) else fn, hits)
                    count += 1
        elif os.path.isfile(p):
            scan_file(p, p, hits)
            count += 1
        else:
            print("secret-scan: no such path: %s" % p, file=sys.stderr)
            return -1
    return count


def repo_files():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    out = subprocess.run(["git", "ls-files", "-co", "--exclude-standard"], cwd=root,
                         capture_output=True, text=True, check=True).stdout.split()
    return root, out


def main(argv):
    hits = []
    if not argv:
        print(__doc__)
        return 2
    if argv[0] == "--stdin":
        scan_text("<stdin>", sys.stdin.read(), hits)
        count = 1
    elif argv[0] == "--repo":
        root, files = repo_files()
        count = 0
        for f in files:
            fp = os.path.join(root, f)
            if os.path.isfile(fp):
                scan_file(fp, f, hits)
                count += 1
        # Also flag ignored-but-present secret files? No: ignored files are never committed.
    else:
        count = walk(argv, hits)
        if count < 0:
            return 2
    if hits:
        print("SECRET SCAN FAILED (%d finding(s)):" % len(hits))
        for h in hits:
            print("  " + h)
        return 1
    print("secret scan: clean (%d file(s) checked)" % count)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
