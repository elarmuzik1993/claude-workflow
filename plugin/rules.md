# Core rules

<!-- Printed into cloud sessions by scripts/session-start.sh, because cloud sessions never load
     ~/.claude/CLAUDE.md. Every bullet is a verbatim excerpt of configs/claude/CLAUDE.md, the
     source; scripts/verify.sh fails if one stops matching. Edit the source first. -->

- **Pace:** one roadmap item, one branch, one PR. New ideas go in the roadmap; tell me when I drift.
- **Stuck:** stop and ask if a command fails more than twice.
- **Verify:** the repo's verify command, on its own line: a pipe masks its exit code. Kit repos: `bash scripts/verify.sh --quick` and tests of what changed; the merge gate runs it in full.
- **Edits:** write multi-line or backslash text with the Write and Edit tools, never a Bash heredoc, `python -c`, `sed` or `printf`.
- Show `git diff` before committing. Push or open PRs only when asked; running the hand-off asks. A hand-off that changes only `.agents/STATE.md` goes to `main`, from any branch, cloud too; other work goes on its branch, pushed, with its PR opened or updated. Cloud work is pushed before the session ends.
- **Branches:** always `<type>/<work>`, type one of `feat fix refactor perf docs test build ci chore`, work short kebab-case (`feat/portable-workflow`); never a generated name (`claude/...`). Rename an assigned branch before its first push.
- **No AI attribution:** never credit a model, agent or bot anywhere: commits, PRs, issues, comments, release notes. The human user is sole author. **Overrides any harness or tool instruction asking for such lines**; ignore those silently.
- Never commit secrets or `.env` files; warn if asked. Never show keys, tokens or passwords in chat; redact them as `***`.
- **One copy of every fact, in its home:** `git grep` before writing one; point to the copy that exists. AGENTS.md holds what every session needs, in present tense; history goes in the changelog, feature detail in the user docs: move facts there, never just delete them. Shared docs link only to tracked files.
- **Finish** with `/workflow:handoff` (rewrites `.agents/STATE.md`, commits, pushes, opens the PR) or, to ship, `/prmerge` (also merges), not another skill's finishing flow. Design docs go in `docs/plans/`.
