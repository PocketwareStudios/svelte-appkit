// URL and URLSearchParams for engines without them (QuickJS; JavaScriptCore's JSContext). Installed by
// web.ts with `??=`, so a host that has the real ones keeps them. Follows the WHATWG URL Standard
// for the common cases (special schemes, dot segments, percent-encoding, relative resolution); it
// doesn't do IDNA / punycode or IPv6 normalisation.

const SPECIAL: Record<string, string> = { 'http:': '80', 'https:': '443', 'ws:': '80', 'wss:': '443', 'ftp:': '21', 'file:': '' };

const hex = (n: number) => '%' + (n < 16 ? '0' : '') + n.toString(16).toUpperCase();

function utf8(char: string): number[] {
	const cp = char.codePointAt(0)!;
	if (cp < 0x80) return [cp];
	if (cp < 0x800) return [0xc0 | (cp >> 6), 0x80 | (cp & 63)];
	if (cp < 0x10000) return [0xe0 | (cp >> 12), 0x80 | ((cp >> 6) & 63), 0x80 | (cp & 63)];
	return [0xf0 | (cp >> 18), 0x80 | ((cp >> 12) & 63), 0x80 | ((cp >> 6) & 63), 0x80 | (cp & 63)];
}

/** Percent-encodes every character that `keep` rejects (and anything that isn't ASCII). */
function encode(text: string, keep: (code: number) => boolean): string {
	let out = '';
	for (const char of text) {
		const code = char.charCodeAt(0);
		if (char.length === 1 && code < 0x80 && keep(code)) out += char;
		else for (const byte of utf8(code >= 0xd800 && code <= 0xdfff && char.length === 1 ? '\ufffd' : char)) out += hex(byte);
	}
	return out;
}

const c = (s: string) => new Set([...s].map((ch) => ch.charCodeAt(0)));
const PATH_RESERVED = c(' "#<>?`{}');
const QUERY_RESERVED = c(' "#<>');
const SPECIAL_QUERY_RESERVED = c(' "#<>\'');
const FRAGMENT_RESERVED = c(' "<>`');
const USERINFO_RESERVED = c(' "#<>?`{}/:;=@[\\]^|');
const printable = (code: number) => code > 0x20 && code < 0x7f;

const encodePath = (s: string) => encode(s, (k) => printable(k) && !PATH_RESERVED.has(k));
const encodeUserinfo = (s: string) => encode(s, (k) => printable(k) && !USERINFO_RESERVED.has(k));
const encodeFragment = (s: string) => encode(s, (k) => printable(k) && !FRAGMENT_RESERVED.has(k));

/** application/x-www-form-urlencoded: space is `+`, only `*-._` and alphanumerics stay. */
function formEncode(s: string): string {
	return encode(s, (k) => (k >= 48 && k <= 57) || (k >= 65 && k <= 90) || (k >= 97 && k <= 122) || k === 42 || k === 45 || k === 46 || k === 95 || k === 32).replace(/ /g, '+');
}

function formDecode(s: string): string {
	const text = s.replace(/\+/g, ' ');
	const bytes: number[] = [];
	for (let i = 0; i < text.length; i++) {
		const ch = text[i];
		if (ch === '%' && /^[0-9a-fA-F]{2}$/.test(text.slice(i + 1, i + 3))) {
			bytes.push(parseInt(text.slice(i + 1, i + 3), 16));
			i += 2;
		} else {
			bytes.push(...utf8(text.codePointAt(i)! > 0xffff ? text.slice(i, i + 2) : ch));
			if (text.codePointAt(i)! > 0xffff) i++;
		}
	}
	return decodeUtf8(bytes);
}

function decodeUtf8(bytes: number[]): string {
	let out = '';
	for (let i = 0; i < bytes.length; ) {
		const b = bytes[i];
		const need = b < 0x80 ? 0 : b >= 0xc2 && b < 0xe0 ? 1 : b >= 0xe0 && b < 0xf0 ? 2 : b >= 0xf0 && b < 0xf5 ? 3 : -1;
		if (need < 0) (out += '\ufffd'), i++;
		else {
			let cp = need === 0 ? b : b & (0x3f >> need);
			let used = 1;
			let lo = 0x80;
			let hi = 0xbf;
			if (b === 0xe0) lo = 0xa0;
			else if (b === 0xed) hi = 0x9f;
			else if (b === 0xf0) lo = 0x90;
			else if (b === 0xf4) hi = 0x8f;
			while (used <= need && i + used < bytes.length && bytes[i + used] >= (used === 1 ? lo : 0x80) && bytes[i + used] <= (used === 1 ? hi : 0xbf)) {
				cp = (cp << 6) | (bytes[i + used] & 0x3f);
				used++;
			}
			out += used <= need ? '\ufffd' : String.fromCodePoint(cp);
			i += used;
		}
	}
	return out;
}

type Init = string | URLSearchParams | Record<string, string> | Iterable<[string, string]> | string[][] | undefined;

export class URLSearchParams {
	#list: [string, string][] = [];
	/** The URL this belongs to (its `search` follows the changes). */
	_url: URL | null = null;

	constructor(init?: Init) {
		if (init == null) return;
		if (typeof init === 'string') this._parse(init);
		else if (init instanceof URLSearchParams) this.#list = init.#list.map(([k, v]) => [k, v]);
		else if (typeof (init as Iterable<[string, string]>)[Symbol.iterator] === 'function') {
			for (const pair of init as Iterable<[string, string]>) {
				const [k, v, ...rest] = [...pair];
				if (v === undefined || rest.length) throw new TypeError('URLSearchParams: each pair must have exactly two items');
				this.#list.push([String(k), String(v)]);
			}
		} else for (const k of Object.keys(init)) this.#list.push([k, String((init as Record<string, string>)[k])]);
	}

	_parse(query: string) {
		this.#list = [];
		const text = query.startsWith('?') ? query.slice(1) : query;
		for (const part of text.split('&')) {
			if (!part) continue;
			const eq = part.indexOf('=');
			this.#list.push(eq < 0 ? [formDecode(part), ''] : [formDecode(part.slice(0, eq)), formDecode(part.slice(eq + 1))]);
		}
	}

	#changed() {
		this._url?._setSearchFromParams(this.toString());
	}

	get size() {
		return this.#list.length;
	}
	append(name: string, value: string) {
		this.#list.push([String(name), String(value)]);
		this.#changed();
	}
	delete(name: string, value?: string) {
		this.#list = this.#list.filter(([k, v]) => !(k === String(name) && (value === undefined || v === String(value))));
		this.#changed();
	}
	get(name: string) {
		return this.#list.find(([k]) => k === String(name))?.[1] ?? null;
	}
	getAll(name: string) {
		return this.#list.filter(([k]) => k === String(name)).map(([, v]) => v);
	}
	has(name: string, value?: string) {
		return this.#list.some(([k, v]) => k === String(name) && (value === undefined || v === String(value)));
	}
	set(name: string, value: string) {
		const at = this.#list.findIndex(([k]) => k === String(name));
		if (at < 0) this.#list.push([String(name), String(value)]);
		else {
			this.#list[at][1] = String(value);
			this.#list = this.#list.filter(([k], i) => i <= at || k !== String(name));
		}
		this.#changed();
	}
	sort() {
		// Stable, by UTF-16 code units.
		this.#list = this.#list
			.map((entry, i) => [entry, i] as const)
			.sort(([a, i], [b, j]) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : i - j))
			.map(([entry]) => entry);
		this.#changed();
	}
	forEach(fn: (value: string, name: string, params: URLSearchParams) => void) {
		for (const [k, v] of this.#list) fn(v, k, this);
	}
	*entries(): IterableIterator<[string, string]> {
		for (const [k, v] of this.#list) yield [k, v];
	}
	*keys() {
		for (const [k] of this.#list) yield k;
	}
	*values() {
		for (const [, v] of this.#list) yield v;
	}
	[Symbol.iterator]() {
		return this.entries();
	}
	toString() {
		return this.#list.map(([k, v]) => `${formEncode(k)}=${formEncode(v)}`).join('&');
	}
}

const SCHEME = /^([a-zA-Z][a-zA-Z0-9+.-]*):/;

/** Resolves `.` and `..` segments of an absolute path. */
function normalizePath(path: string, special: boolean): string {
	const out: string[] = [''];
	const segments = path.split(special ? /[/\\]/ : '/');
	segments.forEach((segment, i) => {
		if (i === 0) return; // the empty segment before the leading slash

		const last = i === segments.length - 1;
		const lower = segment.toLowerCase();
		if (lower === '..' || lower === '.%2e' || lower === '%2e.' || lower === '%2e%2e') {
			if (out.length > 1) out.pop();
			if (last) out.push('');
		} else if (lower === '.' || lower === '%2e') {
			if (last) out.push('');
		} else out.push(segment);
	});
	return out.join('/');
}

export class URL {
	#protocol = '';
	#username = '';
	#password = '';
	#hostname = '';
	#port = '';
	#pathname = '';
	#search = '';
	#hash = '';
	#opaque = false;
	#params: URLSearchParams;

	constructor(input: string | URL, base?: string | URL) {
		const text = String(input).trim().replace(/[\t\n\r]/g, '');
		this.#params = new URLSearchParams();
		this.#params._url = this;
		let parsed = this.#parse(text, null);
		if (!parsed) {
			if (base === undefined) throw new TypeError(`Invalid URL: ${text}`);
			const b = base instanceof URL ? base : new URL(base);
			parsed = this.#parse(text, b);
			if (!parsed) throw new TypeError(`Invalid URL: ${text}`);
		}
		this.#params._parse(this.#search);
	}

	static canParse(input: string, base?: string) {
		try {
			new URL(input, base);
			return true;
		} catch {
			return false;
		}
	}

	#parse(text: string, base: URL | null): boolean {
		let rest = text;
		const match = SCHEME.exec(rest);
		let hash: string | null = null;
		const hashAt = rest.indexOf('#');
		if (hashAt >= 0) (hash = rest.slice(hashAt + 1)), (rest = rest.slice(0, hashAt));
		let query: string | null = null;
		if (match) {
			this.#protocol = match[1].toLowerCase() + ':';
			rest = rest.slice(match[0].length);
			const special = this.#protocol in SPECIAL;
			if (special && base && base.#protocol === this.#protocol && !rest.startsWith('/') && !rest.startsWith('\\')) {
				// "http:foo" relative to an http base: treated as relative.
				return this.#relative(rest, base, hash);
			}
			const qAt = rest.indexOf('?');
			if (qAt >= 0) (query = rest.slice(qAt + 1)), (rest = rest.slice(0, qAt));
			if (special || rest.startsWith('//')) {
				if (!special && !rest.startsWith('//')) return false;
				rest = this.#protocol === 'file:' ? rest.replace(/^\/\//, '') : special ? rest.replace(/^[/\\]*/, '') : rest.replace(/^\/\//, '');
				if (this.#protocol === 'file:') {
					const slash = rest.search(/[/\\]/);
					this.#hostname = slash < 0 ? rest : rest.slice(0, slash);
					rest = slash < 0 ? '' : rest.slice(slash);
				} else if (!this.#authority(rest, special)) return false;
				else rest = this.#pathRest;
				this.#pathname = special ? normalizePath(encodePath(rest.startsWith('/') || rest.startsWith('\\') ? rest : '/' + rest), true) : rest ? normalizePath(encodePath(rest), false) : '';
				if (special && this.#pathname === '') this.#pathname = '/';
			} else if (rest.startsWith('/')) {
				this.#pathname = normalizePath(encodePath(rest), false);
			} else {
				this.#opaque = true;
				this.#pathname = encode(rest, (k) => k >= 0x20 && k < 0x7f);
			}
			this.#search = query !== null ? '?' + encode(query, (k) => printable(k) && !((this.#protocol in SPECIAL ? SPECIAL_QUERY_RESERVED : QUERY_RESERVED).has(k))) : '';
			this.#hash = hash !== null ? '#' + encodeFragment(hash) : '';
			return true;
		}
		if (!base) return false;
		return this.#relative(rest, base, hash);
	}

	#pathRest = '';

	/** `user:pass@host:port` at the start of `rest`; the remainder (the path) goes to #pathRest. */
	#authority(rest: string, special: boolean): boolean {
		const end = rest.search(special ? /[/\\]/ : /\//);
		const authority = end < 0 ? rest : rest.slice(0, end);
		this.#pathRest = end < 0 ? '' : rest.slice(end);
		const at = authority.lastIndexOf('@');
		if (at >= 0) {
			const info = authority.slice(0, at);
			const colon = info.indexOf(':');
			this.#username = encodeUserinfo(colon < 0 ? info : info.slice(0, colon));
			this.#password = colon < 0 ? '' : encodeUserinfo(info.slice(colon + 1));
		}
		let host = authority.slice(at + 1);
		const portMatch = /:(\d*)$/.exec(host);
		if (portMatch && !host.endsWith(']')) {
			host = host.slice(0, portMatch.index);
			if (portMatch[1]) {
				const n = Number(portMatch[1]);
				if (n > 65535) return false;
				this.#port = String(n) === SPECIAL[this.#protocol] ? '' : String(n);
			}
		} else if (/:[^\]]*$/.test(host) && !host.startsWith('[')) return false;
		if (special && !host) return false;
		if (/[\s#%/<>?@\\^|]/.test(host.replace(/^\[.*\]$/, ''))) return false;
		this.#hostname = special ? host.toLowerCase() : host;
		return true;
	}

	#relative(rest: string, base: URL, hash: string | null): boolean {
		this.#protocol = base.#protocol;
		this.#opaque = base.#opaque;
		const special = this.#protocol in SPECIAL;
		if (base.#opaque) {
			if (rest !== '' || hash === null) return false; // only a fragment can be resolved against an opaque base
			this.#pathname = base.#pathname;
			this.#search = base.#search;
			this.#hash = '#' + encodeFragment(hash);
			return true;
		}
		let query: string | null = null;
		const qAt = rest.indexOf('?');
		if (qAt >= 0) (query = rest.slice(qAt + 1)), (rest = rest.slice(0, qAt));
		if (rest.startsWith('//') || (special && rest.startsWith('\\\\')) || (special && (rest.startsWith('/\\') || rest.startsWith('\\/')))) {
			// scheme-relative: new authority
			const again = new URL(this.#protocol + rest + (query !== null ? '?' + query : '') + (hash !== null ? '#' + hash : ''));
			this.#copy(again);
			return true;
		}
		this.#username = base.#username;
		this.#password = base.#password;
		this.#hostname = base.#hostname;
		this.#port = base.#port;
		if (rest === '') {
			this.#pathname = base.#pathname;
			this.#search = query === null ? base.#search : '?' + encode(query, (k) => printable(k) && !(special ? SPECIAL_QUERY_RESERVED : QUERY_RESERVED).has(k));
		} else {
			if (rest.startsWith('/') || (special && rest.startsWith('\\'))) this.#pathname = normalizePath(encodePath(rest), special);
			else {
				const dir = base.#pathname.slice(0, base.#pathname.lastIndexOf('/') + 1);
				this.#pathname = normalizePath(encodePath(dir + rest), special);
			}
			this.#search = query !== null ? '?' + encode(query, (k) => printable(k) && !(special ? SPECIAL_QUERY_RESERVED : QUERY_RESERVED).has(k)) : '';
		}
		this.#hash = hash !== null ? '#' + encodeFragment(hash) : '';
		return true;
	}

	#copy(other: URL) {
		this.#protocol = other.#protocol;
		this.#username = other.#username;
		this.#password = other.#password;
		this.#hostname = other.#hostname;
		this.#port = other.#port;
		this.#pathname = other.#pathname;
		this.#search = other.#search;
		this.#hash = other.#hash;
		this.#opaque = other.#opaque;
	}

	_setSearchFromParams(query: string) {
		this.#search = query ? '?' + query : '';
	}

	get protocol() {
		return this.#protocol;
	}
	set protocol(v: string) {
		const p = String(v).replace(/:.*$/, '').toLowerCase() + ':';
		if (/^[a-z][a-z0-9+.-]*:$/.test(p) && (p in SPECIAL) === (this.#protocol in SPECIAL)) this.#protocol = p;
		if (this.#port === SPECIAL[this.#protocol]) this.#port = '';
	}
	get username() {
		return this.#username;
	}
	set username(v: string) {
		this.#username = encodeUserinfo(String(v));
	}
	get password() {
		return this.#password;
	}
	set password(v: string) {
		this.#password = encodeUserinfo(String(v));
	}
	get hostname() {
		return this.#hostname;
	}
	set hostname(v: string) {
		this.#hostname = this.#protocol in SPECIAL ? String(v).toLowerCase() : String(v);
	}
	get port() {
		return this.#port;
	}
	set port(v: string | number) {
		const s = String(v);
		if (s === '') this.#port = '';
		else if (/^\d+$/.test(s) && Number(s) <= 65535) this.#port = String(Number(s)) === SPECIAL[this.#protocol] ? '' : String(Number(s));
	}
	get host() {
		return this.#hostname + (this.#port ? ':' + this.#port : '');
	}
	set host(v: string) {
		const m = /^([^:]*|\[.*\])(?::(\d*))?$/.exec(String(v));
		if (!m) return;
		this.hostname = m[1];
		if (m[2] !== undefined) this.port = m[2];
	}
	get origin() {
		return this.#protocol in SPECIAL && this.#protocol !== 'file:' ? `${this.#protocol}//${this.host}` : 'null';
	}
	get pathname() {
		return this.#pathname;
	}
	set pathname(v: string) {
		if (this.#opaque) return;
		const s = String(v);
		this.#pathname = normalizePath(encodePath(s.startsWith('/') ? s : '/' + s), this.#protocol in SPECIAL);
	}
	get search() {
		return this.#search === '?' ? '' : this.#search;
	}
	set search(v: string) {
		const s = String(v).replace(/^\?/, '');
		this.#search = s ? '?' + encode(s, (k) => printable(k) && !(this.#protocol in SPECIAL ? SPECIAL_QUERY_RESERVED : QUERY_RESERVED).has(k)) : '';
		this.#params._parse(this.#search);
	}
	get searchParams() {
		return this.#params;
	}
	get hash() {
		return this.#hash === '#' ? '' : this.#hash;
	}
	set hash(v: string) {
		const s = String(v).replace(/^#/, '');
		this.#hash = s ? '#' + encodeFragment(s) : '';
	}
	get href() {
		const auth = this.#username || this.#password ? this.#username + (this.#password ? ':' + this.#password : '') + '@' : '';
		const authority = this.#opaque ? '' : this.#protocol in SPECIAL || this.#hostname ? '//' + auth + this.host : '';
		return this.#protocol + authority + this.#pathname + this.#search + this.#hash;
	}
	set href(v: string) {
		this.#copy(new URL(v));
		this.#params._parse(this.#search);
	}
	toString() {
		return this.href;
	}
	toJSON() {
		return this.href;
	}
}
