<p align="center">
  <img src="docs/logo.svg" alt="" width="128" height="128">
</p>

<h1 align="center">svelte-appkit</h1>

Svelte 5 components rendered as **native views** on macOS (AppKit), iOS (UIKit) and Android (Android
views), with no web view. It uses Svelte's experimental
[custom renderer](https://svelte.dev/docs/svelte/custom-renderers) API. The Svelte code runs in
JavaScriptCore on Apple systems, the engine built into them, and in [QuickJS](https://bellard.org/quickjs/)
on Android. One Svelte bundle drives all three apps.

> [!WARNING]
> **Work in progress.** This is an experiment, not ready for production apps. The element set is
> small, and the APIs will change, both ours and Svelte's custom renderer.
>
> **Vibe coded.** Almost all of the code was written with an AI coding agent
> ([Claude Code](https://claude.com/claude-code)), steered and checked by a human through the
> self-tests and screenshots. Read it with that in mind. If you'd like to help it go faster, you can
> share tokens: pick an item from [Possible next steps](#possible-next-steps), point your own agent at
> it, and send a pull request. See [CONTRIBUTING.md](CONTRIBUTING.md).

<p>
  <img src="docs/macos.png" alt="The demo app on macOS" height="420">
  &nbsp;
  <img src="docs/ios.png" alt="The same demo on iOS" height="420">
  &nbsp;
  <img src="docs/android.png" alt="The same demo on Android" height="420">
</p>

<sub>The same `App.svelte` running on macOS, in the iOS Simulator and in the Android emulator. The
screenshots were written by the self-test.</sub>

```svelte
<box gap={12} padding={20} grow>
  <box direction="row" gap={8} align="center">
    <toggle checked={showCounter} onchange={(e) => (showCounter = e.currentTarget.checked)} />
    <text>Show the counter</text>
  </box>
  <slider min={11} max={28} value={size} oninput={(e) => (size = e.currentTarget.value)} />
  <scroll gap={6} grow>
    {#each todos as todo (todo.id)}
      <text size={size}>{todo.text}</text>
    {/each}
  </scroll>
</box>
```

## Why this one

Other projects put Svelte on native UI too (see [Related projects](#related-projects)). This one aims to be:

- **Small.** One TypeScript renderer, plus a thin view layer per platform in that platform's own
  language (Swift, Kotlin). No Rust and no layout engine of its own: stack views and `LinearLayout` do
  the layout.
- **The system's own controls.** `NSSwitch`, `UISlider`, `SeekBar` and the other standard views, with
  their look, behaviour and dark mode.
- **Embeddable.** The Apple core (`SvelteNativeCore`) is a Swift package, and the Android side is a few
  Kotlin classes. An existing app could host a Svelte screen in one of its own views.

```sh
./run.sh                              # macOS: build the Svelte bundle and the Swift app, open the window
./run.sh --self-test /tmp/check       # macOS: click through the demo, write PNGs + the view tree, exit 0/1
ios/run.sh                            # iOS: build, install and open in the Simulator (DEVICE="iPhone 17")
ios/run.sh --self-test /tmp/check-ios # iOS: same self-test, in the Simulator
android/run.sh                        # Android: build, install and open (boots the first emulator if none is running)
android/run.sh --self-test /tmp/check-android
```

Needs Node 22 and pnpm, plus:
- macOS and iOS: Xcode (Swift 6) and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (iOS project).
- Android: the Android SDK (Android Studio's, or `ANDROID_HOME`), JDK 17+ and an emulator or a device.
  Gradle comes with the wrapper.

Tested on macOS 27 / Apple Silicon, the iOS 27.2 simulator and an Android 17 (API 37) emulator.

## Layout of the repo

| Path                         | What                                                                                     |
| ---------------------------- | ---------------------------------------------------------------------------------------- |
| `js/`                        | The Svelte app (`src/App.svelte`), the custom renderer (`src/renderer.ts`), fetch/WebSocket/localStorage (`src/web.ts`) and the self-test (`src/selftest.ts`) |
| `Sources/SvelteNativeCore/`  | Shared Swift: JavaScriptCore runtime, the op protocol (`NativeTree`), the self-test bridge |
| `Sources/SvelteAppKit/`      | macOS app: AppKit views (`AppKitTree.swift`), window, test driver                        |
| `ios/`                       | iOS app: UIKit views (`Sources/UIKitTree.swift`), scene, test driver; `project.yml` for XcodeGen |
| `android/`                   | Android app (Kotlin): QuickJS runtime (`JSRuntime.kt`), Android views (`AndroidTree.kt`), networking (`WebHost.kt`), self-test |
| `tools/test-server.mjs`      | HTTP + WebSocket server for the self-test's network step (no dependencies)               |

To run on a real iPhone: `cd ios && xcodegen generate`, open `SvelteUIKit.xcodeproj`, pick your team under
Signing, change the bundle identifier (`dev.svelte-appkit.demo`) to one of yours, and run.

## How it works

```
App.svelte ──► js/src/renderer.ts ──batch of ops──► NativeTree.swift ──► NSStackView / NSTextField / NSButton
   ▲               (tree of plain JS objects)        (one view per node id)        │
   └──────────────── __dispatch(id, "click" | "input" | "submit", payload) ◄───────┘
```

- **`js/src/renderer.ts`** implements Svelte's `Renderer`. Svelte asks it about the tree synchronously
  (`getParent`, `getNextSibling`, ...), so the tree lives in JS as plain objects. Changes made during a tick
  are sent to Swift in one call, `__native.apply(ops)`, at the next microtask. Native views are created lazily.
  Nodes that are removed and not re-inserted in the same tick are released.
- **`Sources/SvelteNativeCore/JSRuntime.swift`** creates the `JSContext` and installs the browser-like globals
  Svelte needs: `console`, `setTimeout`/`setInterval`, `queueMicrotask`, `performance.now`. JavaScriptCore
  drains its microtasks whenever a call from Swift returns, so Svelte's effects run right after each event or timer.
- **`js/src/web.ts`** gives the app `fetch` (with `Headers` and `Response`), `WebSocket` and `localStorage`.
  Neither JavaScriptCore nor QuickJS has them, so each host provides a few string-only primitives
  (`__native.http`, `wsOpen`/`wsSend`/`wsClose`, `storage`) and calls back `__httpDone` and `__wsEvent`.
  The browser-like part is written once in JS. The hosts use `URLSession` and `UserDefaults`
  (`SvelteNativeCore/WebHost.swift`), and OkHttp and `SharedPreferences` (`WebHost.kt`).
- **`NativeTree`** (`Sources/SvelteNativeCore/NativeOps.swift`) is what each platform implements: `create`,
  `setAttribute`, `setText`, `setChildren`, `release`. `AppKitTree` and `UIKitTree` map node ids to views.
- **`js/src/selftest.ts`** is the self-test, shared by every platform: it clicks through the demo,
  checks the native view tree after each step and saves a snapshot per step. It reaches the native side
  through one call, `__native.test(command, arg)`. Each platform answers it with a small driver that
  presses its real controls: `AppKitTestDriver`, `UIKitTestDriver` (through `SelfTestScript` in the
  Swift core) and `SelfTest.kt`. A last step checks `fetch`, `WebSocket` and `localStorage` against
  `tools/test-server.mjs`, which the run scripts start (Android reaches it through `adb reverse`).
- **Android** (`android/app/src/main/java/.../`): `JSRuntime.kt` runs the same bundle in QuickJS
  ([quickjs-wrapper](https://github.com/HarlonWang/quickjs-wrapper), prebuilt). Op batches and events
  cross the bridge as JSON, and the timers live in JS, with Kotlin scheduling the wake-ups.
  `AndroidTree.kt` maps node ids to views: `box` is a `LinearLayout` (`grow` is the child's layout weight,
  `gap` an empty divider), `scroll` a `ScrollView`, `slider` a `SeekBar`, `toggle` a `Switch`.
  Sizes are dp and text sizes sp.
- **`js/vite.config.ts`** builds one IIFE script, `js/dist/app.js`. It resolves Svelte with the
  `svelte-custom-renderer` condition and points `experimental.customRenderer` at `renderer.ts`.

## Elements

| Element  | macOS / iOS view                 | Attributes / events                                                                                          |
| -------- | ---------------- | ------------------------------------------------------------------------------------------------------------ |
| `box`    | `NSStackView` / `UIStackView`    | `direction` (`column`\|`row`), `gap`, `padding`, `align` (`start`\|`center`\|`end`\|`fill`), `background`, `radius` |
| `scroll` | `NSScrollView` / `UIScrollView` around a column | `gap`, `padding`, `align`, `background`, `radius`. Has no size of its own: give it `grow` or `height` |
| `text`   | `NSTextField` label / `UILabel`  | `size`, `weight`, `color` (`#hex`, `secondary`, `accent`, `label`); its text is all the text inside it      |
| `button` | `NSButton` / `UIButton`          | `disabled`; `onclick`                                                                                        |
| `input`  | `NSTextField` / `UITextField`    | `value`, `placeholder`; `oninput` (`e.currentTarget.value`), `onsubmit` (Return)                             |
| `slider` | `NSSlider` / `UISlider`          | `value`, `min` (0), `max` (100), `step` (values snap to it), `disabled`; `oninput` while dragging, `onchange` on release (`e.currentTarget.value`) |
| `toggle` | `NSSwitch` / `UISwitch`          | `checked`, `disabled`; `onchange` (`e.currentTarget.checked`). Put a `text` next to it as its label |
| `img`    | layer-backed `NSView` / `UIImageView` | `src` (`data:`, `http(s)://`, `file://`), `alt`, `fit` (`contain`\|`cover`\|`fill`), `radius`; `onload` (`naturalWidth`/`naturalHeight` on `currentTarget`), `onerror` |
| any      |                                  | `grow` (take the free space along the parent's axis), `width`, `height`                                      |

The root fills the window (or the screen's safe area), so `grow` on the outer box, and then on a `scroll`
inside it, gives the list all the remaining height. Bare text inside a `box` becomes a label. Whitespace between elements is ignored. Unknown tags render as
`box`, with a warning.

## Limits (by design of Svelte's custom renderers, or not done yet)

- No CSS: `class` and `style` reach the renderer as plain strings and are ignored. Layout uses the
  attributes above.
- Not allowed by Svelte with a custom renderer: `bind:` on elements (use `value` + `oninput`),
  transitions and animations, `{@html}`, `<svelte:window>`/`<svelte:head>`, and the legacy `on:` directive.
- No hot reload, no horizontal scrolling, lists are not virtualized, no accessibility work yet.
- `fetch` and `WebSocket` carry text only (UTF-8): no `Blob`, `ArrayBuffer`, `FormData` or binary
  messages, and no `AbortController`. Enough for a JSON API and a chat socket. Plain `http://` and
  `ws://` are allowed only to local addresses (iOS: `NSAllowsLocalNetworking`; Android:
  `res/xml/network_security_config.xml` for 127.0.0.1, localhost and the emulator's 10.0.2.2).
- Images are cached in memory by `src` (`SvelteNativeCore/ImageLoader.swift`), with no disk cache. Plain
  `http://` URLs are blocked by iOS's App Transport Security unless the app's Info.plist allows them.
- iOS: multi-line labels sometimes wrap before the full width (UIKit sizes them in two passes).
- Android: QuickJS is an interpreter, slower than JavaScriptCore's JIT, which matters only for big
  trees. `SeekBar` has whole-number steps only: without `step`, the
  range is split in 1000.
- Every row of a long list is a real view (no recycling): fine for dozens, not thousands.
- Each event looks up its node by walking the tree, and `getNextSibling` scans the parent's children.
  Fine for a demo, not for big trees.

## Possible next steps

1. Horizontal `scroll`, bundled image assets (today: data/http/file URLs), a `select` (`NSPopUpButton` / `UIMenu`).
2. Binary bodies for `fetch` (`arrayBuffer()`, uploads) and `AbortController`.
3. Hot reload: watch `js/dist/app.js`, then re-create the `JSContext` and root view.
4. Windows: WinUI 3 in C#, with a JavaScript engine such as Jint or ClearScript.

## Related projects

- [Native Shell (nsh)](https://github.com/longbridge/nsh): a Rust UI framework with native views on iOS,
  Android, macOS, Windows, Linux and the web. [NativeSvelte](https://github.com/fractalmandala/nativesvelte)
  adapts it to Svelte.
- [gpuix-svelte](https://github.com/khromov/gpuix-svelte): Svelte on GPUI (Zed's UI toolkit), desktop only.
- [Nativium](https://github.com/firatciftci/nativium): HTML and CSS rendered natively on iOS and Android.
- [Svelte Native](https://github.com/halfnelson/svelte-native): Svelte on NativeScript.

## Contributing and license

See [CONTRIBUTING.md](CONTRIBUTING.md). MIT licensed, see [LICENSE](LICENSE).
