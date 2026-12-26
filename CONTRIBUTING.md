# Contributing to MANIAIC

Thanks for helping. Small fixes can go straight to a pull request. For anything bigger, open an issue first so nobody does the same work twice.

## Set up

You need macOS 26 or later, Apple silicon and the Command Line Tools (`xcode-select --install`).

```sh
./scripts/build-app.sh      # builds dist/MANIAIC.app
./scripts/test.sh           # unit tests, a few seconds once built
```

To run the whole path without a window (needs `ffmpeg` to make the test recordings):

```sh
./scripts/make-fixtures.sh
swift run maniaic-check Fixtures/garden.mp4 --out /tmp/maniaic
```

To try things without touching your own projects, point the app at an empty folder:

```sh
MANIAIC_HOME=/tmp/maniaic-home dist/MANIAIC.app/Contents/MacOS/MANIAIC
```

## Reporting a bug

Say what you did, what you expected and what happened, with your macOS version. If one video causes it, its codec, size and frame rate help a lot. **Please don't post footage of people who haven't agreed to it.**

## Pull requests

- Keep each one about one thing.
- Add a test for a bug you fix. It should fail without the fix.
- Run `./scripts/test.sh` before you send it.
- Editing features belong in `Sources/ManiaicCore/Toolbox.swift` when they can, so the app, the chat and the MCP server all get them.
- Write labels and messages in plain words.
- Don't add anything that sends data off the Mac without asking the person first.
