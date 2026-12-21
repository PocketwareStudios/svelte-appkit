// Bytes ⇄ strings, written by hand because JavaScriptCore and QuickJS have no TextEncoder,
// TextDecoder, atob or btoa. Used by fetch (web.ts) to carry binary bodies over the string bridge.

const ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
const LOOKUP = new Map([...ALPHABET].map((c, i) => [c, i]));

export function base64Encode(bytes: Uint8Array): string {
	let out = '';
	for (let i = 0; i < bytes.length; i += 3) {
		const n = (bytes[i] << 16) | ((bytes[i + 1] ?? 0) << 8) | (bytes[i + 2] ?? 0);
		out += ALPHABET[(n >> 18) & 63] + ALPHABET[(n >> 12) & 63];
		out += i + 1 < bytes.length ? ALPHABET[(n >> 6) & 63] : '=';
		out += i + 2 < bytes.length ? ALPHABET[n & 63] : '=';
	}
	return out;
}

export function base64Decode(text: string): Uint8Array {
	const clean = text.replace(/[^A-Za-z0-9+/]/g, '');
	const bytes = new Uint8Array(Math.floor((clean.length * 3) / 4));
	let n = 0;
	let bits = 0;
	let at = 0;
	for (const char of clean) {
		n = (n << 6) | LOOKUP.get(char)!;
		bits += 6;
		if (bits >= 8) {
			bits -= 8;
			bytes[at++] = (n >> bits) & 0xff;
		}
	}
	return bytes;
}

export function utf8Encode(text: string): Uint8Array {
	const out: number[] = [];
	for (const char of text) {
		let cp = char.codePointAt(0)!;
		if (cp >= 0xd800 && cp <= 0xdfff) cp = 0xfffd; // a lone surrogate
		if (cp < 0x80) out.push(cp);
		else if (cp < 0x800) out.push(0xc0 | (cp >> 6), 0x80 | (cp & 63));
		else if (cp < 0x10000) out.push(0xe0 | (cp >> 12), 0x80 | ((cp >> 6) & 63), 0x80 | (cp & 63));
		else out.push(0xf0 | (cp >> 18), 0x80 | ((cp >> 12) & 63), 0x80 | ((cp >> 6) & 63), 0x80 | (cp & 63));
	}
	return Uint8Array.from(out);
}

/** Invalid sequences become U+FFFD, as TextDecoder does without `fatal`. */
export function utf8Decode(bytes: Uint8Array): string {
	let out = '';
	for (let i = 0; i < bytes.length; ) {
		const b = bytes[i];
		let need = 0;
		let cp = 0;
		if (b < 0x80) cp = b;
		else if (b >= 0xc2 && b < 0xe0) (need = 1), (cp = b & 0x1f);
		else if (b >= 0xe0 && b < 0xf0) (need = 2), (cp = b & 0x0f);
		else if (b >= 0xf0 && b < 0xf5) (need = 3), (cp = b & 0x07);
		else {
			out += '\ufffd';
			i++;
			continue;
		}
		// The second byte has a narrower range after some leads (no overlongs, surrogates or > U+10FFFF).
		let lo = 0x80;
		let hi = 0xbf;
		if (b === 0xe0) lo = 0xa0;
		else if (b === 0xed) hi = 0x9f;
		else if (b === 0xf0) lo = 0x90;
		else if (b === 0xf4) hi = 0x8f;
		let used = 1;
		while (used <= need && i + used < bytes.length) {
			const c = bytes[i + used];
			if (c < (used === 1 ? lo : 0x80) || c > (used === 1 ? hi : 0xbf)) break;
			cp = (cp << 6) | (c & 0x3f);
			used++;
		}
		if (used <= need) {
			out += '\ufffd'; // the valid start of a sequence that broke off: one replacement
			i += used;
			continue;
		}
		out += String.fromCodePoint(cp);
		i += used;
	}
	return out;
}
