# svelte-appkit

Svelte 5 components rendered as **native views** on macOS (AppKit) and iOS (UIKit), with no web view.
It uses Svelte's experimental [custom renderer](https://svelte.dev/docs/svelte/custom-renderers) API.
The Svelte code runs in JavaScriptCore, the JavaScript engine built into both systems. One Svelte bundle
drives both apps.

> **Status: experiment.** It's not ready for production apps. The element set is small, and the APIs will
> change, both ours and Svelte's custom renderer.

<p>
  <img src="docs/macos.png" alt="The demo app on macOS" height="420">
  &nbsp;
  <img src="docs/ios.png" alt="The same demo on iOS" height="420">
</p>

<sub>The same `App.svelte` running on macOS (left) and in the iOS Simulator (right). The screenshots were
written by the self-test.</sub>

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

- **Apple-only and small.** Swift plus one TypeScript file, with no Rust and no layout engine of its own.
  AppKit and UIKit stack views do the layout.
- **The system's own controls.** `NSSwitch`, `UISlider` and the other standard views, with their look,
  behaviour and dark mode.
- **Embeddable.** The core (`SvelteNativeCore`) is a Swift package. An existing app could host a Svelte
  screen in one of its own views.

```sh
./run.sh                              # macOS: build the Svelte bundle and the Swift app, open the window
./run.sh --self-test /tmp/check       # macOS: click through the demo, write PNGs + the view tree, exit 0/1
ios/run.sh                            # iOS: build, install and open in the Simulator (DEVICE="iPhone 17")
ios/run.sh --self-test /tmp/check-ios # iOS: same self-test, in the Simulator
```

Needs Xcode (Swift 6), Node 22, pnpm and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (iOS project).
Tested on macOS 27 / Apple Silicon and the iOS 27.2 simulator.

## Layout of the repo

| Path                         | What                                                                                     |
| ---------------------------- | ---------------------------------------------------------------------------------------- |
| `js/`                        | The Svelte app (`src/App.svelte`) and the custom renderer (`src/renderer.ts`)            |
| `Sources/SvelteNativeCore/`  | Shared Swift: JavaScriptCore runtime, the op protocol (`NativeTree`), the self-test script |
| `Sources/SvelteAppKit/`      | macOS app: AppKit views (`AppKitTree.swift`), window, test driver                        |
| `ios/`                       | iOS app: UIKit views (`Sources/UIKitTree.swift`), scene, test driver; `project.yml` for XcodeGen |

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
- **`NativeTree`** (`Sources/SvelteNativeCore/NativeOps.swift`) is what each platform implements: `create`,
  `setAttribute`, `setText`, `setChildren`, `release`. `AppKitTree` and `UIKitTree` map node ids to views.
- **`SelfTestScript`** (core) runs the same steps and checks on both platforms through a small driver
  that presses the real controls.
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
  There's also no `fetch`, `WebSocket` or `localStorage` in the JS context: JavaScriptCore has none of
  them, so they'd be bridged from Swift like the timers.
- Images are cached in memory by `src` (`SvelteNativeCore/ImageLoader.swift`), with no disk cache. Plain
  `http://` URLs are blocked by iOS's App Transport Security unless the app's Info.plist allows them.
- iOS: multi-line labels sometimes wrap before the full width (UIKit sizes them in two passes).
- Every row of a long list is a real view (no recycling): fine for dozens, not thousands.
- Each event looks up its node by walking the tree, and `getNextSibling` scans the parent's children.
  Fine for a demo, not for big trees.

## Possible next steps

1. Horizontal `scroll`, bundled image assets (today: data/http/file URLs), a `select` (`NSPopUpButton` / `UIMenu`).
2. `fetch` and `WebSocket` bridged to `URLSession`, and `localStorage` bridged to `UserDefaults`.
3. Hot reload: watch `js/dist/app.js`, then re-create the `JSContext` and root view.
4. Android: the same `renderer.ts` on a JavaScript engine there (JavaScriptCore or Hermes) with a Kotlin
   view layer. The op protocol is plain arrays, so it carries over.

## Related projects

- [Native Shell (nsh)](https://github.com/longbridge/nsh): a Rust UI framework with native views on iOS,
  Android, macOS, Windows, Linux and the web. [NativeSvelte](https://github.com/fractalmandala/nativesvelte)
  adapts it to Svelte.
- [gpuix-svelte](https://github.com/khromov/gpuix-svelte): Svelte on GPUI (Zed's UI toolkit), desktop only.
- [Nativium](https://github.com/firatciftci/nativium): HTML and CSS rendered natively on iOS and Android.
- [Svelte Native](https://github.com/halfnelson/svelte-native): Svelte on NativeScript.

## Contributing and license

See [CONTRIBUTING.md](CONTRIBUTING.md). MIT licensed, see [LICENSE](LICENSE).
