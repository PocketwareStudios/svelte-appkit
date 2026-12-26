// The self-test, shared by every platform: clicks through App.svelte with the host's real controls,
// checks the native view tree after each step, saves a snapshot per step and ends with PASS or FAIL.
//
// A host starts it by calling `__runSelfTest()` after the bundle has run. It drives the native side
// through one synchronous call, `__native.test(command, arg)`, which each platform implements with
// its own driver (AppKitTestDriver, UIKitTestDriver, SelfTest.kt):
//
//   click(title) type(text) submit() flipToggle() scrollToEnd() scrollRowToEnd() slide(value) release() pick(option)  → boolean
//   focus(placeholder) → boolean: type/submit/inputValue act on that input ('' = the first one)
//   inputValue() → string | null      tree() → the native view tree as text (`<kind> [x,y w×h] ...`)
//   visible(text) → is a label containing text entirely on screen, not clipped by a scroll view?
//   scrollMetrics() → '{"visible":…,"content":…}' | ''   (the first scroll, in points/dp)
//   snapshot(name) → saves <name>.png         finish(log) → writes tree.txt and ends the test run
//
// After the UI steps, a network step checks fetch, WebSocket and localStorage (js/src/web.ts)
// against tools/test-server.mjs, whose address the host passes: `__runSelfTest({ server })`.
// A server step then runs svelte-appkit/server's WebSocketServer and connects to it from the app,
// and a discovery step finds that server over Bonjour (svelte-appkit/discovery). A modules step
// calls the host's `selftest` native module (svelte-appkit/modules) and, where the host registered
// it, signs in with svelte-appkit/google against the test server's stand-in for Google.

import { WebSocketServer, type ServerSocket } from 'svelte-appkit/server';
import { ServiceBrowser, type FoundService } from 'svelte-appkit/discovery';
import { callNative, hasNativeModule, NativeModuleError, onNativeEvent } from 'svelte-appkit/modules';
import { postToWebView } from 'svelte-appkit/webview';
import { cancelGoogleSignIn, googleSignInAvailable, signInWithGoogle } from 'svelte-appkit/google';

type Command =
	| 'click' | 'focus' | 'type' | 'submit' | 'inputValue' | 'tree' | 'snapshot' | 'visible' | 'scrollMetrics'
	| 'scrollToEnd' | 'scrollRowToEnd' | 'flipToggle' | 'slide' | 'release' | 'pick' | 'finish';

declare global {
	var __runSelfTest: (options?: { server?: string; platform?: 'apple' | 'android' }) => void;
}

/** Time for the renderer's flush and the native layout pass before checking. */
const SETTLE_MS = 300;
const STEP_MS = 700;

const failures: string[] = [];
let log = '';

function test<T = boolean>(command: Command, arg?: string | number): T {
	const run = globalThis.__native?.test;
	if (!run) throw new Error('this host has no self-test driver (__native.test)');
	return run(command, arg ?? '') as T;
}

function ok(success: unknown, message: string) {
	if (!success) failures.push(message);
}

/** Polls the native tree (up to 5 s) until it contains `fragment`: for what happens in another engine. */
async function waitForTree(fragment: string) {
	for (let i = 0; i < 25 && !test<string>('tree').includes(fragment); i++) await sleep(200);
}

const sleep = (ms: number) => new Promise<void>((resolve) => setTimeout(resolve, ms));

/**
 * One native interaction, then a turn of the event loop, as between two real taps: Svelte and the
 * renderer flush before the next one. (Without it, "type, then Add" in one call would batch both,
 * and Svelte would see the input's value go from '' to '' and send nothing.)
 */
async function act(command: Command, arg: string | number | undefined, failure: string) {
	ok(test(command, arg), failure);
	await sleep(30);
}

const click = (title: string) => act('click', title, `no button "${title}"`);

const steps: [name: string, action: () => Promise<void> | void, check: (step: Check) => void][] = [
	['1-initial', () => {}, (c) => {
		c.expect('"Count: 0"'); c.expect('"Nothing to do."'); c.absent('Positive');
		// The logo: decoded natively, then Svelte's onload handler wrote its size in the footer.
		c.expect('<img> '); c.expect('loaded 64×64'); c.expect('· logo 64×64"');
		c.expect('<toggle> '); c.expect('] checked');
		c.expect('<slider> '); c.expect('] value 15'); c.expect('"Text size 15"');
		// type="password": a secure native field (bullets), still bound to Svelte state.
		c.expect('"••••" password'); c.expect('"4 digits"'); c.absent('"2468"');
	}],
	['2-plus-twice', async () => { await click('+'); await click('+'); }, (c) => {
		c.expect('"Count: 2"'); c.expect('"Positive"');
	}],
	['3-two-todos', async () => {
		await act('type', 'Buy milk', 'type'); await click('Add');
		await act('type', 'Call the choir', 'type'); await act('submit', undefined, 'submit');
	}, (c) => {
		c.expect('"Buy milk"'); c.expect('"Call the choir"'); c.absent('Nothing to do.');
		c.expect('"2 to-do(s)');
		c.ok(test<string | null>('inputValue') === '', 'input not cleared');
	}],
	['4-removed-first', () => click('Remove'), (c) => {
		c.absent('"Buy milk"'); c.expect('"Call the choir"'); c.expect('"1 to-do(s)');
	}],
	['5-minus-three', async () => { await click('−'); await click('−'); await click('−'); }, (c) => {
		c.expect('"Count: -1"'); c.expect('"Negative"');
	}],
	['6-twenty-more', () => click('Add 20'), (c) => {
		c.expect('"Item 20"'); c.expect('"21 to-do(s)');
		const json = test<string>('scrollMetrics');
		if (json) {
			const m = JSON.parse(json) as { visible: number; content: number };
			c.ok(m.content > m.visible + 1, `list doesn't overflow its scroll view (${json})`);
			c.ok(m.visible > 40, `scroll view has no room (${json})`);
		} else {
			c.ok(false, 'no scroll view');
		}
		// The footer sits below the scroll view and stays on screen; the end of the list doesn't.
		c.ok(test('visible', '21 to-do(s)'), 'footer pushed off screen');
		c.ok(test('visible', 'Call the choir'), 'first item hidden');
		c.ok(!test('visible', 'Item 20'), 'last item visible before scrolling');
	}],
	['7-scrolled-to-end', () => act('scrollToEnd', undefined, 'no scroll view'), (c) => {
		c.ok(test('visible', 'Item 20'), 'last item not visible after scrolling');
		c.ok(!test('visible', 'Call the choir'), 'first item still visible after scrolling');
		c.ok(test('visible', '21 to-do(s)'), 'footer pushed off screen');
	}],
	// Native switch → onchange → Svelte state → {#if} removes the counter's views.
	['8-counter-hidden', () => act('flipToggle', undefined, 'no toggle'), (c) => {
		c.expect('] unchecked'); c.absent('Count:'); c.absent('"Negative"');
	}],
	// Recreated from Svelte state: the count survived while hidden.
	['9-counter-shown', () => act('flipToggle', undefined, 'no toggle'), (c) => {
		c.expect('] checked'); c.expect('"Count: -1"'); c.expect('"Negative"');
	}],
	// Snapped to step 1 natively; oninput ran, onchange not yet (hence the "…").
	['10-slider-dragged', () => act('slide', 21.6, 'no slider'), (c) => {
		c.expect('] value 22'); c.expect('"Text size 22 …"');
	}],
	['11-slider-released', () => act('release', undefined, 'no slider'), (c) => {
		c.expect('] value 22'); c.expect('"Text size 22"');
	}],
	// Typing in the secure field reaches Svelte like any input; the native field still hides it.
	['12-lock-code-typed', async () => {
		await act('focus', 'Code', 'no input with placeholder "Code"');
		await act('type', '13579', 'type');
		await act('focus', '', 'no input');
	}, (c) => {
		c.expect('"•••••" password'); c.expect('"5 digits"'); c.absent('13579');
	}],
	// The native pop-up shows the first option; picking one reaches Svelte (onchange) and back.
	['13-select-picked', async () => {
		await act('pick', 'Oldest', 'no select with an "Oldest" option');
	}, (c) => {
		c.expect('<select>'); c.expect('"Oldest"'); c.expect('"Sorted: Oldest"');
	}],
	// A `scroll stick="end"` log: the newest line is on screen, the first has scrolled out.
	['14-log-follows-end', async () => { for (let i = 0; i < 10; i++) await click('Log line'); }, (c) => {
		c.expect('"Line 10"');
		c.ok(test('visible', 'Line 10'), 'newest log line not visible');
		c.ok(!test('visible', 'Line 2'), 'log did not scroll to its end (Line 2 still visible)');
	}],
	// A horizontal scroll: the first chip is on screen and the last is clipped, until it scrolls to its end.
	['15-chips-start', async () => {}, (c) => {
		c.ok(test('visible', 'Chip 1'), 'first chip not visible');
		c.ok(!test('visible', 'Chip 16'), 'last chip visible before scrolling: the row is not scrolling');
	}],
	['16-chips-end', () => act('scrollRowToEnd', undefined, 'no horizontal scroll'), (c) => {
		c.ok(test('visible', 'Chip 16'), 'last chip not visible after scrolling');
		c.ok(!test('visible', 'Chip 2'), 'second chip still visible after scrolling to the end');
	}],
	// A webview: its page posted 'ready', then answers what the app posts to it.
	// An overlay: a drawer over the window's content, listed after the app's own views, `width` wide, with working buttons.
	['17-drawer-open', () => click('Open drawer'), (c) => {
		c.expect('<overlay> '); c.expect('"Drawer open"'); c.expect('"Close drawer"');
		c.expect('loaded 96×96'); // the tinted icon decoded natively (it is the only 96×96 image)
		c.ok(/<overlay> \[\d+,\d+ 200×\d+\]/.test(test<string>('tree')), 'the drawer is not 200 wide');
		c.ok(test('visible', 'Drawer open'), 'drawer text not on screen');
	}],
	// A box with an `onclick` is tappable: the row holding the icon and "Drawer open".
	['17b-box-tapped', () => click('Drawer open'), (c) => c.expect('"Taps: 1"')],
	['18-drawer-closed', () => click('Close drawer'), (c) => {
		c.absent('<overlay>'); c.absent('Drawer open');
	}],
	['19-webview-ready', () => waitForTree('"Web: ready"'), (c) => c.expect('"Web: ready"')],
	['20-webview-answers', async () => {
		ok(postToWebView('probe', 'ping'), 'no webview named "probe"');
		await waitForTree('"Web: pong: ping"');
	}, (c) => c.expect('"Web: pong: ping"')]
];

interface Check {
	expect(fragment: string): void;
	absent(fragment: string): void;
	ok(success: unknown, message: string): void;
}

function capture(name: string, check: (c: Check) => void) {
	const tree = test<string>('tree');
	log += `── ${name}\n${tree}`;
	check({
		expect: (fragment) => ok(tree.includes(fragment), `${name}: missing ${fragment}`),
		absent: (fragment) => ok(!tree.includes(fragment), `${name}: unexpected ${fragment}`),
		ok: (success, message) => ok(success, `${name}: ${message}`)
	});
	test('snapshot', name);
}

/** Waits for `events` to settle on a socket: resolves with what happened, in order. */
function socketEvents(ws: WebSocket, onOpen: () => void, onMessage: (data: string, count: number) => void) {
	return new Promise<string[]>((resolve) => {
		const got: string[] = [];
		const timer = setTimeout(() => resolve([...got, 'timeout']), 5000);
		ws.onopen = () => (got.push('open'), onOpen());
		ws.onmessage = (e) => (got.push(String(e.data)), onMessage(String(e.data), got.length));
		ws.onerror = () => got.push('error');
		ws.onclose = (e) => {
			got.push(`close ${e.code}${e.reason ? ` ${e.reason}` : ''}`);
			clearTimeout(timer);
			resolve(got);
		};
	});
}

async function networkStep(server: string | undefined) {
	const lines: string[] = [];
	const check = (success: unknown, message: string) => {
		ok(success, `network: ${message}`);
		lines.push(`${success ? 'ok  ' : 'FAIL'} ${message}`);
	};

	const value = `v${Date.now()}`;
	localStorage.setItem('selftest', value);
	check(localStorage.getItem('selftest') === value, 'localStorage keeps a value');
	const keys = Array.from({ length: localStorage.length }, (_, i) => localStorage.key(i));
	check(keys.includes('selftest'), `localStorage lists its keys (${keys.join(', ')})`);
	localStorage.removeItem('selftest');
	check(localStorage.getItem('selftest') === null, 'localStorage removes a value');

	const link = new URL('../x?a=b c&d=é#h', 'https://u:p@E.com:8080/p/q');
	check(link.href === 'https://u:p@e.com:8080/x?a=b%20c&d=%C3%A9#h', `URL resolves a relative link (${link.href})`);
	link.searchParams.set('a', 'x y');
	check(link.search === '?a=x+y&d=%C3%A9' && link.searchParams.get('d') === 'é', `URLSearchParams edits the URL (${link.search})`);

	if (!server) {
		check(false, 'no test server: the host passes none (see tools/test-server.mjs)');
		return lines;
	}

	const hello = await fetch(`${server}/hello`);
	check(hello.ok && hello.status === 200, `GET status (${hello.status})`);
	check(hello.headers.get('x-test') === 'yes', `response headers (x-test: ${hello.headers.get('x-test')})`);
	check((await hello.json()).hello === 'world', 'JSON body');

	const sent = JSON.stringify({ text: 'Café ✓' });
	const echo = await fetch(`${server}/echo`, {
		method: 'POST',
		headers: { 'Content-Type': 'application/json', Authorization: 'Bearer t0k' },
		body: sent
	});
	const echoed = (await echo.json()) as { method: string; body: string; contentType: string; auth: string };
	check(echoed.method === 'POST' && echoed.body === sent, `POST body, UTF-8 (${echoed.body})`);
	check(echoed.contentType === 'application/json' && echoed.auth === 'Bearer t0k', 'request headers');

	// Binary bodies cross the string bridge as base64 when they aren't valid UTF-8.
	const bytes = new Uint8Array(await (await fetch(`${server}/bytes`)).arrayBuffer());
	check(bytes.length === 256 && bytes.every((b, i) => b === i), `binary response body (${bytes.length} bytes)`);
	const sentBytes = Uint8Array.from([0, 255, 254, 128, 65, 0xc3, 0x28, 10]);
	const echoedBytes = new Uint8Array(
		await (await fetch(`${server}/echo-bytes`, { method: 'POST', body: sentBytes })).arrayBuffer()
	);
	check(echoedBytes.join(',') === sentBytes.join(','), `binary request body round trip (${echoedBytes.join(',')})`);
	const textBytes = await (await fetch(`${server}/hello`)).bytes();
	check(textBytes.length === 17, `arrayBuffer/bytes of a text response (${textBytes.length} bytes)`);

	const missing = await fetch(`${server}/status/404`);
	check(!missing.ok && missing.status === 404, `404 resolves with ok false (${missing.status})`);

	const controller = new AbortController();
	const aborted = fetch(`${server}/hello`, { signal: controller.signal });
	controller.abort();
	try {
		await aborted;
		check(false, 'an aborted fetch should reject');
	} catch (error) {
		check((error as Error).name === 'AbortError', `an aborted fetch rejects with an AbortError (${(error as Error).name})`);
	}
	try {
		await fetch(`${server}/hello`, { signal: AbortSignal.abort() });
		check(false, 'a fetch with an aborted signal should reject');
	} catch (error) {
		check((error as Error).name === 'AbortError', 'an already aborted signal rejects at once');
	}

	try {
		await fetch('http://127.0.0.1:1/');
		check(false, 'unreachable host should reject');
	} catch (error) {
		check(error instanceof TypeError, `unreachable host rejects with a TypeError`);
	}

	const wsURL = `${server.replace(/^http/, 'ws')}/ws`;
	const ws = new WebSocket(wsURL);
	const served = await socketEvents(ws, () => ws.send('hi ✓'), (_, count) => count === 2 && ws.send('bye'));
	check(served.join(' | ') === 'open | echo: hi ✓ | close 4000 bye', `WebSocket echo, server closes (${served.join(' | ')})`);

	const ws2 = new WebSocket(wsURL);
	const closed = await socketEvents(ws2, () => ws2.close(1000, 'done'), () => {});
	check(closed[0] === 'open' && closed.at(-1)?.startsWith('close 1000'), `WebSocket client close (${closed.join(' | ')})`);
	const sentClose = ((await (await fetch(`${server}/last-close`)).json()) as { code: number | string }).code;
	check(sentClose === 1000, `WebSocket client sends its close frame (server got ${sentClose})`);

	const refused = new WebSocket('ws://127.0.0.1:1');
	const failed = await socketEvents(refused, () => {}, () => {});
	check(failed.join(' | ') === 'error | close 1006', `WebSocket to a closed port fails (${failed.join(' | ')})`);
	return lines;
}

/** Resolves with what `emitter` emitted for `event` next, or 'timeout'. */
function next<T = unknown[]>(emitter: { once(event: string, h: (...args: any[]) => void): unknown }, event: string) {
	return new Promise<T | 'timeout'>((resolve) => {
		const timer = setTimeout(() => resolve('timeout'), 5000);
		emitter.once(event, (...args: unknown[]) => (clearTimeout(timer), resolve(args as T)));
	});
}

/** Resolves once `ws` is open (now, or within 5 s): closing before that would abort the handshake. */
function opened(ws: WebSocket) {
	return new Promise<void>((resolve) => {
		if (ws.readyState === 1) return resolve();
		const timer = setTimeout(resolve, 5000);
		ws.addEventListener('open', () => (clearTimeout(timer), resolve()));
	});
}

async function serverStep() {
	const lines: string[] = [];
	const check = (success: unknown, message: string) => {
		ok(success, `server: ${message}`);
		lines.push(`${success ? 'ok  ' : 'FAIL'} ${message}`);
	};

	const wss = new WebSocketServer({ port: 0, maxPayload: 64 });
	const listening = await next(wss, 'listening');
	const address = wss.address();
	check(listening !== 'timeout' && address && address.port > 0, `listens on a free port (${JSON.stringify(address)})`);
	if (!address) return lines;
	const url = `ws://127.0.0.1:${address.port}`;

	// Echo, ping/pong, then the server closes with an app code.
	const connected = next<[ServerSocket]>(wss, 'connection');
	const ws = new WebSocket(url);
	const accepted = await connected;
	const socket = accepted === 'timeout' ? null : accepted[0];
	check(socket?.remoteAddress === '127.0.0.1', `accepts a client (${socket?.remoteAddress})`);
	if (!socket) return lines;
	const seen: string[] = [];
	socket.on('message', (data: string) => {
		seen.push(data);
		socket.send(`echo: ${data}`);
	});
	const client = socketEvents(ws, () => {}, (data) => {
		if (data === 'echo: hi ✓') socket.close(4004, 'not a member');
	});
	await opened(ws);
	const pong = next(socket, 'pong');
	socket.ping();
	check((await pong) !== 'timeout', 'ping gets a pong');
	ws.send('hi ✓');
	const got = await client;
	check(seen.join() === 'hi ✓', `receives a message (${seen.join()})`);
	check(got.join(' | ') === 'open | echo: hi ✓ | close 4004 not a member', `sends, closes with 4004 (${got.join(' | ')})`);
	check(!wss.clients.has(socket) && socket.readyState === 3, 'forgets the closed client');

	// The client closes.
	const second = next<[ServerSocket]>(wss, 'connection');
	const ws2 = new WebSocket(url);
	const socket2 = await second;
	if (socket2 !== 'timeout') {
		const closed = next<[number, string]>(socket2[0], 'close');
		await opened(ws2);
		ws2.close(1000, 'done');
		const result = await closed;
		check(result !== 'timeout' && result[0] === 1000 && result[1] === 'done', `sees the client close (${result})`);
	} else check(false, 'second client never connected');

	// Too big a message, then terminate, then stop.
	const third = next<[ServerSocket]>(wss, 'connection');
	const ws3 = new WebSocket(url);
	const socket3 = await third;
	if (socket3 !== 'timeout') {
		const events = socketEvents(ws3, () => {}, () => {});
		const closed = next<[number]>(socket3[0], 'close');
		await opened(ws3);
		ws3.send('x'.repeat(200));
		const result = await closed;
		const seenByClient = await events;
		check(result !== 'timeout' && wss.clients.size === 0, `drops a message over maxPayload (server ${result}, client ${seenByClient.at(-1)})`);
	} else check(false, 'third client never connected');

	const fourth = next<[ServerSocket]>(wss, 'connection');
	const ws4 = new WebSocket(url);
	const socket4 = await fourth;
	if (socket4 !== 'timeout') {
		const events = socketEvents(ws4, () => {}, () => {});
		await opened(ws4);
		const stopped = next(wss, 'close');
		wss.close();
		check((await stopped) !== 'timeout' && wss.address() === null, 'stops');
		const end = (await events).at(-1) ?? '';
		check(end === 'close 1001 server stopped', `stopping closes its clients (${end})`);
	} else check(false, 'fourth client never connected');

	// A message then an immediate close (a relay refusing a client): the close frame must not be lost.
	{
		const quick = new WebSocketServer({ port: 0 });
		await next(quick, 'listening');
		quick.on('connection', (sk: ServerSocket) =>
			sk.once('message', () => {
				sk.send('refused');
				sk.close(4004, 'not a member');
			})
		);
		const results: string[] = [];
		for (let i = 0; i < 10; i++) {
			const q = new WebSocket(`ws://127.0.0.1:${quick.address()!.port}`);
			results.push((await socketEvents(q, () => q.send('auth'), () => {})).join(' | '));
		}
		const good = results.filter((r) => r === 'open | refused | close 4004 not a member').length;
		check(good === 10, `a message then an immediate close, 10 times (${good}/10: ${[...new Set(results)].join(' ; ')})`);
		quick.close();
	}

	// The client closes, many times: the server must see its code each time, not 1006.
	{
		const many = new WebSocketServer({ port: 0 });
		await next(many, 'listening');
		const results: string[] = [];
		for (let i = 0; i < 100; i++) {
			const connection = next<[ServerSocket]>(many, 'connection');
			const c = new WebSocket(`ws://127.0.0.1:${many.address()!.port}`);
			const accepted = await connection;
			if (accepted === 'timeout') {
				results.push('never connected');
				break;
			}
			const closed = next<[number, string]>(accepted[0], 'close');
			await opened(c);
			c.close(1000, 'done');
			results.push(String(await closed));
		}
		const good = results.filter((r) => r === '1000,done').length;
		check(good === 100, `sees the client close, 100 times (${good}/100: ${[...new Set(results)].join(' ; ')})`);
		many.close();
	}

	const again = new WebSocketServer({ port: address.port });
	const relistened = await next(again, 'listening');
	check(relistened !== 'timeout', 'listens again on the port it freed');

	// A port that is taken: a recognisable error, then close.
	const taken = new WebSocketServer({ port: address.port });
	const gone = next(taken, 'close');
	const refused = await next<[Error & { code?: string }]>(taken, 'error');
	check(refused !== 'timeout' && refused[0].code === 'EADDRINUSE', `says when the port is taken (${refused === 'timeout' ? refused : refused[0].message})`);
	check((await gone) !== 'timeout', 'a server that could not listen closes');
	again.close();
	return lines;
}

/** Resolves when `browser` reports `event` for a service named `name`, or with 'timeout'. */
function seen<T>(browser: ServiceBrowser, event: 'found' | 'lost', name: string, ms = 10000) {
	return new Promise<T | 'timeout'>((resolve) => {
		const listener = (arg: FoundService | string) => {
			if ((typeof arg === 'string' ? arg : arg.name) !== name) return;
			clearTimeout(timer);
			browser.off(event, listener);
			resolve(arg as T);
		};
		const timer = setTimeout(() => (browser.off(event, listener), resolve('timeout')), ms);
		browser.on(event, listener);
	});
}

async function discoveryStep() {
	const lines: string[] = [];
	const check = (success: unknown, message: string) => {
		ok(success, `discovery: ${message}`);
		lines.push(`${success ? 'ok  ' : 'FAIL'} ${message}`);
	};
	const type = '_sappkit-test._tcp';
	const name = `selftest-${Math.random().toString(36).slice(2, 8)}`;
	const browser = new ServiceBrowser(type);
	const errors: string[] = [];
	browser.on('error', (e: Error) => errors.push(e.message));
	const found = seen<FoundService>(browser, 'found', name);
	const wss = new WebSocketServer({ port: 0, bonjour: { type, name } });
	await next(wss, 'listening');
	const service = await found;
	check(service !== 'timeout' && service.port === wss.address()?.port, `finds the advertised server (${service === 'timeout' ? `timeout${errors.length ? `: ${errors.join('; ')}` : ''}` : `${service.host}:${service.port}`})`);
	if (service !== 'timeout') {
		const connected = next(wss, 'connection');
		const ws = new WebSocket(`ws://${service.host}:${service.port}`);
		const events = socketEvents(ws, () => {}, () => {});
		check((await connected) !== 'timeout', `connects to the address it found`);
		const lost = seen<string>(browser, 'lost', name);
		wss.close();
		await events;
		check((await lost) !== 'timeout', 'sees the server go away');
	} else wss.close();
	browser.stop();
	return lines;
}

const failure = (promise: Promise<unknown>) =>
	promise.then(
		() => 'resolved',
		(e) => (e instanceof NativeModuleError ? e.code : `not a NativeModuleError: ${e}`)
	);

/** Deep equality of JSON values, whatever the order of object keys. */
function sameJSON(a: unknown, b: unknown): boolean {
	const sorted = (v: unknown): unknown =>
		Array.isArray(v) ? v.map(sorted)
		: v && typeof v === 'object' ? Object.fromEntries(Object.entries(v).sort(([x], [y]) => (x < y ? -1 : 1)).map(([k, x]) => [k, sorted(x)]))
		: v;
	return JSON.stringify(sorted(a)) === JSON.stringify(sorted(b));
}

/** Decodes base64url text (ASCII payloads only): neither JavaScriptCore nor QuickJS has atob. */
function base64url(text: string) {
	const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
	let bits = 0, value = 0, out = '';
	for (const char of text) {
		value = (value << 6) | alphabet.indexOf(char);
		bits += 6;
		if (bits >= 8) {
			bits -= 8;
			out += String.fromCharCode((value >> bits) & 0xff);
		}
	}
	return out;
}

async function modulesStep(server: string | undefined, platform: string | undefined) {
	const lines: string[] = [];
	const check = (success: unknown, message: string) => {
		ok(success, `modules: ${message}`);
		lines.push(`${success ? 'ok  ' : 'FAIL'} ${message}`);
	};
	check(hasNativeModule('screen'), 'the host lists the built-in screen module');
	check((await failure(callNative('screen', 'missing'))) === 'unknown-method', 'the screen module rejects an unknown method');
	await callNative('screen', 'keepAwake', true);
	await callNative('screen', 'keepAwake', false);
	check(true, 'screen keepAwake on and off');
	const copied = `appkit-${Date.now()}`;
	await callNative('screen', 'copyText', copied);
	check((await callNative('screen', 'readText')) === copied, 'copyText then readText returns the same text');
	check((await failure(callNative('screen', 'shareText', ''))) === 'bad-text', 'shareText refuses an empty string');
	check(hasNativeModule('selftest'), 'the host lists the selftest module');
	const value = { text: 'héllo', n: 4.5, list: [1, null, true], nested: { ok: 'yes' } };
	const echoed = await callNative('selftest', 'echo', value);
	check(sameJSON(echoed, value), `a JSON value goes there and back (${JSON.stringify(echoed)})`);
	const payloads: unknown[] = [];
	const off = onNativeEvent('selftest', 'ping', (p) => payloads.push(p));
	await callNative('selftest', 'emit', 'ping', { n: 1 });
	off();
	await callNative('selftest', 'emit', 'ping', { n: 2 });
	check(JSON.stringify(payloads) === '[{"n":1}]', `an event reaches its listener, and stops after off() (${JSON.stringify(payloads)})`);
	check((await failure(callNative('selftest', 'fail', 'nope'))) === 'nope', 'a rejection carries its code');
	check((await failure(callNative('selftest', 'missing'))) === 'unknown-method', 'an unknown method rejects (unknown-method)');
	check((await failure(callNative('no-such-module', 'x'))) === 'unknown-module', 'an unknown module rejects (unknown-module)');

	if (!googleSignInAvailable()) {
		lines.push('skip google sign-in: no google module on this host');
		return lines;
	}
	if (platform === 'android') {
		// Credential Manager talks to Google Play services, not to our test server. With no Google
		// account on the device it opens Google's own "add an account" screens, which a test can't
		// drive: check the call either fails with a code right away (no Play services: unavailable,
		// no-account; offline: network) or stays open until cancelGoogleSignIn() rejects it with
		// 'cancelled'.
		const outcome = failure(signInWithGoogle({ nonce: 'n' }));
		const early = await Promise.race([outcome, sleep(5000).then(() => 'open')]);
		let final = early;
		if (early === 'open') {
			await cancelGoogleSignIn();
			final = await Promise.race([outcome, sleep(5000).then(() => 'timeout')]);
		}
		check(['no-account', 'unavailable', 'network', 'google', 'cancelled'].includes(final), `google: Credential Manager ${early === 'open' ? 'opens its sheet, and cancel closes the call' : 'answers'} (${final})`);
		check((await failure(callNative('google', 'nope'))) === 'unknown-method', 'google: an unknown method rejects');
		return lines;
	}
	if (!server) {
		lines.push('skip google sign-in: no test server');
		return lines;
	}
	const nonce = `n-${Math.random().toString(36).slice(2)}`;
	try {
		const result = await signInWithGoogle({ ephemeral: true, nonce, scopes: ['openid', 'email'] });
		const claims = JSON.parse(base64url(result.idToken.split('.')[1]));
		check(result.user.email === 'selftest@example.test' && result.user.id === '1234567890' && result.user.emailVerified === true,
			`google: signs in through the sheet, PKCE checked (${result.user.email})`);
		check(claims.nonce === nonce && result.accessToken === 'test-access-token' && result.scope === 'openid email',
			'google: the nonce, scopes and access token come through');
	} catch (e) {
		check(false, `google: sign-in failed: ${e instanceof NativeModuleError ? `${e.code}: ${e.message}` : e}`);
	}
	check((await failure(signInWithGoogle({ ephemeral: true, loginHint: 'deny' }))) === 'cancelled', 'google: a refused consent rejects (cancelled)');
	return lines;
}

globalThis.__runSelfTest = async (options = {}) => {
	try {
		await sleep(1000); // the first frame, and the logo's decode
		for (const [name, action, check] of steps) {
			await action();
			await sleep(SETTLE_MS);
			capture(name, check);
			await sleep(STEP_MS - SETTLE_MS);
		}
	} catch (error) {
		failures.push(`self-test crashed: ${error}`);
	}
	console.log('self-test: network step');
	try {
		log += `── network (${options.server ?? 'no server'})\n${(await networkStep(options.server)).join('\n')}\n`;
	} catch (error) {
		failures.push(`network step crashed: ${error}`);
	}
	console.log('self-test: server step');
	try {
		log += `── server\n${(await serverStep()).join('\n')}\n`;
	} catch (error) {
		failures.push(`server step crashed: ${error}`);
	}
	console.log('self-test: discovery step');
	try {
		log += `── discovery\n${(await discoveryStep()).join('\n')}\n`;
	} catch (error) {
		failures.push(`discovery step crashed: ${error}`);
	}
	console.log('self-test: modules step');
	try {
		log += `── modules\n${(await modulesStep(options.server, options.platform)).join('\n')}\n`;
	} catch (error) {
		failures.push(`modules step crashed: ${error}`);
	}
	console.log('self-test: finishing');
	log += failures.length ? `\nFAIL\n${failures.map((f) => `- ${f}`).join('\n')}\n` : '\nPASS\n';
	test('finish', log);
};

export {};
