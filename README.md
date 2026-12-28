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
- **Embeddable.** An npm package, a Swift package and an Android library, each with a `SvelteHost`
  that puts the app in a view of your own (see [Use it in your app](#use-it-in-your-app)).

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

## Use it in your app

Nothing is published to npm, Maven or a Swift registry yet, so you use the repo itself (a git
submodule or a checkout next to your app). Three pieces:

**1. The Svelte app** depends on the `svelte-appkit` package (`packages/svelte-appkit`), and Vite builds
it into one script:

```jsonc
// package.json
"dependencies": { "svelte-appkit": "link:../svelte-appkit/packages/svelte-appkit" },
"devDependencies": { "svelte": "5.61.0", "@sveltejs/vite-plugin-svelte": "^7.3.3", "vite": "^8.4.2" }
```

```ts
// vite.config.ts: compiles against the native renderer, builds dist/app.js
import { defineConfig } from 'vite';
import { svelteAppKit } from 'svelte-appkit/vite';
export default defineConfig({ plugins: [svelteAppKit()] }); // options: entry, outDir, fileName, svelte

// src/main.ts
import { mount } from 'svelte-appkit'; // also installs fetch, WebSocket and localStorage
import App from './App.svelte';
mount(App);
```

**2. A native host** loads that script. Each platform has a `SvelteHost` with a `view` to put on screen.

macOS and iOS (Swift package: product `SvelteAppKit` on macOS, `SvelteUIKit` on iOS):

```swift
.package(path: "../svelte-appkit") // or .package(url: "https://github.com/PocketwareStudios/svelte-appkit", branch: "main")

import SvelteAppKit // or SvelteUIKit
let host = SvelteHost()
window.contentView = host.view // iOS: controller.view = host.view
try host.load(contentsOf: Bundle.main.url(forResource: "app", withExtension: "js")!)
```

Android (the library in `android/svelte-appkit`, through a Gradle composite build):

```kotlin
// settings.gradle.kts
includeBuild("../svelte-appkit/android")
// app/build.gradle.kts
implementation("dev.svelteappkit:svelte-appkit")

// in an Activity
val host = SvelteHost(this)
setContentView(host.view)
host.loadAsset("app.js") // copy dist/app.js to src/main/assets/
```

**3. Copy the bundle** into the native app on each build: a resource on Apple platforms, an asset on Android.
The demos do it in `run.sh`, `ios/project.yml` and `android/run.sh`.

### A WebSocket server in the app (optional)

`svelte-appkit/server` runs a WebSocket server on the device, so other devices on the same network can
connect to the app: a local relay, a game host, a rehearsal room. Its API is a subset of the
[`ws`](https://github.com/websockets/ws) package's server, so relay code written for Node with `ws`
can run unchanged (alias `ws` to `svelte-appkit/server` in Vite).

```ts
import { WebSocketServer } from 'svelte-appkit/server';

const wss = new WebSocketServer({ port: 3777, bonjour: { type: '_myapp._tcp', name: 'Rehearsal' } });
wss.on('listening', () => console.log(wss.address())); // { port: 3777, addresses: ['192.168.2.1'] }
wss.on('connection', (socket) => socket.on('message', (data) => socket.send(`echo: ${data}`)));
```

If another server has the port, the `error` event's `code` is `EADDRINUSE`, as in Node, and `close`
follows.

It runs on Network.framework on macOS and iOS (`SvelteNativeCore/ServerHost.swift`) and on
[Java-WebSocket](https://github.com/TooTallNate/Java-WebSocket) with `NsdManager` for the
Bonjour/DNS-SD advertisement on Android (`ServerHost.kt`). Text messages only. On iOS, an app that
accepts connections from other devices needs `NSLocalNetworkUsageDescription` (and
`NSBonjourServices` listing the type) in its Info.plist, and the server only runs while the app is in
the foreground. A macOS app with App Sandbox needs the incoming-connections entitlement.

Other devices find it with `svelte-appkit/discovery`, which browses Bonjour and resolves each service
to an IPv4 address and port (NWBrowser on Apple, `NsdManager` on Android):

```ts
import { ServiceBrowser } from 'svelte-appkit/discovery';

const browser = new ServiceBrowser('_myapp._tcp');
browser.on('found', ({ name, host, port }) => console.log(name, `ws://${host}:${port}`));
browser.on('lost', (name) => console.log(name, 'went away'));
```

On iOS, browsing also needs both Info.plist keys. On Android, connecting to a found server over plain
`ws://` needs cleartext traffic allowed for any address (the demo's `network_security_config.xml`),
since Android can't allow just private IP ranges.

### Native modules (optional)

A native module adds a native feature without changing svelte-appkit: the app (or a separate
package) registers it on the host, and Svelte calls it by name with `svelte-appkit/modules`.
Arguments, results and event payloads are JSON values. A failed call rejects with a
`NativeModuleError` whose `code` says why.

```swift
// Swift: a NativeModule, registered on the host's runtime
final class Haptics: NativeModule {
	let name = "haptics"
	func call(_ method: String, args: [Any], reply: ModuleReply) {
		guard method == "tap" else { return reply.reject("unknown-method", method) }
		// …
		reply.resolve()
	}
}
host.runtime.register(Haptics())
```

```kotlin
// Kotlin: the same interface, registered on the SvelteHost
host.register(object : NativeModule {
    override val name = "haptics"
    override fun call(method: String, args: JSONArray, reply: ModuleReply) { /* … */ reply.resolve() }
})
```

```ts
import { callNative, hasNativeModule, onNativeEvent } from 'svelte-appkit/modules';
if (hasNativeModule('haptics')) await callNative('haptics', 'tap');
const off = onNativeEvent('player', 'progress', (p) => console.log(p)); // ModuleHost.emit on the native side
```

A module's `attach(to:)` gets a `ModuleHost`: `emit(event, payload)`, and the window (Apple) or
activity (Android) to present native UI from.

### Sign in with Apple

On macOS and iOS (Apple requires it on iOS once another social sign-in is offered), the optional
`SvelteAppleSignIn` product: the system's sign-in sheet, no SDK. The app needs the Sign in with Apple
capability. Not available on Android (`appleSignInAvailable()` is false there).

```swift
import SvelteAppleSignIn
host.runtime.register(AppleSignInModule())
```

```ts
import { appleSignInAvailable, signInWithApple } from 'svelte-appkit/apple';
const { idToken, user } = await signInWithApple(); // verify the token on your backend
```

Apple returns the user's name and email only the first time they sign in to the app.

### Push notifications

`svelte-appkit/push` registers for push and gives your backend the device token:

```ts
import { pushAvailable, registerForPush } from 'svelte-appkit/push';
if (pushAvailable()) {
  const { platform, token } = await registerForPush(); // asks the user; platform is 'apns' or 'fcm'
}
```

**iOS** has the module built in (APNs, needs the Push Notifications capability and a device). UIKit hands
the token to the app delegate, so forward it:

```swift
func application(_ app: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
    PushNotifications.didRegister(deviceToken: token)
}
func application(_ app: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
    PushNotifications.didFail(error)
}
```

**Android** needs your Firebase project (`google-services.json`, the Firebase SDK), so the library doesn't
ship it: register a module named `push` that answers `register` with `{ platform: 'fcm', token }`:

```kotlin
class PushModule : NativeModule {
    override val name = "push"
    override fun call(method: String, args: JSONArray, reply: ModuleReply) {
        if (method != "register") return reply.reject("unknown-method", "no such method")
        FirebaseMessaging.getInstance().token
            .addOnSuccessListener { reply.resolve(JSONObject().put("platform", "fcm").put("token", it)) }
            .addOnFailureListener { reply.reject("register", it.message ?: "FCM refused") }
    }
}
host.register(PushModule())
```

Taps: `onNotificationTap` gives you the custom data of each notification the user taps, including the one
that started the app:

```ts
import { onNotificationTap } from 'svelte-appkit/push';
const stop = onNotificationTap((data) => openScreenFor(data)); // data: { kind: 'chat_message', groupId: '…' }
```

On iOS call `PushNotifications.install()` from `application(_:didFinishLaunchingWithOptions:)` so a launching tap
isn't missed (notifications that arrive while the app is open are not shown). On Android your `PushModule`
answers `launch` (the notification that started the app, once, or null) and emits a `tap` event with the
notification's `data` extras.

There is no push module on macOS.

### Keep the screen awake

Every host registers a built-in `screen` module, with a small wrapper, for a phone that hosts a session
and must not lock:

```ts
import { keepScreenAwake } from 'svelte-appkit/device';
await keepScreenAwake(true); // false lets it sleep again
```

iOS sets `isIdleTimerDisabled`, macOS holds a display-sleep power assertion, Android sets
`FLAG_KEEP_SCREEN_ON`. It lasts while the app is in front.

To keep hosting while the app is in the background (Android only; iOS suspends apps):

```ts
import { keepRunning, onKeepRunningStopped } from 'svelte-appkit/device';
await keepRunning(true, { title: 'blabla', text: 'Hosting the band' }); // a foreground service + notification
onKeepRunningStopped(() => stopHosting());                                // the user pressed Stop on it
await keepRunning(false);
```

It is a foreground service (type `specialUse`) with an ongoing notification, a wake lock and a Wi-Fi lock;
start it while the app is in front. The library's manifest adds the permissions and the service. The service
keeps the process alive, not the activity: call `KeepRunning.stop(this)` from your activity's `onDestroy`
when `isFinishing`, or the notification outlives a swiped-away app. Android 13+ shows the notification only
once the app has the notification permission.

The same module opens links (`http`, `https` and `mailto:` only; other schemes are refused):

```ts
import { openUrl } from 'svelte-appkit/device';
await openUrl('https://example.com'); // true when the system handled it
```

The clipboard and the share sheet are in the same module:

```ts
import { copyText, readText, shareText } from 'svelte-appkit/device';
await copyText('ABCD-1234');
const pasted = await readText();      // string | null
await shareText('Join us: ABCD-1234'); // the system share sheet (macOS: the share menu)
```

`shareText` resolves true once shown (on iOS: true only if the user picked a target). iOS may ask the
user to allow pasting text that came from another app; Android 10+ lets only the app in front read the
clipboard.

Turning the screen, and the size it has (phones; a Mac answers false and has no size):

```ts
import { onScreenSize, setFullscreen, setOrientation } from 'svelte-appkit/device';
await setOrientation('any');       // follow the device; 'landscape' / 'portrait' turn it now; 'default' = as the app started
await setFullscreen(true);         // hide the status and navigation bars
const off = onScreenSize(({ width, height }) => (landscape = width > height)); // now, and at every change
```

Android needs `orientation|screenSize|screenLayout` in the activity's `configChanges` (or it restarts). iOS
needs a `SvelteViewController(host:orientations:)` as the window's root, and every orientation the app asks for
in Info.plist's `UISupportedInterfaceOrientations`.

### Web views

For what needs the DOM (a score renderer such as alphaTab, a karaoke display), a `webview` shows a page and
exchanges strings with it:

```svelte
<webview name="score" html={page} grow onmessage={(e) => handle(JSON.parse(e.currentTarget.data))} />
```

```ts
import { postToWebView } from 'svelte-appkit/webview';
postToWebView('score', JSON.stringify({ play: true }));
// in the page: window.addEventListener('message', (e) => e.data);  appkit.postMessage(string) sends back
```

Messages are strings (send JSON). `evaluateInWebView(name, js)` runs a script in the page. The page is
plain web content: load libraries from `src`/`baseUrl` or inline them in `html`.

### Pick a file

A built-in `files` module opens the system's document picker (`NSOpenPanel`, `UIDocumentPickerViewController`,
`ACTION_OPEN_DOCUMENT`) and returns the file's bytes, for example to upload them to a presigned URL:

```ts
import { pickFile } from 'svelte-appkit/files';
const file = await pickFile({ types: ['image/*', 'application/pdf'] }); // null if the user cancels
if (file) await fetch(presignedUrl, { method: 'PUT', headers: { 'Content-Type': file.type }, body: file.bytes });
```

For a profile picture, `pickFile({ types: ['image/*'], maxPixels: 512, photos: true })` answers with a small
upright JPEG, from the photo library on iPhone.

The file is read whole into memory (`maxBytes`, default 50 MB, else it rejects with `too-large`). On Android
the activity forwards its result: `override fun onActivityResult(...) { host.onActivityResult(requestCode, resultCode, data) }`.

### Sign in with Google

The first module, on every platform, with the same JS API:

```ts
import { googleSignInAvailable, signInWithGoogle } from 'svelte-appkit/google';
const { idToken, user } = await signInWithGoogle(); // rejects with code 'cancelled' if the user backs out
```

Send the ID token to your backend and verify it there: `user` is read from it unchecked.

**macOS and iOS**: `GoogleSignInModule`, in the `SvelteGoogleSignIn` Swift product. No Google SDK: it
runs OAuth 2.0 with PKCE in an `ASWebAuthenticationSession` (the system's sign-in sheet), then trades
the code for tokens, so it also returns an access token for the `scopes` asked.

```swift
import SvelteGoogleSignIn
host.runtime.register(GoogleSignInModule(clientId: "1234-abc.apps.googleusercontent.com"))
```

Use an **iOS** OAuth client from the Google Cloud console (it serves macOS too). Its redirect,
`com.googleusercontent.apps.1234-abc:/oauth2redirect`, is caught by the session itself, so no URL
type is needed. The macOS demo registers it when `GOOGLE_CLIENT_ID` is set.

**Android**: `GoogleSignInModule` in the `svelte-appkit-google` Gradle library, through Credential
Manager's Sign in with Google sheet (Google Play services).

```kotlin
// build.gradle.kts: implementation(project(":svelte-appkit-google"))
host.register(GoogleSignInModule(webClientId = "1234-web.apps.googleusercontent.com"))
```

Pass a **Web application** client ID: it is the ID token's audience, so the backend must accept it
too. Google also wants an **Android** client in the same Cloud project, with the app's package name
and signing certificate SHA-1. Credential Manager only signs in: no access token, and `scopes`,
`loginHint` and `ephemeral` are ignored. Extra error codes: `no-account`, `unavailable` (no Play
services). Offline, Google's sheet still lists the accounts but answers with a cancel; the module
checks the connection and rejects with `network` instead. The demo registers it with `--es googleClientId <id>`.

### Styling with Skeleton (optional)

A styling engine gives `class` a meaning. The first one is [Skeleton](https://www.skeleton.dev): its
themes, presets and component classes, and the Tailwind utilities they build on.

```ts
// vite.config.ts; npm install -D @skeletonlabs/skeleton tailwindcss @tailwindcss/node
import { svelteAppKit } from 'svelte-appkit/vite';
import { skeleton } from 'svelte-appkit/skeleton';
export default defineConfig({ plugins: [svelteAppKit({ style: skeleton({ theme: 'cerberus' }) })] });
```

```svelte
<box class="card preset-tonal p-4 gap-2">
	<text class="h4">Hello</text>
	<button class="btn preset-filled-primary-500" onclick={save}>Save</button>
</box>
```

- The build runs the real Tailwind compiler on the classes your app uses and keeps a table of their
  values. Only the table and a small evaluator ship in `app.js`: no Tailwind, no CSS.
- **Attributes win** over classes, and an element without a `class` keeps the system's look. Text
  takes `color`, size, weight and alignment from the boxes around it, as in CSS.
- **Works**: `flex`, `flex-row`/`flex-col`, `items-*`, `justify-*`, `gap-*`, `p*-*`, `grow`, fixed `w-*`/`h-*`,
  backgrounds, text colors, sizes and weights, borders, `rounded-*`, `opacity-*`, `btn*`, `card`, `chip`, `badge`,
  `input`, `h1`–`h6`, `preset-*`, and the `dark:`, `hover:` (a button's background) and `disabled:` variants.
- **Doesn't**: margins, `grid`, `absolute`, `space-*`, breakpoints (`md:`), shadows, transitions, fonts and line
  heights. The build warns about a class it doesn't know or can't
  draw (font family, line height and transitions are dropped quietly). `w-full` does nothing: a
  column's children already fill it, and in a row use `grow`.
- Skeleton's Svelte components (Tabs, Dialog, ...) need a DOM: only its classes work here.
- The same on macOS, iOS and Android, light and dark: the hosts follow the system's theme by themselves.
  Without a pointer, the `hover:` color shows while a button is pressed. The outer box's background
  continues behind a phone's status bar. Skeleton's sizes are made for a pointer: on phones, give
  buttons and inputs more padding (`btn py-3`).
- Android: handle `uiMode` in the activity's `configChanges`, as the demo does, or a theme change
  restarts the app.

**Another engine** is one line in `vite.config.ts`: `style` takes any object with a `load()` that returns
a module exporting `resolve(classes, element, state)`, which gives plain native values (`NativeStyle` in
`svelte-appkit/style`). The renderer and the native views don't know where they come from. Class names
do differ between engines, so keep them in a few components of your own.

Try it with `./run.sh --styled`, `ios/run.sh --styled` or `android/run.sh --styled` (`js/src/styled`).

## Layout of the repo

| Path                         | What                                                                                     |
| ---------------------------- | ---------------------------------------------------------------------------------------- |
| `packages/svelte-appkit/`    | The npm package: the custom renderer (`src/renderer.ts`), fetch/WebSocket/localStorage (`src/web.ts`), the WebSocket server (`src/server.ts`), Bonjour discovery (`src/discovery.ts`), native modules (`src/modules.ts`) and Google sign-in (`src/google.ts`), element types, `mount`, the Vite plugin (`vite.js`), and the Skeleton styling engine (`skeleton/`, its contract in `src/style.d.ts`) |
| `js/`                        | The demo app (`src/App.svelte`) and the self-test (`src/selftest.ts`); the styled demo and its self-test (`src/styled/`) |
| `Sources/SvelteNativeCore/`  | Shared Swift: JavaScriptCore runtime, the op protocol (`NativeTree`), networking, the self-test bridge |
| `Sources/SvelteGoogleSignIn/`| Optional: the google native module (`GoogleSignInModule`)                                 |
| `Sources/SvelteAppKit/`      | macOS library: `SvelteHost`, AppKit views (`AppKitTree.swift`, `Paint.swift`), test driver              |
| `Sources/SvelteUIKit/`       | iOS library: `SvelteHost`, UIKit views (`UIKitTree.swift`, `Paint.swift`), test driver                  |
| `Sources/SvelteAppKitDemo/`  | The macOS demo app                                                                       |
| `ios/`                       | The iOS demo app; `project.yml` for XcodeGen                                             |
| `android/svelte-appkit/`     | Android library (Kotlin): `SvelteHost`, QuickJS runtime (`JSRuntime.kt`), Android views (`AndroidTree.kt`, `Paint.kt`), networking (`WebHost.kt`), test driver |
| `android/svelte-appkit-google/` | Optional Android library: the google native module (Credential Manager)             |
| `android/app/`               | The Android demo app                                                                     |
| `tools/test-server.mjs`      | HTTP + WebSocket server for the self-test (no dependencies), with a stand-in for Google's OAuth endpoints |

To run on a real iPhone: `cd ios && xcodegen generate`, open `SvelteUIKitDemo.xcodeproj`, pick your team under
Signing, change the bundle identifier (`dev.svelte-appkit.demo`) to one of yours, and run.

## How it works

```
App.svelte ──► renderer.ts ──batch of ops──► NativeTree.swift ──► NSStackView / NSTextField / NSButton
   ▲               (tree of plain JS objects)        (one view per node id)        │
   └──────────────── __dispatch(id, "click" | "input" | "submit", payload) ◄───────┘
```

- **`packages/svelte-appkit/src/renderer.ts`** implements Svelte's `Renderer`. Svelte asks it about the tree synchronously
  (`getParent`, `getNextSibling`, ...), so the tree lives in JS as plain objects. Changes made during a tick
  are sent to Swift in one call, `__native.apply(ops)`, at the next microtask. Native views are created lazily.
  Nodes that are removed and not re-inserted in the same tick are released.
- **`Sources/SvelteNativeCore/JSRuntime.swift`** creates the `JSContext` and installs the browser-like globals
  Svelte needs: `console`, `setTimeout`/`setInterval`, `queueMicrotask`, `performance.now`. JavaScriptCore
  drains its microtasks whenever a call from Swift returns, so Svelte's effects run right after each event or timer.
- **`packages/svelte-appkit/src/web.ts`** gives the app `fetch` (with `Headers` and `Response`), `WebSocket` and `localStorage`.
  Neither JavaScriptCore nor QuickJS has them, so each host provides a few string-only primitives
  (`__native.http`, `wsOpen`/`wsSend`/`wsClose`, `storage`) and calls back `__httpDone` and `__wsEvent`.
  The browser-like part is written once in JS. On Apple the hosts use `URLSession` for HTTP,
  `UserDefaults`, and a small RFC 6455 client over Network.framework for WebSockets
  (`SvelteNativeCore/WebHost.swift`, `SocketClient.swift`): URLSession's WebSocket drops the close
  frame on macOS 26, and Network.framework's own sends an `Upgrade` header Elysia refuses. On Android:
  OkHttp and `SharedPreferences` (`WebHost.kt`).
- **`NativeTree`** (`Sources/SvelteNativeCore/NativeOps.swift`) is what each platform implements: `create`,
  `setAttribute`, `setText`, `setChildren`, `release`. `AppKitTree` and `UIKitTree` map node ids to views.
- **`js/src/selftest.ts`** is the self-test, shared by every platform: it clicks through the demo,
  checks the native view tree after each step and saves a snapshot per step. It reaches the native side
  through one call, `__native.test(command, arg)`. Each platform answers it with a small driver that
  presses its real controls: `AppKitTestDriver`, `UIKitTestDriver` (through `SelfTestScript` in the
  Swift core) and `SelfTest.kt`. A network step checks `fetch`, `WebSocket` and `localStorage` against
  `tools/test-server.mjs`, which the run scripts start (Android reaches it through `adb reverse`).
  A server step starts a `WebSocketServer` and connects to it from the app's own `WebSocket`, and a
  discovery step finds it over Bonjour and connects to the address it found. A modules step calls
  a test module (`selftest`: echo, events, errors) and signs in with Google: on Apple against the
  test server's stand-in for Google's endpoints (it checks PKCE and the nonce); on Android it checks
  that Credential Manager's sheet opens and that cancelling settles the call.
- **Android** (`android/svelte-appkit/src/main/java/dev/svelteappkit/`): `JSRuntime.kt` runs the same bundle in QuickJS
  ([quickjs-wrapper](https://github.com/HarlonWang/quickjs-wrapper), prebuilt). Op batches and events
  cross the bridge as JSON, and the timers live in JS, with Kotlin scheduling the wake-ups.
  `AndroidTree.kt` maps node ids to views: `box` is a `LinearLayout` (`grow` is the child's layout weight,
  `gap` an empty divider), `scroll` a `ScrollView`, `slider` a `SeekBar`, `toggle` a `Switch`.
  Sizes are dp and text sizes sp.
- **`svelte-appkit/vite`** (`packages/svelte-appkit/vite.js`) builds one IIFE script, `js/dist/app.js`
  for the demo. It resolves Svelte with the `svelte-custom-renderer` condition and points
  `experimental.customRenderer` at `renderer.ts`.

## Elements

| Element  | macOS / iOS view                 | Attributes / events                                                                                          |
| -------- | ---------------- | ------------------------------------------------------------------------------------------------------------ |
| `box`    | `NSStackView` / `UIStackView`    | `direction` (`column`\|`row`), `gap`, `padding`, `align` (`start`\|`center`\|`end`\|`fill`), `background`, `radius` |
| `scroll` | `NSScrollView` / `UIScrollView` / `ScrollView` around a column (`direction="row"`: a row, scrolling horizontally) | `direction`, `stick` (`end`: starts at the end and follows growing content, for a chat log), `gap`, `padding`, `align`, `background`, `radius`. Has no size of its own: give it `grow` or `height` |
| `text`   | `NSTextField` label / `UILabel`  | `size`, `weight`, `color` (`#hex`, `secondary`, `accent`, `label`), `lines` (at most that many, then an ellipsis); its text is all the text inside it |
| `button` | `NSButton` / `UIButton`          | `disabled`; `onclick`                                                                                        |
| `input`  | `NSTextField` / `UITextField`    | `value`, `placeholder`, `type` (`password` hides the text; `email` gets the email keyboard on iOS/Android); `oninput` (`e.currentTarget.value`), `onsubmit` (Return) |
| `slider` | `NSSlider` / `UISlider`          | `value`, `min` (0), `max` (100), `step` (values snap to it), `disabled`; `oninput` while dragging, `onchange` on release (`e.currentTarget.value`) |
| `select` | `NSPopUpButton` / `UIButton` with a `UIMenu` / `Spinner` | `options` (array of strings), `value` (default: the first option), `disabled`; `onchange` (`e.currentTarget.value`) |
| `textarea` | `NSScrollView` over `NSTextView` / `UITextView` / multi-line `EditText` | `value`, `placeholder`, `rows` (height in lines, default 3; it scrolls past that), `disabled`; `oninput` (`e.currentTarget.value`). Return adds a line |
| `webview` | `WKWebView` / `android.webkit.WebView` | `src` (a URL), `html` (a page; put `baseUrl` before it), `name`; `onload`, `onerror` (`message`), `onmessage` (`e.currentTarget.data`). Give it `grow` or `height` |
| `toggle` | `NSSwitch` / `UISwitch`          | `checked`, `disabled`; `onchange` (`e.currentTarget.checked`). Put a `text` next to it as its label |
| `img`    | layer-backed `NSView` / `UIImageView` | `src` (`data:`, `http(s)://`, `file://`), `alt`, `fit` (`contain`\|`cover`\|`fill`), `radius`, `tint` (a color: the image's opaque pixels are drawn in it; for the icon set, `iconSrc('menu')` from `svelte-appkit/icons`, 74 Lucide icons); `onload` (`naturalWidth`/`naturalHeight` on `currentTarget`), `onerror` |
| `box` + `sortable` | `NSStackView` / `UIStackView` / `LinearLayout` | `sortable`; `onreorder` (`e.currentTarget.from`, `.to`): press and hold a child, drag it along the axis, drop it. The view only shows the drag; reorder your own list (`arrayMove`, `dropIndex` in `svelte-appkit/sortable`) and Svelte moves the views. **Never compiled or run** (written without Swift/Kotlin toolchains); try it on a device before relying on it |
| `overlay` | a view above the window's content, over a scrim | A popup menu, side drawer, sheet or dialog: mount it with `{#if open}`, unmount to close. `edge` (`left`\|`right` drawers: full height, `width` wide; `top`\|`bottom`; `top-left`\|`top-right` popup menus at `x`, `y`; `center`), `scrim` (color, or `none`), plus a box's `direction`, `gap`, `padding`, `align`, `background`, `radius`, `width`, `height`; `onclose` (the scrim was tapped). Its place in the tree doesn't matter. **Never compiled or run** (written without Swift/Kotlin toolchains): check CI and a device |
| any      |                                  | `grow` (take the free space along the parent's axis), `width`, `height`, `maxwidth` (a child of a column: at most this wide, centered when the column is wider)                                    |

The root fills the window (or the screen's safe area), so `grow` on the outer box, and then on a `scroll`
inside it, gives the list all the remaining height. Bare text inside a `box` becomes a label. Whitespace between elements is ignored. Unknown tags render as
`box`, with a warning.

## Limits (by design of Svelte's custom renderers, or not done yet)

- No CSS: `style` is ignored, and so is `class` without a styling engine (see "Styling with Skeleton").
  Layout uses the attributes above.
- Not allowed by Svelte with a custom renderer: `bind:` on elements (use `value` + `oninput`),
  transitions and animations, `{@html}`, `<svelte:window>`/`<svelte:head>`, and the legacy `on:` directive.
- No hot reload, lists are not virtualized, no accessibility work yet.
- `URL` and `URLSearchParams` are provided where the engine has none (QuickJS), following the URL
  standard for the common cases; no IDNA/punycode.
- `fetch` takes string, `ArrayBuffer` and typed-array bodies and has `arrayBuffer()` and `bytes()` on the
  response (binary data crosses the bridge as base64); `WebSocket` carries text only. No `Blob`, `FormData`
  or binary socket messages. `fetch` takes an `AbortSignal`, but the request still runs to its end natively (its answer is dropped). Enough for a JSON API and a chat socket. No cookies either:
  responses' `Set-Cookie` is ignored on every platform, so send tokens yourself (`Authorization`). Plain `http://` and
  `ws://` need the app's permission: on iOS `NSAllowsLocalNetworking` (local addresses), on Android
  `res/xml/network_security_config.xml` (the demo allows every address, to join servers it finds
  on the network).
- Bundled images: `import logo from './logo.png'` gives a `data:` URL (the Vite setup inlines every asset;
  add `svelte-appkit/assets` to `types` in tsconfig.json for the typings), so `<img src={logo} />` needs no
  network or file access. They grow the bundle by a third (base64), so keep them small.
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

1. More styles: margins, shadows, per-side borders.
2. Hot reload: watch `js/dist/app.js`, then re-create the `JSContext` and root view.
3. Windows: WinUI 3 in C#, with a JavaScript engine such as Jint or ClearScript.

## Related projects

- [Native Shell (nsh)](https://github.com/longbridge/nsh): a Rust UI framework with native views on iOS,
  Android, macOS, Windows, Linux and the web. [NativeSvelte](https://github.com/fractalmandala/nativesvelte)
  adapts it to Svelte.
- [gpuix-svelte](https://github.com/khromov/gpuix-svelte): Svelte on GPUI (Zed's UI toolkit), desktop only.
- [Nativium](https://github.com/firatciftci/nativium): HTML and CSS rendered natively on iOS and Android.
- [Svelte Native](https://github.com/halfnelson/svelte-native): Svelte on NativeScript.

## Contributing and license

See [CONTRIBUTING.md](CONTRIBUTING.md). MIT licensed, see [LICENSE](LICENSE).
