// A WebSocket server inside the app, for apps that let other devices on the same network connect
// to them (a band's devices syncing playback in a rehearsal room, a game host, a local relay).
// Opt-in: `import { WebSocketServer } from 'svelte-appkit/server'`.
//
// The API is a small subset of the `ws` package's server side, so relay code written for Node
// with `ws` runs here unchanged (point `ws` at this module with a Vite alias):
//
//   const wss = new WebSocketServer({ port: 3777, bonjour: { type: '_myapp._tcp', name: 'Rehearsal' } });
//   wss.on('listening', () => console.log(wss.address()));   // { port, addresses: ['192.168.2.1'] }
//   wss.on('connection', (socket) => {
//     socket.on('message', (data) => socket.send(String(data)));
//   });
//
// Each host moves strings only (ServerHost.swift: Network.framework, which also advertises the
// Bonjour service). Text messages only. Host primitives on `__native`:
//   serverStart(id, port, maxPayload, bonjourType, bonjourName)   port 0 = any free port
//   serverStop(id) · serverSend(conn, text) · serverClose(conn, code, reason)
//   serverPing(conn) · serverTerminate(conn)
// and back into JS:
//   __serverEvent(serverId, connId, type, data, code)   a listener's error: code 1 = port in use
//
// Platform notes: on iOS the app needs NSLocalNetworkUsageDescription (and NSBonjourServices for
// the Bonjour type) in its Info.plist, and the server only runs while the app is in the
// foreground.

export interface HostServer {
	serverStart(id: number, port: number, maxPayload: number, bonjourType: string, bonjourName: string): void;
	serverStop(id: number): void;
	serverSend(conn: number, text: string): void;
	serverClose(conn: number, code: number, reason: string): void;
	serverPing(conn: number): void;
	serverTerminate(conn: number): void;
}

export interface ServerOptions {
	/** Port to listen on; 0 picks a free one (read it from `address()` once listening). */
	port: number;
	/** Biggest message accepted, in bytes; a bigger one closes the socket with 1009. 0 = no limit. */
	maxPayload?: number;
	/** Advertise the server on the local network (Bonjour / DNS-SD), e.g. `{ type: '_blabla-sync._tcp' }`. */
	bonjour?: { type: string; name?: string };
}

export interface ServerAddress {
	port: number;
	/** This device's IPv4 addresses on its networks: what other devices connect to. */
	addresses: string[];
}

declare global {
	var __serverEvent: (server: number, conn: number, type: string, data: string, code: number) => void;
}

type Handler = (...args: any[]) => void;

function host(): HostServer {
	const native = globalThis.__native as Partial<HostServer> | undefined;
	if (!native?.serverStart) throw new Error('this host has no WebSocket server (__native.serverStart)');
	return native as HostServer;
}

/** Just enough of Node's EventEmitter: on/once/off/emit. */
class Emitter {
	#handlers = new Map<string, Handler[]>();

	on(event: string, handler: Handler): this {
		this.#handlers.set(event, [...(this.#handlers.get(event) ?? []), handler]);
		return this;
	}

	once(event: string, handler: Handler): this {
		const wrapper: Handler = (...args) => {
			this.off(event, wrapper);
			handler(...args);
		};
		return this.on(event, wrapper);
	}

	off(event: string, handler: Handler): this {
		this.#handlers.set(event, (this.#handlers.get(event) ?? []).filter((h) => h !== handler));
		return this;
	}

	addListener = this.on;
	removeListener = this.off;

	emit(event: string, ...args: unknown[]): boolean {
		const handlers = this.#handlers.get(event) ?? [];
		for (const handler of handlers) {
			try {
				const result = handler(...args) as unknown;
				// Async handlers (the usual `async (raw) => …`): report their failures too.
				if (result instanceof Promise) result.catch((e) => console.error(`server ${event} handler:`, String(e)));
			} catch (e) {
				console.error(`server ${event} handler:`, String(e));
			}
		}
		return handlers.length > 0;
	}
}

const servers = new Map<number, WebSocketServer>();
const sockets = new Map<number, ServerSocket>();
let nextServer = 1;

/** One connected client. Events: message (data: string), pong, close (code, reason), error (Error). */
export class ServerSocket extends Emitter {
	static readonly CONNECTING = 0;
	static readonly OPEN = 1;
	static readonly CLOSING = 2;
	static readonly CLOSED = 3;
	readonly CONNECTING = 0;
	readonly OPEN = 1;
	readonly CLOSING = 2;
	readonly CLOSED = 3;

	readyState = 1;

	constructor(
		/** @internal */ readonly id: number,
		/** The client's IP address. */
		readonly remoteAddress: string
	) {
		super();
	}

	send(data: string) {
		if (this.readyState !== 1) return;
		if (typeof data !== 'string') throw new TypeError('ServerSocket: only text messages are supported');
		host().serverSend(this.id, data);
	}

	/** Closes with a close frame (code 1000 or 3000–4999), like a browser's WebSocket.close. */
	close(code = 1000, reason = '') {
		if (this.readyState >= 2) return;
		this.readyState = 2;
		host().serverClose(this.id, code, reason);
	}

	/** Sends a ping frame; a `pong` event follows if the client is still there. */
	ping() {
		if (this.readyState === 1) host().serverPing(this.id);
	}

	/** Drops the connection without a close frame (code 1006). */
	terminate() {
		if (this.readyState === 3) return;
		this.readyState = 2;
		host().serverTerminate(this.id);
	}
}

/**
 * Events: listening, connection (socket: ServerSocket), error (Error), close.
 * As in Node, the error's `code` is 'EADDRINUSE' when another server has the port; `close` follows.
 */
export class WebSocketServer extends Emitter {
	/** Connected clients. */
	readonly clients = new Set<ServerSocket>();
	readonly #id = nextServer++;
	readonly #maxPayload: number;
	#address: ServerAddress | null = null;
	#closed = false;

	constructor(options: ServerOptions, onListening?: () => void) {
		super();
		this.#maxPayload = options.maxPayload ?? 0;
		if (onListening) this.once('listening', onListening);
		servers.set(this.#id, this);
		host().serverStart(this.#id, options.port, this.#maxPayload, options.bonjour?.type ?? '', options.bonjour?.name ?? '');
	}

	/** Port and local addresses once listening, else null. */
	address(): ServerAddress | null {
		return this.#address;
	}

	/** Stops listening and closes every client (1001). */
	close(callback?: () => void) {
		if (callback) this.once('close', callback);
		if (this.#closed) return;
		this.#closed = true;
		host().serverStop(this.#id);
	}

	/** @internal from __serverEvent */
	handle(conn: number, type: string, data: string, code: number) {
		if (conn === 0) {
			switch (type) {
				case 'listening':
					this.#address = JSON.parse(data) as ServerAddress;
					return this.emit('listening');
				case 'error':
					return this.emit('error', Object.assign(new Error(data), code === 1 && { code: 'EADDRINUSE' }));
				case 'close':
					servers.delete(this.#id);
					this.#closed = true;
					this.#address = null;
					return this.emit('close');
			}
			return;
		}
		if (type === 'connection') {
			const socket = new ServerSocket(conn, data);
			sockets.set(conn, socket);
			this.clients.add(socket);
			return this.emit('connection', socket);
		}
		const socket = sockets.get(conn);
		if (!socket) return;
		switch (type) {
			case 'message':
				// The host already caps the size; this also covers a host that doesn't.
				if (this.#maxPayload && data.length > this.#maxPayload) return socket.close(1009, 'message too big');
				return socket.emit('message', data, false);
			case 'pong':
				return socket.emit('pong');
			case 'error':
				return socket.emit('error', new Error(data));
			case 'close':
				sockets.delete(conn);
				this.clients.delete(socket);
				socket.readyState = 3;
				return socket.emit('close', code, data);
		}
	}
}

globalThis.__serverEvent = (server, conn, type, data, code) => {
	servers.get(server)?.handle(conn, type, data, code);
};
