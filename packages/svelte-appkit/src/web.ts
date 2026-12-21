// Browser networking and storage (and URL / URLSearchParams, from url.ts), on top of a few host primitives: `fetch` (+ Headers, Response),
// `WebSocket` and `localStorage`. Shared by every platform, so they all behave the same; each host
// only moves strings (JSRuntime.swift: URLSession + UserDefaults, JSRuntime.kt: OkHttp +
// SharedPreferences).
//
// Host → JS, called when something arrives:
//   __httpDone(id, status, headersJSON, body, error, encoding)   error is '' on success; encoding '' or 'base64'
//   __wsEvent(id, type, data, code)                     type: open | message | error | close
//
// Binary bodies: a request body may be an ArrayBuffer or a typed array, and a response has
// `arrayBuffer()` and `bytes()`. Only strings cross the bridge, so the host sends a body that isn't
// valid UTF-8 as base64 (`encoding` 'base64'), and takes a base64 request body the same way.
//
// Limits: no Blob or FormData, no binary WebSocket messages.
// `fetch` takes an AbortSignal: aborting rejects the promise at once, but the host's request still
// runs to its end (its answer is dropped). Enough for a JSON API and a chat socket.

import { base64Decode, base64Encode, utf8Decode, utf8Encode } from './bytes';
import { URL as NativeURL, URLSearchParams as NativeURLSearchParams } from './url';

export interface HostWeb {
	/** `bodyEncoding`: '' (the body is the UTF-8 text) or 'base64'. */
	http(id: number, method: string, url: string, headers: string, body: string, bodyEncoding: string): void;
	wsOpen(id: number, url: string, protocols: string): void;
	wsSend(id: number, data: string): void;
	wsClose(id: number, code: number, reason: string): void;
	/** Synchronous. get → string | null, keys → JSON array of keys, set/remove/clear → null. */
	storage(op: 'get' | 'set' | 'remove' | 'clear' | 'keys', key: string, value: string): string | null;
}

declare global {
	var __httpDone: (id: number, status: number, headers: string, body: string, error: string, encoding?: string) => void;
	var __wsEvent: (id: number, type: string, data: string, code: number) => void;
}

function host(): HostWeb {
	const native = globalThis.__native as Partial<HostWeb> | undefined;
	if (!native?.http) throw new Error('this host has no networking (__native.http)');
	return native as HostWeb;
}

// ── fetch ────────────────────────────────────────────────────────────────

class NativeHeaders {
	#map = new Map<string, [name: string, value: string]>();

	constructor(init?: HeadersInit | NativeHeaders) {
		if (!init) return;
		const entries =
			init instanceof NativeHeaders ? [...init] : Array.isArray(init) ? init : Object.entries(init as Record<string, string>);
		for (const [name, value] of entries) this.append(name, value);
	}

	append(name: string, value: string) {
		const prev = this.#map.get(name.toLowerCase());
		this.#map.set(name.toLowerCase(), [name, prev ? `${prev[1]}, ${value}` : String(value)]);
	}
	set(name: string, value: string) {
		this.#map.set(name.toLowerCase(), [name, String(value)]);
	}
	get(name: string) {
		return this.#map.get(name.toLowerCase())?.[1] ?? null;
	}
	has(name: string) {
		return this.#map.has(name.toLowerCase());
	}
	delete(name: string) {
		this.#map.delete(name.toLowerCase());
	}
	forEach(fn: (value: string, name: string, headers: NativeHeaders) => void) {
		for (const [name, value] of this) fn(value, name, this);
	}
	*entries(): IterableIterator<[string, string]> {
		for (const [key, [, value]] of this.#map) yield [key, value];
	}
	*keys() {
		for (const [key] of this.entries()) yield key;
	}
	*values() {
		for (const [, value] of this.entries()) yield value;
	}
	[Symbol.iterator]() {
		return this.entries();
	}
	/** As sent: the names keep the case they were set with. */
	toJSON() {
		return Object.fromEntries(this.#map.values());
	}
}

class NativeResponse {
	readonly status: number;
	readonly statusText: string;
	readonly headers: NativeHeaders;
	readonly ok: boolean;
	readonly redirected = false;
	readonly type = 'basic';
	#text: string | null;
	#bytes: Uint8Array | null;
	bodyUsed = false;

	constructor(
		body: string | Uint8Array | ArrayBuffer | null = '',
		init: { status?: number; statusText?: string; headers?: HeadersInit } = {},
		readonly url = ''
	) {
		const bytes = body instanceof ArrayBuffer ? new Uint8Array(body) : body instanceof Uint8Array ? body : null;
		this.#bytes = bytes;
		this.#text = bytes ? null : ((body as string | null) ?? '');
		this.status = init.status ?? 200;
		this.statusText = init.statusText ?? '';
		this.ok = this.status >= 200 && this.status < 300;
		this.headers = new NativeHeaders(init.headers);
	}

	async text() {
		if (this.bodyUsed) throw new TypeError('body already read');
		this.bodyUsed = true;
		return this.#text ?? utf8Decode(this.#bytes!);
	}
	async json() {
		return JSON.parse(await this.text());
	}
	async bytes() {
		if (this.bodyUsed) throw new TypeError('body already read');
		this.bodyUsed = true;
		return this.#bytes ? this.#bytes.slice() : utf8Encode(this.#text!);
	}
	async arrayBuffer() {
		return (await this.bytes()).buffer as ArrayBuffer;
	}
	clone() {
		return new NativeResponse(this.#bytes ?? this.#text, { status: this.status, statusText: this.statusText, headers: [...this.headers] }, this.url);
	}
}

// ── AbortController ──────────────────────────────────────────────────────

/** What `fetch` rejects with when aborted (DOMException isn't in every engine). */
class AbortError extends Error {
	override name = 'AbortError';
	constructor(message = 'This operation was aborted') {
		super(message);
	}
}

class NativeAbortSignal {
	aborted = false;
	reason: unknown = undefined;
	onabort: ((event: { type: 'abort'; target: NativeAbortSignal }) => void) | null = null;
	#listeners = new Set<(event: { type: 'abort'; target: NativeAbortSignal }) => void>();

	addEventListener(type: string, listener: (event: { type: 'abort'; target: NativeAbortSignal }) => void) {
		if (type === 'abort') this.#listeners.add(listener);
	}
	removeEventListener(type: string, listener: (event: { type: 'abort'; target: NativeAbortSignal }) => void) {
		if (type === 'abort') this.#listeners.delete(listener);
	}
	throwIfAborted() {
		if (this.aborted) throw this.reason;
	}
	/** Called by the controller. */
	_abort(reason: unknown) {
		if (this.aborted) return;
		this.aborted = true;
		this.reason = reason ?? new AbortError();
		const event = { type: 'abort' as const, target: this };
		this.onabort?.(event);
		for (const listener of [...this.#listeners]) listener(event);
	}

	static abort(reason?: unknown) {
		const signal = new NativeAbortSignal();
		signal._abort(reason);
		return signal;
	}
	static timeout(ms: number) {
		const signal = new NativeAbortSignal();
		setTimeout(() => signal._abort(new AbortError('The operation timed out')), ms);
		return signal;
	}
}

class NativeAbortController {
	readonly signal = new NativeAbortSignal();
	abort(reason?: unknown) {
		this.signal._abort(reason);
	}
}

const pending = new Map<number, { resolve: (r: NativeResponse) => void; reject: (e: Error) => void; url: string }>();
let nextRequest = 1;

function nativeFetch(input: string | URL | { url: string }, init: RequestInit = {}): Promise<NativeResponse> {
	const url = typeof input === 'string' ? input : 'href' in input ? input.href : input.url;
	const method = (init.method ?? 'GET').toUpperCase();
	const headers = new NativeHeaders(init.headers as HeadersInit);
	let body = '';
	let bodyEncoding = '';
	if (init.body != null) {
		const raw: unknown = init.body;
		if (raw instanceof ArrayBuffer || ArrayBuffer.isView(raw)) {
			const bytes = raw instanceof ArrayBuffer ? new Uint8Array(raw) : new Uint8Array(raw.buffer, raw.byteOffset, raw.byteLength);
			body = base64Encode(bytes);
			bodyEncoding = 'base64';
		} else if (typeof raw !== 'string' && !(raw instanceof URLSearchParamsLike)) {
			return Promise.reject(new TypeError('fetch: the body must be a string, an ArrayBuffer or a typed array'));
		} else {
			body = String(raw);
			if (raw instanceof URLSearchParamsLike && !headers.has('content-type')) {
				headers.set('Content-Type', 'application/x-www-form-urlencoded;charset=UTF-8');
			}
		}
	}
	const signal = init.signal as NativeAbortSignal | null | undefined;
	if (signal?.aborted) return Promise.reject(signal.reason);
	return new Promise((resolve, reject) => {
		const id = nextRequest++;
		if (signal) {
			const onAbort = () => {
				if (pending.delete(id)) reject(signal.reason);
			};
			signal.addEventListener('abort', onAbort);
			const done = () => signal.removeEventListener('abort', onAbort);
			pending.set(id, { resolve: (r) => (done(), resolve(r)), reject: (e) => (done(), reject(e)), url });
		} else {
			pending.set(id, { resolve, reject, url });
		}
		host().http(id, method, url, JSON.stringify(headers), body, bodyEncoding);
	});
}

// URL and URLSearchParams come from ./url (installed below when the engine has none).
const URLSearchParamsLike: { new (): object } = (globalThis as { URLSearchParams?: { new (): object } }).URLSearchParams ?? NativeURLSearchParams;

globalThis.__httpDone = (id, status, headers, body, error, encoding) => {
	const request = pending.get(id);
	if (!request) return;
	pending.delete(id);
	if (error) return request.reject(new TypeError(`fetch failed: ${error}`));
	request.resolve(new NativeResponse(encoding === 'base64' ? base64Decode(body) : body, { status, headers: JSON.parse(headers || '{}') }, request.url));
};

// ── WebSocket ────────────────────────────────────────────────────────────

type Listener = (event: { type: string; [key: string]: unknown }) => void;

const sockets = new Map<number, NativeWebSocket>();
let nextSocket = 1;

class NativeWebSocket {
	static readonly CONNECTING = 0;
	static readonly OPEN = 1;
	static readonly CLOSING = 2;
	static readonly CLOSED = 3;
	readonly CONNECTING = 0;
	readonly OPEN = 1;
	readonly CLOSING = 2;
	readonly CLOSED = 3;

	readyState = 0;
	readonly protocol = '';
	readonly extensions = '';
	readonly bufferedAmount = 0;
	binaryType = 'blob';
	onopen: Listener | null = null;
	onmessage: Listener | null = null;
	onerror: Listener | null = null;
	onclose: Listener | null = null;
	readonly #id = nextSocket++;
	#listeners = new Map<string, Set<Listener>>();

	constructor(
		readonly url: string,
		protocols: string | string[] = []
	) {
		sockets.set(this.#id, this);
		host().wsOpen(this.#id, url, JSON.stringify(typeof protocols === 'string' ? [protocols] : protocols));
	}

	send(data: string) {
		if (this.readyState === 0) throw new Error('InvalidStateError: WebSocket is still connecting');
		if (typeof data !== 'string') throw new TypeError('WebSocket: only text messages are supported');
		if (this.readyState === 1) host().wsSend(this.#id, data);
	}

	close(code = 1000, reason = '') {
		if (this.readyState >= 2) return;
		this.readyState = 2;
		host().wsClose(this.#id, code, reason);
	}

	addEventListener(type: string, listener: Listener) {
		if (!this.#listeners.has(type)) this.#listeners.set(type, new Set());
		this.#listeners.get(type)!.add(listener);
	}

	removeEventListener(type: string, listener: Listener) {
		this.#listeners.get(type)?.delete(listener);
	}

	/** @internal from __wsEvent */
	emit(type: string, fields: Record<string, unknown>) {
		const event = { type, target: this, currentTarget: this, ...fields };
		const handler = this[`on${type}` as 'onopen'];
		try {
			handler?.call(this, event);
		} catch (e) {
			console.error(`WebSocket on${type}:`, String(e));
		}
		for (const listener of this.#listeners.get(type) ?? []) {
			try {
				listener.call(this, event);
			} catch (e) {
				console.error(`WebSocket ${type} listener:`, String(e));
			}
		}
	}
}

globalThis.__wsEvent = (id, type, data, code) => {
	const socket = sockets.get(id);
	if (!socket) return;
	switch (type) {
		case 'open':
			socket.readyState = 1;
			return socket.emit('open', {});
		case 'message':
			return socket.emit('message', { data });
		case 'error':
			return socket.emit('error', { message: data });
		case 'close':
			sockets.delete(id);
			socket.readyState = 3;
			return socket.emit('close', { code, reason: data, wasClean: code !== 1006 });
	}
};

// ── localStorage ─────────────────────────────────────────────────────────

const nativeStorage = {
	// `?? null`: QuickJS turns a host's null into undefined.
	getItem: (key: string) => host().storage('get', String(key), '') ?? null,
	setItem: (key: string, value: string) => void host().storage('set', String(key), String(value)),
	removeItem: (key: string) => void host().storage('remove', String(key), ''),
	clear: () => void host().storage('clear', '', ''),
	key: (index: number) => (JSON.parse(host().storage('keys', '', '') ?? '[]') as string[])[index] ?? null,
	get length() {
		return (JSON.parse(host().storage('keys', '', '') ?? '[]') as string[]).length;
	}
};

// ── install ──────────────────────────────────────────────────────────────

const g = globalThis as Record<string, unknown>;
g.fetch ??= nativeFetch;
g.URL ??= NativeURL;
g.URLSearchParams ??= NativeURLSearchParams;
g.AbortController ??= NativeAbortController;
g.AbortSignal ??= NativeAbortSignal;
g.Headers ??= NativeHeaders;
g.Response ??= NativeResponse;
g.WebSocket ??= NativeWebSocket;
g.localStorage ??= nativeStorage;

export {};
