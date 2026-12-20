# Contributing

Thanks for looking. This is a work in progress, so issues and small pull requests are the most useful.

## Vibe coding welcome

This project is vibe coded: most of it was written by an AI coding agent and checked through the
self-tests. Pull requests written the same way are welcome. Spending your own tokens on an item from
the README's "Possible next steps" is the fastest way to help. Two asks:

- Read the diff before you open the pull request, and say which agent or model you used.
- Keep each pull request to one thing (one element, one platform, one fix), with the self-tests passing.

## Before you open a pull request

1. Run the self-tests. They drive the real controls and fail if a check fails:
   ```sh
   ./run.sh --self-test /tmp/check-mac
   ios/run.sh --self-test /tmp/check-ios
   android/run.sh --self-test /tmp/check-android
   ```
   For a change to styles, also run each with `--styled` first (`./run.sh --styled --self-test <dir>`).
   They start `tools/test-server.mjs` (Node 22) on port 8787 for the network step; set `SELFTEST_PORT`
   if that port is taken. Look at the PNGs they write: a layout bug can pass the checks.
2. Run `pnpm check` (0 errors) and `pnpm test`.
3. A new element needs all of these: its tag in `packages/svelte-appkit/src/renderer.ts`, its types in `packages/svelte-appkit/src/elements.d.ts`,
   a view in `AppKitTree.swift`, `UIKitTree.swift` **and** `AndroidTree.kt`, a row in the README's
   element table, and a self-test step in `js/src/selftest.ts`. If the step needs a new driver command,
   add it to `SelfTestScript.swift` (with `AppKitTestDriver` and `UIKitTestDriver`) and to `SelfTest.kt`.

## Scope

- macOS, iOS and Android. Another platform is welcome as a separate `NativeTree` implementation that
  passes the same self-test.
- The system's own controls and look. Custom-drawn widgets are out of scope.
- Svelte's custom renderer API is experimental. When Svelte changes it, pin the version in `js/package.json`
  and note it in the pull request.
