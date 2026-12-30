#!/usr/bin/env bash
# Bring the project's current branch up to date at the start of a new local session, only when that
# can't touch anyone's work: a fast-forward, with nothing uncommitted. Otherwise it changes nothing
# and prints one line saying what to do. Silent when there is nothing to say; always exits 0.
# session-start.sh --pull runs it, in kit repos only.
#
# It never merges, rebases, switches branch or updates submodules. Offline or slow
# (PROJECT_PULL_TIMEOUT, 4 s) it goes on with what the last fetch knew.

set -u

branch=$(git symbolic-ref --short -q HEAD 2>/dev/null) || exit 0     # detached, a rebase, no repo
remote=$(git config "branch.$branch.remote" 2>/dev/null) || remote=origin
git config "remote.$remote.url" >/dev/null 2>&1 || exit 0            # no remote: nothing to compare

# The dotfiles checkout on main has its own pull (scripts/auto-sync.sh), at the same moment.
own_sync=0
[ "$branch" = main ] && [ -f scripts/auto-sync.sh ] && own_sync=1

if [ "$own_sync" = 0 ]; then
    # GNU timeout, Homebrew's gtimeout, or perl's alarm, which macOS has. Asked for --version
    # because Windows' own timeout.exe is another program.
    secs=${PROJECT_PULL_TIMEOUT:-4} bound=""
    for c in timeout gtimeout; do
        "$c" --version >/dev/null 2>&1 && { bound="$c $secs"; break; }
    done
    limited() {
        if [ -n "$bound" ]; then $bound "$@"
        elif command -v perl >/dev/null 2>&1; then perl -e 'alarm shift; exec @ARGV' "$secs" "$@"
        else "$@"; fi
    }
    # Never wait for a password: HTTPS prompts, the Windows credential manager, an SSH passphrase.
    # Your own SSH command (env or core.sshCommand) is kept as it is.
    if [ -z "${GIT_SSH_COMMAND:-}" ] && ! git config core.sshCommand >/dev/null 2>&1; then
        export GIT_SSH_COMMAND="ssh -o BatchMode=yes"
    fi
    # In a subshell, so bash's own "Alarm clock" notice goes nowhere.
    ( GIT_TERMINAL_PROMPT=0 GCM_INTERACTIVE=never \
        limited git fetch --quiet --no-recurse-submodules "$remote" ; : ) >/dev/null 2>&1 </dev/null
fi

# Submodules don't count as changes: a build leaves files in them, and a fast-forward never
# touches their folders.
upstream="" ahead=0 behind=0 changes=0
while IFS= read -r line; do
    case "$line" in
        '# branch.upstream '*) upstream=${line#\# branch.upstream } ;;
        '# branch.ab '*) line=${line#\# branch.ab +}; ahead=${line%% *}; behind=${line##*-} ;;
        '#'*) ;;
        ?*) changes=$((changes + 1)) ;;
    esac
done <<< "$(git status --porcelain=v2 --branch --ignore-submodules=all 2>/dev/null)"

# A branch cut from origin/main may track origin/main; that is where it started, not its copy.
[ "${upstream#"$remote"/}" = "$branch" ] || { ahead=0 behind=0; }
[ "$own_sync" = 1 ] && behind=0

if [ "$behind" -gt 0 ] && [ "$ahead" -gt 0 ]; then
    printf 'Not pulled: %s has %s commit(s) that %s lacks, and lacks %s of its commits. Rebase or merge before new work.\n' \
        "$branch" "$ahead" "$upstream" "$behind"
    exit 0
fi

if [ "$behind" -gt 0 ] && [ "$changes" -gt 0 ]; then
    printf 'Not pulled: %s is %s commit(s) behind %s, and there are uncommitted changes. Commit or stash them, then: git pull --ff-only\n' \
        "$branch" "$behind" "$upstream"
elif [ "$behind" -gt 0 ]; then
    before=$(git rev-parse HEAD 2>/dev/null)
    if err=$(git -c submodule.recurse=false merge --ff-only --quiet "$upstream" 2>&1); then
        printf 'Pulled %s commit(s) into %s from %s.\n' "$behind" "$branch" "$upstream"
        # The session may have loaded these before the pull.
        git diff --quiet "$before" HEAD -- AGENTS.md CLAUDE.md .agents/STATE.md 2>/dev/null ||
            printf 'The pull changed AGENTS.md or .agents/STATE.md: read them again before you rely on them.\n'
        case "$(git diff --raw --ignore-submodules=none "$before" HEAD 2>/dev/null)" in
            *' 160000 '*|*':160000 '*)
                printf 'The pull moved a submodule, and its files are still the old ones: git submodule update --init\n' ;;
        esac
    else
        printf 'Not pulled: %s is %s commit(s) behind %s, and git refused: %s\n' \
            "$branch" "$behind" "$upstream" "$(printf '%s\n' "$err" | grep . | head -n 1 | cut -c1-160)"
    fi
fi

# Commits no branch on the remote has, whether or not this one was ever pushed.
unpushed=$(git rev-list --count HEAD --not --remotes 2>/dev/null) || exit 0
[ "$unpushed" -gt 0 ] 2>/dev/null &&
    printf '%s has %s commit(s) that are only on this machine. Push them before you switch machines.\n' "$branch" "$unpushed"
exit 0
