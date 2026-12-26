---
description: Tests never reach the network; stub every GitHub and registry call
alwaysApply: true
---

# No network in tests

A test must give the same result with the network cable pulled. It never calls GitHub, a package registry, a git remote or any other host; a server it starts itself on the loopback address is fine.

## What enforces it

- `tests/lib/no-network` (sourced by every test file, mostly through `tests/lib/no-host-pacing`, and by `scripts/dev/run-tests`) points every proxy at a port nothing listens on, lets git use local repositories only, and replaces the `gh` token with one that opens nothing.
- A `gh` call that no stub answers is refused with `ERROR: NETWORK_IN_TEST`. Under `scripts/dev/run-tests` it also fails the test file, even when the code under test ignored the failure. A script that puts another `gh` directory first on `PATH` skips the refusal and its record: the real `gh` then runs, and only the proxy and the token stop it.

The block covers programs that honor proxy variables (`gh`, `curl`, `uv`, `npm`, `pnpm`, `cargo`, Python). A raw socket would get past it, so do not write one.

The refusal has one answer built in: `gh stack --help` succeeds without running the real `gh`, because with `CI` set `gh` downloads and installs a missing official extension just to show its help.

## Do

- Fake `gh` in the case that needs an answer: a script put first on `PATH`, or an override of the function that makes the call.
- When the code under test only has to cope without GitHub, list the calls with `test_gh_unavailable '<glob>' …`, as narrowly as the file allows.
- Give package managers and `curl` local fixtures (`file://` URLs, loopback servers) or a fake.
- Pass `"${no_network_env[@]}"` to any `env -i`, which would otherwise drop the block and the record of refused calls.

## Do not

- Unset the proxy variables, `GIT_ALLOW_PROTOCOL` or `NO_NETWORK_LOG` to make a test pass.
- Call the real `gh` by its full path.
- Widen a `test_gh_unavailable` glob to `'*'`.
