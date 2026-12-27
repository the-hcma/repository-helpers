# repo-lint-files-only

Org composite action: run `github-repo-lint --files-only` on the checked-out repository, so a violation of a file convention fails the pull request instead of surfacing later on the org monitor (repository-helpers#912).

It reads the committed files of the checkout and no setting, ruleset or protection rule, so `github.token` with `contents: read` is enough and no admin token is needed. The full audit, which does read settings, stays on the daily monitor and on `--strict-onboarding` runs.

```yaml
jobs:
  repo-lint:
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v7.0.1
        with:
          persist-credentials: false
      - uses: the-hcma/repository-helpers/actions/repo-lint-files-only@<sha on main>
```

Pin a full commit SHA that is on `main`, like [`setup-tmp-layout`](../setup-tmp-layout/README.md), and make the job a required check.

## Checks

The files-only set is the checks that read repository files: workflow checks (tmp layout, `uses:` pinning, signed-commits job, cleanup workflows, CVE check, pnpm and Python jobs, `ci.yml` triggers), `.agents/rules` and the Cursor shims, the `AGENTS.md` bootstrap, `dependabot.yml` cooldown, `.gitignore` trackability, CODEOWNERS and the licence. Checks of settings, rulesets, classic protection, labels, org properties and the host-local secret-audit ledger are left to the full audit.

The action runs with `--strict-onboarding`, so the `ci.yml` `merge_group` wiring is required too. A repository on a plan without rulesets (where the full audit skips that check) records an exception for `graphite-merge-queue`.

## Exceptions

A reviewed deviation is recorded in `.github/repo-lint-exceptions.yml`, one entry per check:

```yaml
exceptions:
  - check: tmp-layout-ci
    reason: the timeout helper passes "$@" on purpose (false positive)
    review-by: 2027-03-01
  - check: protect-main-ruleset
    reason: engage has a single maintainer, so code owner review would lock main
```

- `check` is the name of the check function without `rp_check_`, underscores written as hyphens (`rp_check_tmp_layout_ci` is `tmp-layout-ci`). An id that matches no check fails, so a typo cannot hide a finding.
- `reason` is required.
- `review-by` (`YYYY-MM-DD`) is optional. From the day after it, the entry reports `EXCEPTED (expired)` as a failure and the check runs again.
- An excepted check prints `EXCEPTED: <repo>: <check>: <reason>` and is not run, so `--apply-fix` never changes what it would have changed and `--dry-run` never plans it. The same file applies to the full audit, to `--apply-fix` and to `scripts/dev/pre-pr-checks` (which reads the committed branch copy).

In this mode only exceptions for the file checks are looked at; one for a settings check applies to the full audit. An exception covers a whole check for the repository. A narrower one (one file or one line) is not supported yet.
