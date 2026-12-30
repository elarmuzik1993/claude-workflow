---
name: kit
description: Install the repo kit (AGENTS.md, .agents/STATE.md, scripts/verify.sh) into the current repo and fill it in from that repo alone. Use when the user says "install the kit", "set up this repo for the workflow", or runs /workflow:kit, or when session start reports kit problems.
---

# Install and fill in the repo kit

The kit is what a session in this repo starts from, so a wrong fact here misleads every later
session. **Take every fact from this repo's files and from commands you run in it.** Nothing
from other repos, from earlier in this conversation, or from what similar projects usually do.
If this session has worked in another repo, say so and suggest a fresh session started on this
one; stop if the user agrees.

In Antigravity, which leaves the skill-folder variable in the commands below unset, write this
skill's own folder path in its place.

1. **Scope.** `git rev-parse --show-toplevel` names the repo; say which one you are setting up.
   If the tree has uncommitted changes, ask before going on. Work on a `chore/repo-kit` branch;
   in a cloud session that means renaming the assigned `claude/...` branch.
2. **Install.** Run `bash "${CLAUDE_SKILL_DIR}/install-repo-kit.sh" .` (the installer sits in
   this skill's base directory). It creates only what is missing and never overwrites.
   - An existing `AGENTS.md` stays. Add the template's *Current state* and *Session workflow*
     sections to it (`${CLAUDE_SKILL_DIR}/templates/AGENTS.md.tmpl`) and its one-line *Rules*
     pointer. Keep the repo's own conventions; never copy the global rules in.
   - An existing `CLAUDE.md` that doesn't import `AGENTS.md`: add a line `@AGENTS.md`. Ask
     before deleting anything.
3. **Fill in `AGENTS.md`** from the README, the manifests (`package.json`, `pyproject.toml`,
   `Makefile`, ...), the CI workflows and the top-level layout. A command goes in *Commands*
   only if it appears in one of those files or you ran it. Where the repo gives no answer,
   delete the placeholder and add a question under *Next* in STATE.md; never fill it with a
   guess. Keep the file short: it loads in every session.
4. **Replace `scripts/verify.sh`** with the checks CI or the manifests already run. If the repo
   has none, write the smallest checks that catch real breakage, and build any list they walk
   (assets, pages, routes) from the source files when the script runs, never typed out: a
   typed list misses the next file that changes. `--quick` is a quick subset to run by hand: a few
   seconds, no network, and no output at all when clean. Run both modes.
   A check that fails on today's code stays and goes under *Known issues*; never drop a check
   to get green. If the checks need dependencies a fresh clone lacks, add `.agents/bootstrap.sh`
   with the repo's install command; cloud sessions run it at start, and the merge gate runs it in
   its fresh worktree before verify.
5. **Write `.agents/STATE.md`** as `/workflow:handoff` step 3 describes, from this session's
   evidence: the repo as it will be once the kit merges, so the pending review goes in the
   report, not here. *Next* starts with the owner's open questions from steps 3 and 4. Concrete
   steps only; a line like "incoming feature requests" tells the next session nothing.
6. **Check.** `bash "${CLAUDE_SKILL_DIR}/install-repo-kit.sh" --check .` must print nothing, and
   `bash scripts/verify.sh` must pass or have its failures recorded as step 4 says.
7. **Commit and report.** Show `git diff`, commit, and in a cloud session push the branch. Don't
   merge: the first `AGENTS.md` shapes every later session, so the user reviews it, ideally as
   a PR. Report what you filled in, which commands you ran and which you only found in files,
   and the questions left for the owner.

## When the check reports CONTEXT, DEADREF or RULES

The kit is in place but its documents have drifted. Fix them on a `docs/<work>` branch as one
PR the owner reviews. The homes, and *Move, don't delete*, are the hand-off skill's step 4.

- **Over budget** (`CONTEXT`): split `AGENTS.md` section by section. Keep what every session
  needs, in present tense. Every other fact goes to its home: `git grep` it, write it there if
  it isn't there yet, then remove it here. Old history goes into the CHANGELOG under its
  release, with only the versions and dates the old text gives. Report the size before and
  after, and each fact you moved with where it went.
- **Dead references** (`DEADREF`): ask the owner, file by file, whether to commit it (without
  anything private) or keep it private. Kept private: name it in words, without its path
  ("the maintainer's release checklist, kept outside git").
- **Old rules** (`RULES`): replace the `## Rules` section with the template's one-line pointer,
  keeping any rule that is specific to this repo.
