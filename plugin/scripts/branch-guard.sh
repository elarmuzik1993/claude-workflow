#!/usr/bin/env bash
# Branch names are always <type>/<work>: a change type, a slash, then short kebab-case
# describing the work (feat/portable-workflow, fix/hook-bom). Never a tool-generated name
# (claude/..., codex/...). This file is the one definition of the convention, and it runs as:
#
#   git pre-push hook    ~/.git_hooks/pre-push (deployed alone by deploy.sh, so self-contained);
#                        in cloud sessions via the plugin's git-hooks/pre-push. Every push, from
#                        any tool, is checked:
#                        - a branch the push creates must conform (existing ones keep their names);
#                        - main/master is never rewritten (a push that isn't a fast-forward);
#                        - in a repo with .agents/STATE.md, a push to main/master may change only
#                          that file (work goes through a PR), and a branch whose only change is
#                          that file is refused (that hand-off goes straight to main).
#   PreToolUse hook      on Bash and PowerShell (read by ps_words.py, beside this file), in every
#                        repo: refuses --no-verify (and `git commit -n`), which would skip the
#                        git hooks above. Exit 2 shows Claude why.
#   --status [branch]    for session-start.sh: one line if the branch (default: the current one)
#                        breaks the convention.
#   --repo-hook          PreToolUse run from a repo's own .claude/settings.json; stands down when
#                        the plugin is installed, so it runs once.
#
# A rule in CLAUDE.md is only advice, and cloud sessions are told by their harness to push the
# branch they were assigned (claude/<slug>-<id>), so the convention is enforced here instead.

set -u

TYPES='feat|fix|refactor|perf|docs|test|build|ci|chore'
PATTERN="^($TYPES)/[a-z0-9]+(-[a-z0-9]+)*\$"
LONG_LIVED='^(main|master|develop)$'     # the trunk branches themselves are not <type>/<work>
TRUNK='^(main|master)$'
STATE=.agents/STATE.md

conforms() { [[ $1 =~ $PATTERN || $1 =~ $LONG_LIVED ]]; }

# $1 why, then lines of detail. Git hooks fail with 1; Claude Code blocks on 2.
refuse() {
    { printf 'Blocked: %s\n' "$1"; shift; printf '%s\n' "$@"
      echo "Don't bypass this check (--no-verify)."; } >&2
    exit "$EXIT"
}

# The STATE.md rule, in a kit repo only. Fails open: a commit this clone lacks, an unfetched
# trunk, or a diff git can't make. $1 trunk|branch, $2 the range, $3 the branch pushed to,
# $4 remote, $5 trunk
state_check() {
    [ -f "$STATE" ] || return 0
    local files others
    files=$(git diff --name-only "$2" 2>/dev/null) || return 0
    others=$(printf '%s\n' "$files" | grep -vxF "$STATE")
    if [ "$1" = trunk ]; then
        [ -z "$others" ] || refuse "a direct push to '$3' may change only $STATE in this repo; this one also changes:" \
            "$(printf '%s\n' "$others" | sed 's/^/  /')" \
            "Put the work on a <type>/<work> branch, with its STATE.md update, and open a PR."
    elif [ -n "$files" ] && [ -z "$others" ]; then
        refuse "branch '$3' changes only $STATE since it left $4/$5 (earlier work on it, if any, has" \
            "merged), so it would need a PR of its own. A hand-off with nothing else in it goes to '$5':" \
            "  git rebase $4/$5 && git push $4 HEAD:$5"
    fi
}

# A branch push: $1 the commit pushed, $2 the branch, $3 remote
branch_check() {
    [[ $2 =~ $LONG_LIVED ]] && return 0
    local t
    for t in main master; do                 # the trunk as this clone last fetched it
        git rev-parse -q --verify "refs/remotes/$3/$t^{commit}" >/dev/null 2>&1 &&
            { state_check branch "$3/$t...$1" "$2" "$3" "$t"; return 0; }
    done
}

# ── git pre-push: stdin has "<local ref> <local sha> <remote ref> <remote sha>" per ref ──
if [ "${WORKFLOW_HOOK:-$(basename "$0")}" = pre-push ]; then
    EXIT=1
    remote=${1:-origin}                     # git passes the remote's name (or its URL: fails open)
    while read -r _ local_sha remote_ref remote_sha; do
        case "$local_sha" in *[!0]*) ;; *) continue ;; esac          # all zeros: a deletion
        case "$remote_ref" in refs/heads/*) ;; *) continue ;; esac   # tags and other refs
        branch=${remote_ref#refs/heads/}
        case "$remote_sha" in *[!0]*)                                # the remote already has it
            if [[ $branch =~ $TRUNK ]]; then
                git merge-base --is-ancestor "$remote_sha" "$local_sha" 2>/dev/null
                [ $? = 1 ] && refuse "this push rewrites $branch (not a fast-forward). The trunk is never rewritten; add a commit that undoes the change instead."   # 128: unknown commit, fail open
                state_check trunk "$remote_sha..$local_sha" "$branch" "$remote" "$branch"
            else
                branch_check "$local_sha" "$branch" "$remote"
            fi
            continue ;;
        esac
        conforms "$branch" || refuse "branch name '$branch' breaks the convention <type>/<work>." \
            "  type: ${TYPES//|/, }" \
            "  work: short kebab-case describing the change, e.g. feat/portable-workflow" \
            "Use a conforming name: git branch -m $branch <type>/<work>, then push that." \
            "If the remote refuses a conforming name, stop and ask."
        branch_check "$local_sha" "$branch" "$remote"
    done
    exit 0
fi

# Same check as session-start.sh's; repeated because the pre-push copy is deployed alone.
plugin_installed() {
    local d
    # Synced from claude.ai: synced/<org>_<account>/<plugin>; marketplace: cache/<market>/<plugin>;
    # the cloud setup script and deploy.sh: skills/workflow, loaded as workflow@skills-dir.
    for d in "$HOME"/.claude/plugins/synced/*/workflow* "$HOME"/.claude/plugins/cache/*/workflow* \
             "$HOME"/.claude/skills/workflow; do
        [ -e "$d" ] && return 0
    done
    return 1
}
if [ "${1:-}" = --repo-hook ]; then
    plugin_installed && { cat >/dev/null; exit 0; }
    shift
fi

if [ "${1:-}" = --status ]; then             # --status [branch]: session-start.sh passes it
    current=${2:-}
    [ -n "$current" ] || { cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null && current=$(git branch --show-current 2>/dev/null); }
    [ -z "$current" ] || conforms "$current" ||
        printf 'Branch %s breaks the <type>/<work> convention; rename it before pushing: git branch -m <type>/<work>\n' "$current"
    exit 0
fi

# ── PreToolUse: stdin is the tool call as JSON. Only --no-verify is judged here: it would skip
# the git hooks, which check everything else when the push actually happens. ──
input=$(cat)
case "$input" in *no-verify*|*commit*) ;; *) exit 0 ;; esac   # fast path
PY=""
for p in python3 python; do "$p" -c '' >/dev/null 2>&1 && { PY=$p; break; }; done
[ -n "$PY" ] || exit 0                             # can't parse the call: never block blind

# Prints the git subcommand a --no-verify (or `commit -n`) is given to. Here-document bodies and
# comments are text, not commands, so a message that mentions --no-verify is not judged.
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
found=$(printf '%s' "$input" | "$PY" -B -c '
import json, re, shlex, sys
HEREDOC = re.compile(r"(?<!<)<<(?!<)(-?)\s*([\"\x27]?)([A-Za-z_][A-Za-z0-9_]*)\2")
SEPARATORS = ";&|()\n"             # a line break ends a command, as `;` does
SQ = "\x27"                        # this program sits inside a single-quoted shell string

def without_heredocs(command):
    lines, out, i = command.split("\n"), [], 0
    while i < len(lines):
        out.append(lines[i])
        end = i
        for dash, _, word in HEREDOC.findall(lines[i]):
            j = end + 1
            while j < len(lines) and (lines[j].lstrip("\t") if dash else lines[j]) != word:
                j += 1
            if j == len(lines):
                break                  # an opener with no closing line is left as it is
            end = j
        i = end + 1
    return "\n".join(out)

def without_comments(command):
    """As bash does, outside quotes; shlex would let a comment swallow the line break after it."""
    out, quote, i = [], None, 0
    while i < len(command):
        c = command[i]
        if quote == SQ:
            quote = None if c == SQ else quote
        elif c == "\\" and i + 1 < len(command):
            if command[i + 1] != "\n":
                out.append(command[i:i + 2])
            i += 2
            continue
        elif quote:
            quote = None if c == quote else quote
        elif c in (SQ, "\""):
            quote = c
        elif c == "#" and (not out or out[-1][-1] in " \t" + SEPARATORS):
            while i < len(command) and command[i] != "\n":
                i += 1
            continue
        out.append(c)
        i += 1
    return "".join(out)

try:
    data = json.load(sys.stdin)
    command = data.get("tool_input", {}).get("command", "")
    if data.get("tool_name") == "PowerShell":
        sys.path.insert(0, sys.argv[1])
        import ps_words
        tokens = ps_words.flat(command)
    else:
        lexer = shlex.shlex(without_comments(without_heredocs(command)), posix=True,
                            punctuation_chars=SEPARATORS)
        lexer.whitespace_split, lexer.whitespace, lexer.commenters = True, " \t\r", ""
        tokens = list(lexer)
except Exception:
    sys.exit(0)

words = []
for token in tokens + [";"]:
    if not (token and set(token) <= set(SEPARATORS)):
        words.append(token)
        continue
    while words and "=" in words[0] and not words[0].startswith("-"):
        words = words[1:]                                  # leading VAR=value assignments
    if words and words[0].rsplit("/", 1)[-1] in ("git", "git.exe"):
        i = 1
        while i < len(words) and words[i].startswith("-"):  # git -C dir / -c key=value ... <sub>
            i += 2 if words[i] in ("-C", "-c") else 1
        sub, args = (words[i], words[i + 1:]) if i < len(words) else ("", [])
        if sub in ("commit", "push", "merge", "pull", "am", "rebase") and (
                "--no-verify" in args or (sub == "commit" and "-n" in args)):
            print(sub)
            break
    words = []
' "$here")
[ -n "${found%$'\r'}" ] || exit 0
echo "Blocked: --no-verify skips the commit guard and the push checks. Fix what the hook reports instead." >&2
exit 2
