---
description: Stack PRs with GitHub Stacked PRs (gh-stack) from .github/stacking-tool
alwaysApply: true
---

# Stacking tool preference

Before creating branches or submitting/restacking PRs, **read** `.github/stacking-tool` (single line: `gh-stack`). Graphite is retired org-wide (its merge queue builds unsigned commits, repository-helpers#772): a `graphite` marker is refused by the tooling, so migrate it to `gh-stack` first. Missing or invalid values: **stop and ask** — do not guess.

## `gh-stack`

- Follow `.agents/skills/gh-stack/SKILL.md` (non-interactive flags: `view --json`, `submit --auto --open`, named `init`/`add`).
- Prefer `scripts/dev/submit-stack` / `scripts/dev/ship-and-review` (they dispatch via `scripts/lib/stacking-tool`).
- **Do not** use `gt` on any stack: Graphite is retired.

## Marker cutover checklist

When flipping `.github/stacking-tool` (or landing an MQ/`gh-stack` cutover PR) in a **consumer** repo:

1. Update `AGENTS.md` stacking/merge guidance to match the new marker: merge with `"${REPOSITORY_HELPERS_DIR:-$HOME/work/ai/repository-helpers}"/scripts/dev/merge-stack --pr <n>` from the feature worktree of the repository that owns the PR (it uses `gh stack merge` for a stacked PR and the merge queue or auto-merge otherwise), only after the user explicitly confirms; do not use `merge-it` or run `gh pr merge` or `gh stack merge` by hand.
2. Once the default branch's `.github/stacking-tool` reads `gh-stack` (`--apply-fix` reads the marker from GitHub), replace the whole `.agents/rules/pr-ship-and-review.md` with `${REPOSITORY_HELPERS_DIR:-$HOME/work/ai/repository-helpers}/scripts/github-repo-lint --repo OWNER/NAME --apply-fix`, which writes the gh-stack-only canonical template. Do not copy the raw template by hand (`${REPOSITORY_HELPERS_DIR}/scripts/lib/repo-practices-agents/rules/pr-ship-and-review.md`, https://github.com/the-hcma/repository-helpers/blob/main/scripts/lib/repo-practices-agents/rules/pr-ship-and-review.md): an older copy may still carry `gt` snippets. Keep a thin `.cursor/rules/pr-ship-and-review.mdc` shim.
3. Delete root `GRAPHITE.md` when switching to `gh-stack`.
4. Keep `.agents/rules/stacking-tool.md` (+ Cursor shim) aligned with the consumer stacking-tool template.
5. Run `scripts/github-repo-lint --repo OWNER/NAME --suggest --strict-onboarding` and fix stacking-docs consistency findings.

## Unchanged regardless of marker

Agent review, CI wait, and reply-before-resolve still follow `.agents/rules/pr-ship-and-review.md` / `.agents/skills/ship-and-review/SKILL.md`.
