"""The kit's document checks: install-repo-kit.sh --check runs them, so session start does too.

    check-docs.py REPO

Prints one problem per line, "KEY message"; a line starting with a space continues the one
before it. Nothing when clean. Always exits 0: the installer counts the lines. Python 3.9+,
standard library only, because session start runs it on every machine (a Mac has only Apple's
python3).

  IMPORT   an @import in what Claude loads (CLAUDE.md, else AGENTS.md, and what they import)
           names a missing file, a machine-specific path, or one outside the repo.
  CONTEXT  those files plus the always-loaded .claude/rules/ are over the context budget, which
           every session in the repo pays for. A repo raises its budget once, on purpose, with a
           line `<!-- context budget: N bytes -->` in AGENTS.md or CLAUDE.md.
  DEADREF  a tracked doc points to a file other clones don't have: a link to an untracked path,
           or a document named in backticks that the repo git-ignores. It exists on the owner's
           disk, which is why it works there and nowhere else, cloud sessions included.
"""
import os
import re
import subprocess
import sys
from pathlib import Path
from urllib.parse import unquote

BUDGET = 9000        # bytes; the one default (a repo raises its own with the comment above)
DOC_EXT = (".md", ".txt", ".csv", ".tsv", ".pdf", ".xlsx", ".docx")
MAX_LISTED = 10      # dead references printed; the rest are counted

COMMENT = re.compile(r"<!--.*?-->", re.S)
FENCE = re.compile(r"^ *```.*?^ *```", re.S | re.M)
CODE = re.compile(r"```.*?```|`[^`\n]*`", re.S)
IMPORT = re.compile(r"(?<!\S)@([^\s`]+)")
LINK = re.compile(r"\[[^\]\n]*\]\(([^)\s]+)(?:\s+\"[^\"]*\")?\)")
TICK = re.compile(r"`([^`\s]+)`")
BUDGET_LINE = re.compile(r"<!--\s*context budget:\s*(\d+)\s*bytes?\s*-->", re.I)
FRONT = re.compile(r"\A---\r?\n(.*?)\r?\n---", re.S)


def git(repo, *args, stdin=None):
    r = subprocess.run(["git", "-C", str(repo), *args], input=stdin, capture_output=True)
    return r.stdout.decode("utf-8", "replace") if r.returncode in (0, 1) else None


def read(path):
    try:
        return path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return ""


def context(repo, files, out):
    """IMPORT and CONTEXT: what every session loads before its first message."""
    entry = "CLAUDE.md" if "CLAUDE.md" in files else "AGENTS.md" if "AGENTS.md" in files else None
    if not entry:
        return
    sizes, seen = {}, set()

    def load(rel, depth):
        if rel in seen:
            return
        seen.add(rel)
        text = COMMENT.sub("", read(repo / rel))
        sizes[rel] = len(text.encode("utf-8"))
        if depth == 4:                   # Claude Code follows at most four hops
            return
        for ref in IMPORT.findall(CODE.sub("", text)):
            if ref.startswith(("~", "/")) or re.match(r"[A-Za-z]:", ref):
                out.append(f"IMPORT {rel} imports @{ref}, a machine-specific path other machines "
                           "and cloud sessions don't have")
                continue
            target = os.path.normpath(os.path.join(os.path.dirname(rel), ref)).replace(os.sep, "/")
            if target.startswith("../"):
                out.append(f"IMPORT {rel} imports @{ref}, outside the repo: a clone doesn't have it")
            elif target in files:
                load(target, depth + 1)
            elif (repo / target).is_file():
                out.append(f"IMPORT {rel} imports @{ref}, which git doesn't track: other clones "
                           "don't have it")
            else:
                out.append(f"IMPORT {rel} imports @{ref}, which does not exist")

    load(entry, 0)
    for rel in sorted(f for f in files if f.startswith(".claude/rules/") and f.endswith(".md")):
        front = FRONT.match(read(repo / rel))
        if not (front and re.search(r"^paths:", front.group(1), re.M)):
            load(rel, 4)                 # no `paths:`: loaded in every session, imports not followed
    budget = BUDGET
    for rel in ("AGENTS.md", "CLAUDE.md"):
        m = BUDGET_LINE.search(read(repo / rel)) if rel in files else None
        if m:
            budget = int(m.group(1))
    budget = int(os.environ.get("CONTEXT_BUDGET_BYTES", budget))
    total = sum(sizes.values())
    if total > budget:
        listed = ", ".join(f"{p} {s}" for p, s in sorted(sizes.items(), key=lambda kv: -kv[1]))
        out.append(f"CONTEXT sessions load {total} B, over the {budget} B budget ({listed}). Keep "
                   "AGENTS.md to what every session needs: move history to the CHANGELOG and "
                   "feature detail to the user docs; a fact leaves only once `git grep` finds it "
                   "in its new home (/workflow:kit, *Over budget*)")


def machine_local(path):
    """Named as machine-local by the tools' own convention: CLAUDE.local.md, AGENTS.override.md."""
    name = path.rsplit("/", 1)[-1].lower()
    return ".local." in name or ".override." in name


def dead_references(repo, files, out):
    """DEADREF: links and backticked documents that only exist on this machine."""
    links, ticks = [], []                # (doc, line, written, repo path)
    for doc in sorted(f for f in files if f.lower().endswith(".md")):
        text = FENCE.sub(lambda m: "\n" * m.group(0).count("\n"), COMMENT.sub(
            lambda m: "\n" * m.group(0).count("\n"), read(repo / doc)))
        base = os.path.dirname(doc)
        for n, line in enumerate(text.splitlines(), 1):
            for ref in LINK.findall(line):
                target = unquote(ref.split("#", 1)[0].split("?", 1)[0])
                if not target or re.match(r"[A-Za-z][\w+.-]*:|[/~$%<]", target):
                    continue
                path = os.path.normpath(os.path.join(base, target)).replace(os.sep, "/")
                if not path.startswith("../"):
                    links.append((doc, n, ref, path))
            for ref in TICK.findall(line):
                if (not ref.lower().endswith(DOC_EXT) or re.search(r"[<>*{}$|\\]|://", ref)
                        or re.match(r"[~/$%-]|[A-Za-z]:", ref) or machine_local(ref)):
                    continue
                path = os.path.normpath(ref).replace(os.sep, "/")
                if not path.startswith("../"):
                    ticks.append((doc, n, ref, path))
    present = lambda p: p in files or any(f.startswith(p.rstrip("/") + "/") for f in files)
    links = [r for r in links if not present(r[3])]
    ticks = [r for r in ticks if not present(r[3])]
    if not (links or ticks):
        return
    ignored = repo_ignored(repo, {r[3] for r in links + ticks})
    dead = []
    for doc, n, ref, path in links:
        why = ("git ignores it" if path in ignored else
               "git doesn't track it" if (repo / path).exists() else "it does not exist")
        dead.append(f"{doc}:{n} -> {ref} ({why})")
    for doc, n, ref, path in ticks:
        if path in ignored:              # only what the repo itself ignores: a named file that
            dead.append(f"{doc}:{n} -> {ref} (git ignores it)")   # merely isn't here is no ref
    if not dead:
        return
    out.extend(f"DEADREF {d}" for d in sorted(set(dead))[:MAX_LISTED])
    more = len(set(dead)) - MAX_LISTED
    out.append(" " * 11 + (f"and {more} more. " if more > 0 else "") +
               "Other clones and cloud sessions can't open these: commit each (without anything "
               "private), or name it without its path")


def repo_ignored(repo, paths):
    """The paths this repo's own ignore rules exclude: its .gitignore files or .git/info/exclude.
    A file only the user's global excludes cover is machine clutter, not a document."""
    out = git(repo, "check-ignore", "-v", "-z", "--stdin", stdin="\0".join(sorted(paths)).encode())
    fields = (out or "").split("\0")
    found = set()
    for i in range(0, len(fields) - 3, 4):
        source, pattern, path = fields[i], fields[i + 2], fields[i + 3]
        own = not (source.startswith(("/", "~")) or re.match(r"[A-Za-z]:", source))
        if own and not pattern.startswith("!"):
            found.add(path)
    return found


def main():
    repo = Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()
    listing = git(repo, "ls-files", "-z", "--cached", "--others", "--exclude-standard")
    if listing is None:
        return                           # not a git checkout: nothing to compare against
    files = {f for f in listing.split("\0") if f}
    out = []
    context(repo, files, out)
    dead_references(repo, files, out)
    if out:
        print("\n".join(out))


if __name__ == "__main__":
    main()
