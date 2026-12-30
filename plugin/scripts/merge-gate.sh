#!/usr/bin/env bash
# Merge gate: in a repo with the kit (.agents/STATE.md and scripts/verify.sh), a PR merges only
# after the repo's verify has passed on the exact commit being merged. A merge lands on the trunk,
# which every machine deploys and the mirror publishes, and there is no CI, so this is the one
# check before a merge.
#
# PreToolUse hook of the `workflow` plugin on the GitHub connector's merge tool and on Bash and
# PowerShell, which ps_words.py reads (`gh pr merge`, and `gh api` on a PR's merge endpoint, the
# one route where gh's GraphQL commands are refused, as in cloud sessions). Blocks (exit 2) with
# the reason on stderr; exits 0 on every other path.
#   - The commit: the connector call must name it (expectedHeadSha), and so must a `gh api` merge
#     (its sha field), so what merges is what was verified: GitHub refuses the merge if the head
#     moved. For `gh pr merge` it is read with `gh pr view`.
#   - The repo: the one the merge names (the connector's owner/repo, the gh api path, gh's -R or
#     PR URL, else the folder a `cd` in the command moves to), verified in its clone on this
#     machine: the session's folder, a folder beside it, or one in ~. A merge of another repo's
#     PR is judged by that repo's verify, not the session's.
#   - The check: verify runs in a temporary worktree of that commit, so uncommitted files can't
#     make it pass and new files can't be missed; the commit's .agents/bootstrap.sh, if any, runs
#     there first to install what verify needs. A pass is remembered in the repo's git dir
#     (workflow-verified), so a retry is instant: as the commit, and as `content:<tree>`, the git
#     tree hash of its files without .agents/STATE.md. A commit with exactly those files is not
#     verified again. A repo's verify.sh may note its own full passes there in the same form.
# Fails open where it can't judge: no kit, no parser, a gh merge whose PR it can't read. A run that
# is cut off (hooks.json's timeout) or crashes blocks: Claude Code would otherwise let the merge
# through, so hooks.json sets onFailure (Claude Code 2.1.295 or later; older ones ignore it). Only a
# missing script is let through there, or a broken deploy would block every shell call.

set -u

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$here/msvc-env.sh"   # On Windows a CMake repo's build needs MSVC's environment.

input=$(cat)
case "$input" in *merge_pull_request*|*"pr merge"*|*pulls/*/merge*) ;; *) exit 0 ;; esac   # fast path

base="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"

PY=""
for p in python3 python; do "$p" -c '' >/dev/null 2>&1 && { PY=$p; break; }; done
[ -n "$PY" ] || exit 0

# Prints four lines: the kind ("connector", "api" or "gh"); the sha for connector and api (may be
# empty) or the PR argument for gh (may be empty); the repo the merge names, "owner/name" (empty
# when it names none, so the current one); and the folder a `cd` in the command moves to (empty if
# none). Prints nothing when the call merges nothing.
call=$(printf '%s' "$input" | "$PY" -B -c '
import json, os, re, shlex, sys
MERGE = re.compile(r"(^|/)repos/([^/]+)/([^/]+)/pulls/[0-9]+/merge/?$")
PR_URL = re.compile(r"^https?://[^/]+/([^/]+)/([^/]+)/pull/[0-9]+")
FIELDS = ("-f", "-F", "--field", "--raw-field")
SEPS = (";", "&&", "||", "|")
# gh pr merge flags that take a value, so the value is not taken for the PR.
VALUED = ("-R", "--repo", "-t", "--subject", "-b", "--body", "-F", "--body-file",
          "--match-head-commit", "-A", "--author-email")

def named(owner, name):
    """owner/name, or "" for gh placeholders ({owner}/{repo}: the current repo)."""
    return "" if "{" in owner + name else owner + "/" + name

def api_merge(words):
    """(sha, repo) of a `gh api` merge (either may be ""), or None if these words are no merge."""
    method, sha, fields, repo = None, "", False, None
    for i, w in enumerate(words):
        nxt = words[i + 1] if i + 1 < len(words) else ""
        if w in ("-X", "--method"):
            method = nxt.upper()
        elif w.startswith("--method="):
            method = w.split("=", 1)[1].upper()
        elif w.startswith("-X") and len(w) > 2:
            method = w[2:].upper()
        elif w in FIELDS or w == "--input" or w.startswith(("--field=", "--raw-field=")):
            fields = True
            value = w.split("=", 1)[1] if w.startswith("--") and "=" in w else nxt
            if w != "--input" and value.startswith("sha="):
                sha = value[4:]
        else:
            m = MERGE.search(w.split("?", 1)[0])
            if m:
                repo = named(m.group(2), m.group(3))
    # gh api sends GET unless told otherwise or given fields; a GET only asks if it merged.
    if repo is None or (method or ("POST" if fields else "GET")) == "GET":
        return None
    return sha, repo

def gh_merge(words):
    """(PR argument, repo) of a `gh pr merge`: -R/--repo, else the PR URL, names the repo."""
    pr, repo, i = "", "", 0
    while i < len(words) and words[i] not in SEPS:
        w = words[i]
        if w in VALUED:
            if w in ("-R", "--repo") and i + 1 < len(words):
                repo = words[i + 1]
            i += 2
            continue
        if w.startswith("--repo="):
            repo = w.split("=", 1)[1]
        elif not w.startswith("-") and not pr:
            pr = w
        i += 1
    m = PR_URL.match(pr)
    if not repo and m:
        repo = m.group(1) + "/" + m.group(2)
    repo = re.sub(r"^(https?://)?github\.com/", "", repo)   # -R also takes HOST/OWNER/NAME
    return pr, repo

def out(*lines):
    print("\n".join(lines))
    sys.exit()

try:
    data = json.load(sys.stdin)
except ValueError:
    sys.exit()
tool, args = data.get("tool_name", ""), data.get("tool_input") or {}
if tool.endswith("merge_pull_request"):
    owner, name = str(args.get("owner") or ""), str(args.get("repo") or "")
    out("connector", str(args.get("expectedHeadSha") or ""), named(owner, name) if owner and name else "", "")
elif tool in ("Bash", "PowerShell"):
    command = args.get("command", "")
    try:
        if tool == "Bash":
            words = shlex.split(command)
        else:
            sys.path.insert(0, sys.argv[1])
            import ps_words
            words = ps_words.flat(command)
    except ValueError:
        sys.exit()
    cd = ""   # the last `cd DIR` before the merge: where gh runs, so which repo it means
    for i in range(len(words)):
        if words[i] == "cd" and i + 1 < len(words) and words[i + 1] not in SEPS:
            cd = os.path.expanduser(words[i + 1])
        if words[i:i + 3] == ["gh", "pr", "merge"]:
            pr, repo = gh_merge(words[i + 3:])
            out("gh", pr, repo, cd)
        if words[i:i + 2] == ["gh", "api"]:
            end = next((j for j in range(i + 2, len(words)) if words[j] in SEPS), len(words))
            found = api_merge(words[i + 2:end])
            if found is not None:
                out("api", found[0], found[1], cd)
' "$here")
# Windows Python ends lines with CRLF. A CR left on the kind or the repo matches nothing, and
# the gate lets the merge through.
call=${call//$'\r'/}
[ -n "$call" ] || exit 0
{ read -r kind; read -r arg; read -r repo; read -r cddir; } <<< "$call"

# The clone to verify in: the repo the merge names, wherever its clone is. A session can merge
# another repo's PR (from Synombie, the dotfiles one), so the session's own folder is only the
# first place looked.
lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
# The first remote of clone $1 that is GitHub repo $2 (owner/name), or fails.
remote_for() {
    local name url o r
    while read -r name url _; do
        url=${url%/}; url=${url%.git}
        r=${url##*[/:]}; o=${url%[/:]*}; o=${o##*[/:]}
        [ "$(lower "$o/$r")" = "$(lower "$2")" ] && { echo "$name"; return 0; }
    done < <(git -C "$1" remote -v 2>/dev/null)
    return 1
}
# A `cd` in the command moves where gh runs, relative to the Bash tool's folder.
if [ -n "$cddir" ]; then
    start=$(printf '%s' "$input" | "$PY" -c 'import json,sys; print(json.load(sys.stdin).get("cwd") or "")' 2>/dev/null)
    moved=$(cd "${start:-$base}" 2>/dev/null && cd "$cddir" 2>/dev/null && git rev-parse --show-toplevel 2>/dev/null)
    [ -n "$moved" ] && base=$moved
fi
root=$base remote=origin
if [ -n "$repo" ]; then
    found=""
    for dir in "$base" "$(dirname "$base")/${repo##*/}" "$HOME/${repo##*/}" "$(dirname "$base")"/* "$HOME"/*; do
        [ -e "$dir/.git" ] || [ "$dir" = "$base" ] || continue   # -e: a worktree's .git is a file
        if r=$(remote_for "$dir" "$repo"); then found=$dir remote=$r; break; fi
    done
    if [ -n "$found" ]; then
        root=$(git -C "$found" rev-parse --show-toplevel 2>/dev/null || echo "$found")
    elif [ -n "$(git -C "$base" remote 2>/dev/null)" ]; then
        # No clone here. Block only a repo GitHub shows has the kit; can't tell: fail open.
        command -v gh >/dev/null 2>&1 || exit 0
        gh api "repos/$repo/contents/.agents/STATE.md" --silent >/dev/null 2>&1 || exit 0
        echo "Blocked by the merge gate: no clone of $repo on this machine (looked in $base, beside it and in ~), so verify can't run. Clone it, or merge from a session in its clone." >&2
        exit 2
    fi
    # else: the session's repo has no remotes (a local repo), so it is the one meant.
fi
cd "$root" 2>/dev/null || exit 0
[ -f .agents/STATE.md ] && [ -f scripts/verify.sh ] || exit 0

if [ "$kind" = connector ] || [ "$kind" = api ]; then
    sha=$arg
    if [ -z "$sha" ]; then
        if [ "$kind" = api ]; then
            echo "Blocked by the merge gate: add -f sha=<the PR head commit>, so the merge is the commit verify passed on." >&2
        else
            echo "Blocked by the merge gate: pass expectedHeadSha, the PR head commit, so the merge is the commit verify passed on." >&2
        fi
        exit 2
    fi
else
    command -v gh >/dev/null 2>&1 || exit 0
    sha=$(gh pr view ${arg:+"$arg"} ${repo:+-R "$repo"} --json headRefOid --jq .headRefOid 2>/dev/null) || exit 0
    [ -n "$sha" ] || exit 0
fi

gitdir=$(git rev-parse --git-common-dir 2>/dev/null) || exit 0
stamp="$gitdir/workflow-verified"
grep -qx "$sha" "$stamp" 2>/dev/null && exit 0

if ! git cat-file -e "$sha^{commit}" 2>/dev/null; then
    git fetch -q "$remote" "$sha" 2>/dev/null
    if ! git cat-file -e "$sha^{commit}" 2>/dev/null; then
        echo "Blocked by the merge gate: commit ${sha:0:12} isn't in this clone. git fetch origin, then try again." >&2
        exit 2
    fi
fi

# The commit's files as one tree hash, without the state note, in an index of its own. Any failure
# leaves it empty, and verify runs.
index=$(mktemp 2>/dev/null) || exit 0
content=$(export GIT_INDEX_FILE="$index"
    git read-tree "$sha" && git rm -q --cached --ignore-unmatch .agents/STATE.md && git write-tree) 2>/dev/null
rm -f "$index"
[ -n "$content" ] && grep -qx "content:$content" "$stamp" 2>/dev/null && exit 0

tree=$(mktemp -d 2>/dev/null) || exit 0
trap 'git worktree remove --force "$tree" >/dev/null 2>&1; rm -rf "$tree"' EXIT
git worktree add -q --detach "$tree" "$sha" >/dev/null 2>&1 || exit 0
# A fresh worktree has none of what a clone installs (node_modules and the like); the commit's
# own .agents/bootstrap.sh installs it, as it does for a cloud session's fresh clone.
if [ -f "$tree/.agents/bootstrap.sh" ] && ! out=$(cd "$tree" && bash .agents/bootstrap.sh 2>&1); then
    {
        echo "Blocked by the merge gate: .agents/bootstrap.sh fails on ${sha:0:12}, so verify can't run:"
        printf '%s\n' "$out" | tail -n 25
        echo "Fix the bootstrap (or what it installs from), push, and merge the new head."
    } >&2
    exit 2
fi
if out=$(cd "$tree" && msvc_env && bash scripts/verify.sh 2>&1); then
    printf '%s\n' "$sha" ${content:+"content:$content"} >> "$stamp"
    exit 0
fi
{
    echo "Blocked by the merge gate: verify fails on ${sha:0:12}, the commit this would merge:"
    printf '%s\n' "$out" | grep -v '^ok ' | tail -n 25
    echo "Fix it on the branch, push, and merge the new head."
} >&2
exit 2
