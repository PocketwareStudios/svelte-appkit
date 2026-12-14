# svelte-appkit

A prototype: Svelte 5 components rendered as **native macOS views** (AppKit), no web view.
It uses Svelte's experimental [custom renderer](https://svelte.dev/docs/svelte/custom-renderers) API.
The Svelte code runs in JavaScriptCore, the JavaScript engine built into macOS.

```sh
./run.sh                          # build the Svelte bundle and the Swift app, open the window
./run.sh --self-test /tmp/check   # click through the demo, write PNGs + the view tree, exit 0/1
```

Needs Xcode (Swift 6), Node 22 and pnpm. Tested on macOS 27 / Apple Silicon.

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
- **`Sources/SvelteAppKit/JSRuntime.swift`** creates the `JSContext` and installs the browser-like globals
  Svelte needs: `console`, `setTimeout`/`setInterval`, `queueMicrotask`, `performance.now`. JavaScriptCore
  drains its microtasks whenever a call from Swift returns, so Svelte's effects run right after each event or timer.
- **`Sources/SvelteAppKit/NativeTree.swift`** maps node ids to AppKit views and applies the ops.
- **`js/vite.config.ts`** builds one IIFE script, `js/dist/app.js`. It resolves Svelte with the
  `svelte-custom-renderer` condition and points `experimental.customRenderer` at `renderer.ts`.

## Elements

| Element  | AppKit view      | Attributes / events                                                                                          |
| -------- | ---------------- | ------------------------------------------------------------------------------------------------------------ |
| `box`    | `NSStackView`    | `direction` (`column`\|`row`), `gap`, `padding`, `align` (`start`\|`center`\|`end`\|`fill`), `background`, `radius` |
| `text`   | label            | `size`, `weight`, `color` (`#hex`, `secondary`, `accent`, `label`); its text is all the text inside it      |
| `button` | `NSButton`       | `disabled`; `onclick`                                                                                        |
| `input`  | `NSTextField`    | `value`, `placeholder`; `oninput` (`e.currentTarget.value`), `onsubmit` (Return)                             |
| any      |                  | `grow` (take the free space along the parent's axis), `width`, `height`                                      |

Bare text inside a `box` becomes a label. Whitespace between elements is ignored. Unknown tags render as
`box`, with a warning.

## Limits (by design of Svelte's custom renderers, or not done yet)

- No CSS: `class` and `style` reach the renderer as plain strings and are ignored. Layout uses the
  attributes above.
- Not allowed by Svelte with a custom renderer: `bind:` on elements (use `value` + `oninput`),
  transitions and animations, `{@html}`, `<svelte:window>`/`<svelte:head>`, and the legacy `on:` directive.
- No hot reload, no scrolling container, no images, lists are not virtualized, no accessibility work yet.
  There's also no `fetch`, `WebSocket` or `localStorage` in the JS context: JavaScriptCore has none of
  them, so they'd be bridged from Swift like the timers.
- Each event looks up its node by walking the tree, and `getNextSibling` scans the parent's children.
  Fine for a demo, not for big trees.

## Possible next steps

1. `scroll` element (`NSScrollView`), `image`, `toggle` (`NSSwitch`).
2. `fetch` and `WebSocket` bridged to `URLSession`, and `localStorage` bridged to `UserDefaults`.
3. Hot reload: watch `js/dist/app.js`, then re-create the `JSContext` and root view.
4. An iOS host: the same `renderer.ts` with a `UIKit` version of `NativeTree.swift`. JavaScriptCore is
   also on iOS, so the JS side doesn't change.
