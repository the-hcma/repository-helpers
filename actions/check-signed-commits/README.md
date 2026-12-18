# check-signed-commits

Org composite action: fail unless GitHub reports every commit of a pull request (or merge queue range) as `verified`, wrapping [`scripts/dev/check-signed-commits`](../../scripts/dev/check-signed-commits) (repository-helpers#928).

A composite action keeps `check-signed-commits` and its shared libraries (`runner-bootstrap`, `github-api-rate-limit`) in one place instead of copying them into every consumer's `.github/ci/`. No checkout of the caller repository is required, and no extra token is needed beyond `github.token` with `contents: read` and `pull-requests: read`.

## Usage

Pin a full 40-character commit SHA that is on `main` (a merge commit), like [`setup-tmp-layout`](../setup-tmp-layout/README.md) and [`setup-actionlint`](../setup-actionlint/README.md). A canonical job template lives at [`scripts/lib/repo-practices-workflows/ci-signed-commits-job.snippet`](../../scripts/lib/repo-practices-workflows/ci-signed-commits-job.snippet):

```yaml
  signed-commits:
    name: Signed commits
    permissions:
      contents: read
      pull-requests: read
    runs-on: ubuntu-24.04
    timeout-minutes: 10
    steps:
      - uses: the-hcma/repository-helpers/actions/check-signed-commits@<sha on main>
```

Keep the job ungated and required: do not depend on a `guard` skip, do not add an `if:` condition (other than `always()`), do not set `continue-on-error`, and do not place it inside an excluded job such as `guard` or `secret-scan`. A skipped required check counts as passing on GitHub and can override a failed check on the same head. Non-PR workflow triggers (`push`, `workflow_dispatch`, and `schedule`) exit 0 with `NOTE: SIGNED_COMMITS_NOT_CHECKED` so workflows that still carry those triggers stay green without needing a job-level `if:`; any other event (such as `pull_request_target`) fails closed with `ERROR: SIGNED_COMMITS_UNSUPPORTED_EVENT`.

## Threat model

Because a pull request runs its own copy of `.github/workflows/ci.yml`, it can weaken or remove the job. Code-owner review catches workflow edits, and `scripts/dev/merge-stack` re-runs `check-signed-commits` from freshly fetched `main` on every PR it lands until server-side enforcement exists (see [docs/signed-commits.md](../../docs/signed-commits.md)).
