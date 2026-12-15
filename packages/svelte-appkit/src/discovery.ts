// Finds services on the local network over Bonjour / DNS-SD: the other half of
// `new WebSocketServer({ bonjour: { type } })` (svelte-appkit/server). Opt-in:
//
//   import { ServiceBrowser } from 'svelte-appkit/discovery';
//   const browser = new ServiceBrowser('_myapp._tcp');
//   browser.on('found', (s) => console.log(s.name, `ws://${s.host}:${s.port}`));
//   browser.on('lost', (name) => …);
//   …
//   browser.stop();
//
// Each found service is already resolved to an IPv4 address and a port. Host primitives on
// `__native`: browseStart(id, type), browseStop(id); back into JS:
//   __browseEvent(id, type, name, host, port)     type: found | lost | error
// (BrowseHost.swift: NWBrowser; BrowseHost.kt: NsdManager.)
//
// Platform notes: iOS needs the type in NSBonjourServices and NSLocalNetworkUsageDescription in the
// Info.plist (else the browse reports an error), and shows the Local Network prompt on first use.

export interface HostDiscovery {
	browseStart(id: number, type: string): void;
	browseStop(id: number): void;
}

export interface FoundService {
	/** The advertised instance name, e.g. "blabla · Demo choir". */
	name: string;
	/** IPv4 address to connect to. */
	host: string;
	port: number;
}

declare global {
	var __browseEvent: (id: number, type: string, name: string, host: string, port: number) => void;
}

type Listener = (...args: any[]) => void;

const browsers = new Map<number, ServiceBrowser>();
let nextBrowser = 1;

/** Events: found (FoundService, also when one moves), lost (name), error (Error). */
export class ServiceBrowser {
	/** What is on the network now, by name. */
	readonly services = new Map<string, FoundService>();
	readonly #id = nextBrowser++;
	#listeners = new Map<string, Set<Listener>>();
	#stopped = false;

	/** `type` as advertised, e.g. '_blabla-sync._tcp'. */
	constructor(readonly type: string) {
		const native = globalThis.__native as Partial<HostDiscovery> | undefined;
		if (!native?.browseStart) throw new Error('this host has no service discovery (__native.browseStart)');
		browsers.set(this.#id, this);
		native.browseStart(this.#id, type);
	}

	on(event: 'found' | 'lost' | 'error', listener: Listener): this {
		if (!this.#listeners.has(event)) this.#listeners.set(event, new Set());
		this.#listeners.get(event)!.add(listener);
		return this;
	}

	off(event: string, listener: Listener): this {
		this.#listeners.get(event)?.delete(listener);
		return this;
	}

	stop() {
		if (this.#stopped) return;
		this.#stopped = true;
		browsers.delete(this.#id);
		(globalThis.__native as unknown as HostDiscovery).browseStop(this.#id);
	}

	#emit(event: string, ...args: unknown[]) {
		for (const listener of this.#listeners.get(event) ?? []) {
			try {
				listener(...args);
			} catch (e) {
				console.error(`ServiceBrowser ${event} listener:`, String(e));
			}
		}
	}

	/** @internal from __browseEvent */
	handle(type: string, name: string, host: string, port: number) {
		switch (type) {
			case 'found': {
				// The same service shows up once per network interface: report it once (or when it moves).
				const known = this.services.get(name);
				if (known && known.host === host && known.port === port) return;
				const service = { name, host, port };
				this.services.set(name, service);
				return this.#emit('found', service);
			}
			case 'lost':
				if (!this.services.delete(name)) return;
				return this.#emit('lost', name);
			case 'error':
				return this.#emit('error', new Error(name));
		}
	}
}

globalThis.__browseEvent = (id, type, name, host, port) => {
	browsers.get(id)?.handle(type, name, host, port);
};
