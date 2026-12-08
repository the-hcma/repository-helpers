---
description: Ship a PR end-to-end — local gates, submit, agent review loop, operator email
alwaysApply: true
---

# PR ship and agent review (contract)

When the user asks to **ship**, **submit**, **open a PR**, or **babysit agent review**, work in a **stack worktree** only (see `.cursor/rules/pr-workflow.mdc`).

**Read** [`.agents/skills/ship-and-review/SKILL.md`](../skills/ship-and-review/SKILL.md) before the agent-review loop — full CI loop, triage, quota, CodeRabbit, Bugbot, and exit-code detail live there. **`scripts/wait-for-agent-review --help`** is the exit-code SSOT.

Helper scripts:

- **`scripts/wait-for-agent-review`** — poll, triage, email (no self-approve)
- **`scripts/trigger-agent-review`** — request a review from the configured agent
- **`scripts/dev/approve-pending-deployments`** — approve WAITING GitHub environment jobs (`github-repo-lint`, `dep-updater`) on the operator's behalf (`gh` is the operator). Do not wait for a human Actions UI click. `scripts/dev/post-pr-submission-checks` runs this while waiting for CI. On **`ERROR: ENVIRONMENT_APPROVAL_FAILED`**, stop and tell the operator.

Configure `~/.config/agent-review.env` from `etc/agent-review.env.example` (`AGENT_REVIEW_REPORT_TO`, SMTP).

## Happy path

Prefer the all-in-one (runs pre-pr-checks, submit, CI wait, then the agent-review loop):

```bash
scripts/dev/ship-and-review
```

Or the manual phases (mutually exclusive with `ship-and-review` above — do not chain both):

```bash
scripts/dev/pre-pr-checks
scripts/dev/submit-stack                       # includes post-pr-submission-checks
./scripts/wait-for-agent-review loop --pr <n>  # when CI is green
```

After every later push, re-run **`scripts/dev/post-pr-submission-checks --pr <n>`** before agent review or merge. Do not skip CI wait unless the user opts out. On `NOTE: GITHUB_RATE_LIMIT_*` from `gh` wrappers, wait for reset/retry (see ship-and-review Skill) — do not treat an in-progress rate-limit wait as a hard failure.

### Conventional Commits PR titles (squash / release-please)

`gh stack submit --auto` may set the PR title from the **branch name**, not Conventional Commits. When the repo squash-merges with `squash_merge_commit_title=PR_TITLE` and `squash_merge_commit_message=BLANK`, that title becomes the entire squash commit message and release-please’s signal.

Before the review loop or merge:

```bash
scripts/ensure-pr-conventional-title --pr <n>
# or: scripts/gh-api pr edit <n> --title 'feat: …'
```

`post-pr-submission-checks` runs this after submit (before CI wait). `wait-for-agent-review complete` re-checks before the operator email. Non-compliant titles are auto-derived from the most releasable commit subject (`feat` > `fix` > other) when possible.

**Multi-layer stacks (`gh-stack`):** `gh stack submit --auto` opens a PR per branch in one call. `stacking_tool_submit` (used by `scripts/dev/submit-stack`) automatically checks **every** PR currently in the stack after that submit — not just the branch you happened to submit from — via `scripts/lib/stacking-tool`'s `stacking_tool_ensure_stack_conventional_titles`. A non-compliant title on any layer that cannot be auto-derived fails the submit. Fix one layer by hand with `scripts/ensure-pr-conventional-title --pr <n>`.

`--open` marks every layer's PR ready for review, not only the one you push. A push that repairs CI or answers review therefore runs `scripts/dev/submit-stack --no-open`, or push the bare command without `--open`, while another layer is unfinished, so that layer stays a draft (repository-helpers#900). `submit-stack --no-open` passes `--allow-draft` to its own CI check; while the PR is a draft, after a bare push run `scripts/dev/post-pr-submission-checks --pr <n> --allow-draft`, because the check otherwise stops at `PR is draft` before it waits for CI. A layer that was already ready stays ready when pushed without `--open`: run `gh pr ready <n> --undo` first when the repair must stay a draft. Once the repaired layer has passed its quality gates, mark only that PR ready with `gh pr ready <n>`. The same holds for an initial submit of a stack with an unfinished layer (`scripts/dev/submit-stack --no-open`, so every layer is a draft): run its CI check with `--allow-draft`, and run it bare once the PR is ready. A bare check cannot pass on a draft, so a repo rule that requires the bare check after every push applies to a ready PR: for such a repo, mark the layer ready with `gh pr ready <n>` once it has passed its quality gates and then run the bare check, and do not count that later check as covering the earlier draft push. The draft state is temporary: a layer stays a draft only while it, or another layer, is unfinished, and it is marked ready before it ships, so a repo rule that says PRs are published holds for every PR that ships. `wait-for-agent-review` does not complete for a draft (exit 11), so run the review loop after `gh pr ready <n>`.

### GitHub body formatting

Multi-paragraph issue/PR bodies and comments: write a temp file, lint, then `--body-file` — see `.agents/rules/github-content-formatting.md` and `scripts/lint-github-markdown`. For issues use `scripts/gh-issue create|edit` (lint runs before the API call). Do not hand-wrap paragraphs across short physical lines — GitHub’s issue/PR UI hard-breaks on a lone newline.

### Closing the issue

Say in the PR description whether the merge should close the issue. Default, unless the repository's own `AGENTS.md` states a different convention (that wins):

1. A PR that completes an issue puts `Closes #N.` in its description as its own sentence, so the merge closes the issue. For an issue in another repository, qualify it: `Closes OWNER/REPOSITORY#N.`, because a bare `#N` means an issue in the PR's own repository.
2. A PR that is only one step of a larger issue says `Part of #N.` and does not close it (for an issue in another repository write `Part of OWNER/REPOSITORY#N.`). The last PR of the series closes the issue, and it must target the default branch when it merges: GitHub ignores a closing keyword on a PR into any other branch (for example a lower layer of a stack), so close the issue explicitly after the work lands.
3. A PR with a closing keyword is merged only after the user agrees the issue is done, because the merge closes it. Ask for that confirmation explicitly, naming each issue: approval to merge is not it.

Avoid applying a "no closing keywords" convention to every PR regardless of whether it finishes the issue: finished issues then stay open and need a manual close pass. Spell the keyword as `.agents/rules/github-content-formatting.md` item 3 requires.

## Agent review essentials

> **Reply before resolve (required):** Post an on-thread human reply via **`reply-thread`** (or `reply-comment`) **before** **`resolve-thread`**. Exit **3** means threads lack a human reply. Pending feedback also includes operator-authored PR conversation comments until an explicit URL-citing reply + **`resolve-comment`**.

When `check` reports **`complete_ready: true`** (requires **agent sign-off** on the current head: for CodeRabbit that is the head's `Review completed` commit status or `Finished` check run, a clean pass with no comments included; `Review rate limited` ends green but is not a review):

```bash
./scripts/wait-for-agent-review complete --pr <n>
```

- **No self-approve** — `complete` emails the operator; it does not run `gh pr review --approve`.
- **Batch the fix pushes (#865).** CodeRabbit allows only a few reviews per hour and every push starts one, so triage all feedback before pushing, pass `pre-pr-checks`, and push once per round. For a series of pushes run `scripts/wait-for-agent-review hold --pr <n>` first and `scripts/wait-for-agent-review release --pr <n>` after (exit **14** means the PR is on hold, after any unanswered feedback (exit 3): nothing is waited for or asked, and it cannot complete while held: `release` lifts the hold and requests the one incremental review of the series). Details: the canonical skill.
- **No `merge-it`.** Merge only after the user explicitly confirms, and only with `"${REPOSITORY_HELPERS_DIR:-$HOME/work/ai/repository-helpers}"/scripts/dev/merge-stack --pr <n>`, the main checkout's script and never the PR worktree's copy, run from the feature worktree of the repository that owns the PR: it picks the right command for the repository's merge setup (`gh stack merge` for a stacked PR, the merge queue or auto-merge otherwise) and confirms the enqueue. For a PR in a gh stack, pass the top PR's number and run it from that stack's worktree: it refuses a lower layer, and it lands the top PR and every open PR below it, so name those PRs and get confirmation for the whole stack first. Do not call `gh pr merge` or `gh stack merge` by hand, do not add the `merge-it` label, and do not pipe the command through `tail` or `head`: read its exit status and output. Refresh that checkout first, from inside it (`(cd "${REPOSITORY_HELPERS_DIR:-$HOME/work/ai/repository-helpers}" && scripts/dev/start-development --refresh) && git -C "${REPOSITORY_HELPERS_DIR:-$HOME/work/ai/repository-helpers}" fetch origin main && git -C "${REPOSITORY_HELPERS_DIR:-$HOME/work/ai/repository-helpers}" diff --quiet FETCH_HEAD -- scripts`): the last command fails if that checkout's scripts are not those of `main`, and a stale copy merges without the current signature check. The subshell keeps you in the PR's worktree.

## Flaky tests are never accepted

A test that fails and then passes on the same code is a **bug to fix**. Never record it as known-flaky, list it, skip or quarantine it, or retry until green. When CI goes green only on a rerun, `post-pr-submission-checks` fails with `CI_FLAKE_DETECTED`: fix the root cause and push the fix (rerunning does not clear it for that head). A flake in code this PR did not touch still gets an issue or PR first, linked from this PR.

## Exit codes (condensed)

| Code | Meaning |
| --- | --- |
| 0 | Success / `complete_ready` / PR merged |
| 1 | Usage or prerequisite error |
| 2 | Wait: not fresh yet, pending CI, or transient mergeability |
| 3 | Threads lack a human reply (triage; use `reply-thread`) |
| 4 | `BEHIND` — run `wait-for-agent-review restack` |
| 5 | Fresh review but agent not empty yet |
| 6 | PR non-convergence timeout (12h cap) — give-up |
| 7 | All agent quotas exhausted — give-up |
| 8 | Agent GitHub check failed to run |
| 9 | Wait idle break (`loop` continues) |
| 10 | Required CI failed — agent fixes and resumes (no email; escalate only if unfixable) |
| 11 | Permanent merge block — human intervention |
| 14 | PR on hold (`hold` paused CodeRabbit) — nothing is waited for or asked until `release`; no email |
| 15 | CI is not progressing: `ERROR: CI_STUCK` (a check shows pending although its job is done; the line carries the `gh run rerun <run> --job <job>` command) or `ERROR: CI_PENDING_TIMEOUT` (CI pending past its cap) — operator email; re-run the job, then resume |

See the Skill for triage of issue comments and pull-request review bodies, CodeRabbit on_push (`@coderabbitai review` is forbidden), cooldown/full-review gate, quota fallback chain, and give-up/complete paths.
