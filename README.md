<p align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="assets/brand/artalized-wordmark-on-dark.svg"><img src="assets/brand/artalized-wordmark-on-light.svg" alt="Artalized" width="420"></picture></p>

# Artalized UI

[![Test status](https://github.com/Artalized/artalized-ui/actions/workflows/ci.yml/badge.svg?branch=main&event=push)](https://github.com/Artalized/artalized-ui/actions/workflows/ci.yml?query=branch%3Amain)

The app for [Artalized](https://github.com/Artalized/artalized), which runs the work you do with AI as a
fixed list of steps: a pipeline. In the app you see a pipeline as a graph, follow each step while it runs,
and answer when it asks you something.

![A review-changes run in the Artalized UI. The run waits at the step Pick the fixes. On the right are the two bugs that the AI found, and a field for the answer.](doc/assets/screenshots/run-waiting-for-you.png)

*An AI step reviewed a change and found two bugs. The run waits until you say which ones to fix. The
pictures on this page use example data.*

**Public beta, source only.** There is no ready-made download yet, so you [build it yourself](#build-it).
Everything also works without the app, from the command line. New to Artalized? Start with the
[website](https://artalized.com) and the [tutorial](https://artalized.com/tutorial).

## What you can do with it

- **Follow a run live.** See which step is running and what it prints.
- **Look inside each step.** See its input and output, and how many tokens each AI step used.
- **Answer from one place.** Runs that wait for you are listed under *Needs you*, from every pipeline in
  the project.
- **Talk about a run.** Each run has its own chat for you and the colleagues who may connect to your server.
- **Start and change pipelines.** Start one from the list, or open it in the editor.
- **Use more than one server.** Save the servers you work with, on this computer or on another, and
  switch between them.

![The pipelines of a project, each with its pack, its last run and a Run button.](doc/assets/screenshots/pipelines.png)

*All pipelines of a project, and the packs they come from.*

![The review-changes pipeline in the editor: scripts, one AI step and one question, with the settings of the AI step on the right.](doc/assets/screenshots/pipeline-editor.png)

*The same review pipeline in the editor, with the settings of its AI step.*

![The Tokens view of a run in the Artalized UI. Bars show the tokens of each AI step, colored by model. The step Write the code used the most.](doc/assets/screenshots/tokens.png)

*The Tokens view of a larger pipeline: what each AI step used, for each try and each model.*

## Build it

You need Linux, git, and the [Flutter SDK](https://docs.flutter.dev/get-started/install) (stable channel,
3.44 or newer). On Debian or Ubuntu, install the packages that a Linux build uses:

```bash
sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev libsecret-1-dev
```

### Try it without a server

The demo runs on example data. It needs no server, no account and no AI:

```bash
git clone https://github.com/Artalized/artalized-ui.git
cd artalized-ui
flutter run -d linux -t lib/main_demo.dart
```

Click *Sign in with Google* on the first screen. The demo only pretends to sign in: it opens no browser and
uses no account, and the example data appears after a few seconds.

### Running locally

[Install Artalized](https://github.com/Artalized/artalized#quick-start) and start its server on the same
computer. Then run the app from this checkout:

```bash
flutter run -d linux --release
```

It finds the server and signs in by itself, without a Google account, unless that server has remote
access on.

To add the app to the menu of your desktop, build and install it. Repeat this after you pull changes:

```bash
flutter build linux --release
scripts/install-ui-linux.sh --skip-build
```

`scripts/install-ui-linux.sh --uninstall` removes it again.

### Signing in with Google

A server on another computer, or one with remote access on, asks for a Google sign-in. For now that works
only with a Google client of your own, or for accounts on Artalized's test-user list. Create a desktop
OAuth client in the Google Cloud Console, set its ID as `_googleClientId` in `lib/src/app.dart` and in
`additional_google_client_ids` of the server's `server.json`, and put its secret in `dev.env.json`, which
git ignores:

```bash
cp dev.env.json.example dev.env.json
# edit dev.env.json and paste the client_secret
flutter run -d linux --release --dart-define-from-file=dev.env.json
```

`flutter build` takes the same flag. How to reach your server from another network is in the
[remote access guide](https://github.com/Artalized/artalized/blob/master/doc/remote-access.md).

## Good to know

- **Linux first.** The desktop app for Linux is the one to use today. The code also builds for the web and
  Android, but those versions are still being tested ([how to build them](doc/client-release.md)). The
  Android app does not notify you when a run waits for you. Windows and macOS are not supported yet.
- **The editor keeps only what it knows.** When you save a pipeline, fields that the editor does not know
  are dropped. Commit the file first, so that you can see what changed
  ([details](doc/development.md#pipeline-editor-yaml-round-trip-is-lossy-by-design)).

## Learn more

| I want to... | Read |
|---|---|
| Install Artalized and run a first pipeline | [Tutorial](https://artalized.com/tutorial) |
| Understand Artalized itself | [Artalized/artalized](https://github.com/Artalized/artalized) |
| Fix a problem with building or testing the app | [doc/troubleshoot.md](doc/troubleshoot.md) |
| Change the app | [CONTRIBUTING.md](CONTRIBUTING.md) and [doc/development.md](doc/development.md) |
| Build packages for other platforms | [doc/client-release.md](doc/client-release.md) |
| Report a security problem | [SECURITY.md](SECURITY.md) |

## License

Open source under the Apache License 2.0 ([LICENSE](LICENSE)), like the rest of Artalized.
