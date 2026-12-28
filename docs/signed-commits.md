# Signed commits: what is enforced and where it can be bypassed

Every commit of a pull request must show "Verified" on GitHub. `scripts/dev/check-signed-commits` is the one implementation of that check.

## Two different guarantees

- **Every commit on `main` is Verified.** `protect-main` `required_signatures` gives this on its own. With squash merging, GitHub creates and signs the commit that lands, so it says nothing about whether the PR's commits were signed.
- **Every PR commit shows Verified:** it was signed with a key registered to the committer's GitHub account, or created and signed by GitHub itself (web editor, some bots). This has to be checked on the PR, before it merges. It says who made a commit, not that the code is safe: code-owner review is what judges the code.

## Enforcement points for PR commits

| Where | What runs | What it does not cover |
| --- | --- | --- |
| CI `signed commits` job on a pull request, part of the required `shellcheck + tests` check (#927) | The check, on every PR commit | A PR can edit its own copy of the workflow or the script |
| Consumer CI `signed-commits` job via `actions/check-signed-commits@<sha>` (#928) | The composite action, wrapping `check-signed-commits` from a pinned `main` SHA, in a required check | A PR can edit its own `ci.yml` (audited by `github-repo-lint`; `--apply-fix` inserts it) |
| The same job in the merge queue | The check, on the queue's range | It sees only the squash commits GitHub made, not the PR's commits, so it adds no protection for them |
| `scripts/dev/merge-stack` (#929) | The check as it is on freshly fetched `main`, on every PR that would land | See below |

## Supported events for the `ci.yml` trigger rule

`github-repo-lint` requires an unfiltered `pull_request` trigger (covering `opened`, `synchronize` and `reopened`, in block form, not `on: { ... }`) and allows only these events next to it, so the ungated `signed-commits` job does not run on an event `actions/check-signed-commits` cannot handle from the workflow's own triggers (a `workflow_call` caller is the exception, see below): `pull_request`, `merge_group`, `push`, `schedule`, `workflow_call` and `workflow_dispatch`. Any other event, such as `pull_request_target`, makes the audit fail.

`workflow_call` is allowed because a reusable workflow runs in its caller's event context, where `github.event_name` is the caller's event. The audit cannot see the callers, so a caller must itself run on one of the supported events; any other caller event makes the job fail with `SIGNED_COMMITS_UNSUPPORTED_EVENT`.

Adding an event to the list needs a reason in the commit message and a test in `tests/github-repo-lint-part-2.test`, and the `case "$EVENT_NAME"` dispatcher of `actions/check-signed-commits/action.yml` must handle it too (with a case in `tests/check-signed-commits.test`), because the action fails any event it does not know with `SIGNED_COMMITS_UNSUPPORTED_EVENT`. A consumer only benefits once its action pin is a `main` commit that contains that change. A repository that cannot meet the rule at all records a reviewed opt-out in `.github/repo-lint-exceptions.yml` (check id `signed-commits-ci`, a required `reason` and an optional `review-by` date; see the README section "Files-only mode and exceptions (#912)").

## Run the main checkout's merge-stack

Run it from the PR's worktree, but take the script from the main checkout, so a PR that edits `merge-stack` does not decide how it is judged:

```bash
"${REPOSITORY_HELPERS_DIR:-$HOME/work/ai/repository-helpers}"/scripts/dev/merge-stack --pr <n>
```

Refresh that checkout first, because a stale copy merges without the current check. The subshell keeps you in the PR's worktree, and the last command fails if that checkout's scripts are not those of `main`, even when the refresh reported success. Set `REPOSITORY_HELPERS_DIR` if the checkout is not at the default path:

```bash
(cd "${REPOSITORY_HELPERS_DIR:-$HOME/work/ai/repository-helpers}" && scripts/dev/start-development --refresh) && git -C "${REPOSITORY_HELPERS_DIR:-$HOME/work/ai/repository-helpers}" fetch origin main && git -C "${REPOSITORY_HELPERS_DIR:-$HOME/work/ai/repository-helpers}" diff --quiet FETCH_HEAD -- scripts
```

Both are instructions, not enforced rules: an old or edited script cannot be trusted to guard itself.

## Known gaps

- GitHub's merge button and a hand-run `gh pr merge` skip `merge-stack`.
- `gh stack merge` cannot be pinned to a head. With more than one open PR, `merge-stack` reads every head again just before it, which narrows the window but does not close it.
- A push made after auto-merge is enabled is not re-checked by `merge-stack`; only the CI job sees it.
- The check reads a PR's commit list between two reads of its head, so a head that moved away and back during the listing would not be noticed.
- Anyone who can change or bypass the repository rules can bypass all of this.

Until server-side enforcement exists (#932), code-owner review is the backstop: read any change to `ci.yml`, `merge-stack` or `check-signed-commits` closely, especially from a fork.

## Open work

- #928: `actions/check-signed-commits`, the canonical job snippet, the `github-repo-lint` audit + `--apply-fix` and the rollout to every org repository are done, and `rp_signed_commits_ci_enforce_existing` now defaults to `1`, so a repository whose `ci.yml` has no valid signed-commits job fails the audit (a repository with no `ci.yml` is not checked). Registering `Signed commits` as a required status check after a workflow PR merges is still done by hand or with the contexts of the repository preserved, because `scripts/github-repo-lint --repo OWNER/NAME --apply-fix --only classic-protection` replaces the required-context list with contexts discovered from `ci.yml` only.
- #932: a required check reported by a separate GitHub App, which a PR cannot edit.
