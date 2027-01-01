# Contributing to the Artalized client

This repository holds the first-party Artalized Flutter client, licensed under the Apache License
2.0 ([LICENSE](LICENSE)). The platform it connects to (server, pipeline engine, CLI, packs) lives in
its own repository, `Artalized/artalized`, under the same licence and the same contribution terms.

## Developer Certificate of Origin (DCO)

Contributions are accepted under the Apache License 2.0. Sign off every commit to certify the
[Developer Certificate of Origin](https://developercertificate.org/): that you wrote the change, or
have the right to submit it under this licence.

```bash
git commit -s    # adds "Signed-off-by: Your Name <you@example.com>"
```

No contributor licence agreement is asked for.

## Building

Prerequisites: the Flutter SDK (stable channel), and for the tool tests Python 3.12 with
[uv](https://docs.astral.sh/uv/).

```bash
flutter pub get
flutter run -d linux
```

Google sign-in needs a Google OAuth client of your own; see
[Running locally](README.md#running-locally).

## Testing

```bash
scripts/check.sh                   # everything, including the integration tests
scripts/check.sh --no-integration  # dart analyze, flutter test, tool tests, public API pin
scripts/install-hooks.sh           # opt in: run scripts/check.sh before every push
```

GitHub runs these checks on every pull request, with only one of the integration tests. Run
`scripts/check.sh` before you open one. The integration tests run against a server installed from the platform's published
package, pinned in [platform-pin.json](platform-pin.json); [doc/test.md](doc/test.md) describes
each step.

## Submitting a change

Changes land only through a pull request from a fork, for maintainers too.

1. Fork the repository and create a branch in your fork.
2. Make your change, with tests.
3. Write commit messages in conventional form: `<type>(<scope>): <description>`.
4. Sign off every commit (`git commit -s`).
5. Open a pull request from your fork against `main`.

Maintainers merge with a rebase, so keep your commits clean and atomic.
