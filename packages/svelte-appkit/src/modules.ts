// Native modules: features a host adds without changing svelte-appkit, such as Google sign-in
// (svelte-appkit/google). A module registers on the native side (Swift: `runtime.register(…)`,
// a `NativeModule`; Kotlin: `host.register(…)`, a `NativeModule`), and JS calls it by name:
//
//   import { callNative, onNativeEvent, hasNativeModule } from 'svelte-appkit/modules';
//   if (hasNativeModule('google')) {
//     const result = await callNative('google', 'signIn', { scopes: ['email'] });
//   }
//   const off = onNativeEvent('player', 'progress', (p) => …);
//
// Arguments, results and event payloads are JSON values. A failed call rejects with a
// NativeModuleError whose `code` says why: 'unknown-module', 'unknown-method', 'cancelled', or
// whatever the module defines.
//
// Host primitives on `__native`: moduleCall(callId, module, method, argsJSON) and modules() → JSON
// array of names; back into JS: __moduleReply(callId, ok, json), __moduleEvent(module, event, json).
// (Modules.swift; Modules.kt.)

export interface HostModules {
	moduleCall(callId: number, module: string, method: string, argsJSON: string): void;
	modules(): string;
}

declare global {
	var __moduleReply: (callId: number, ok: boolean, json: string) => void;
	var __moduleEvent: (module: string, event: string, json: string) => void;
}

export class NativeModuleError extends Error {
	constructor(
		readonly code: string,
		message: string
	) {
		super(message);
		this.name = 'NativeModuleError';
	}
}

function host(): HostModules | undefined {
	const native = globalThis.__native as Partial<HostModules> | undefined;
	return native?.moduleCall && native.modules ? (native as HostModules) : undefined;
}

/** The modules this host registered, by name. */
export function nativeModules(): string[] {
	const native = host();
	return native ? JSON.parse(native.modules()) : [];
}

export function hasNativeModule(name: string): boolean {
	return nativeModules().includes(name);
}

const pending = new Map<number, { resolve: (value: any) => void; reject: (error: Error) => void }>();
let nextCall = 1;

/** Calls `method` on the native module `module`. Rejects with a NativeModuleError. */
export function callNative<T = unknown>(module: string, method: string, ...args: unknown[]): Promise<T> {
	const native = host();
	if (!native) return Promise.reject(new NativeModuleError('unsupported', 'this host has no native modules (__native.moduleCall)'));
	const id = nextCall++;
	return new Promise<T>((resolve, reject) => {
		pending.set(id, { resolve, reject });
		native.moduleCall(id, module, method, JSON.stringify(args));
	});
}

type Listener = (payload: any) => void;
const listeners = new Map<string, Set<Listener>>();

/** Listens to `event` from `module`. Returns a function that stops listening. */
export function onNativeEvent(module: string, event: string, listener: Listener): () => void {
	const key = `${module}\n${event}`;
	if (!listeners.has(key)) listeners.set(key, new Set());
	listeners.get(key)!.add(listener);
	return () => listeners.get(key)?.delete(listener);
}

globalThis.__moduleReply = (id, ok, json) => {
	const call = pending.get(id);
	if (!call) return;
	pending.delete(id);
	const value = json === 'null' ? undefined : JSON.parse(json);
	if (ok) call.resolve(value);
	else call.reject(new NativeModuleError(value?.code ?? 'error', value?.message ?? 'native module error'));
};

globalThis.__moduleEvent = (module, event, json) => {
	const payload = json === 'null' ? undefined : JSON.parse(json);
	for (const listener of listeners.get(`${module}\n${event}`) ?? []) {
		try {
			listener(payload);
		} catch (e) {
			console.error(`${module} ${event} listener:`, String(e));
		}
	}
};
