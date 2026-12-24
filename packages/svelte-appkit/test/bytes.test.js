// base64 and UTF-8 helpers (src/bytes.ts) against Node's Buffer and TextDecoder.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { base64Decode, base64Encode, utf8Decode, utf8Encode } from '../src/bytes.ts';

const all = Uint8Array.from({ length: 256 }, (_, i) => i);

test('base64 matches Buffer for every length and every byte value', () => {
	for (let n = 0; n < 12; n++) {
		const bytes = all.slice(n, n + 11);
		assert.equal(base64Encode(bytes), Buffer.from(bytes).toString('base64'));
		assert.deepEqual([...base64Decode(base64Encode(bytes))], [...bytes]);
	}
	assert.deepEqual([...base64Decode(base64Encode(all))], [...all]);
});

test('base64Decode ignores whitespace and missing padding', () => {
	assert.deepEqual([...base64Decode('aGk=\n')], [104, 105]);
	assert.deepEqual([...base64Decode('aGk')], [104, 105]);
});

test('UTF-8 encode and decode round trip, and match Buffer', () => {
	for (const text of ['', 'abc', 'Café ✓', '😀 x 𝒳', 'a\u0000b']) {
		assert.deepEqual([...utf8Encode(text)], [...Buffer.from(text)]);
		assert.equal(utf8Decode(utf8Encode(text)), text);
	}
});

test('invalid UTF-8 decodes to U+FFFD exactly as TextDecoder does', () => {
	const cases = [
		[0xff], [0xc3], [0xe2, 0x82], [0xc0, 0x80], [0xed, 0xa0, 0x80], [0x41, 0xf0, 0x9f, 0x98],
		[0xf4, 0x90, 0x80, 0x80], [0xe0, 0x80, 0x80], [0x80], [0xc3, 0x28], [0x61, 0xe2, 0x82, 0xac, 0x62]
	];
	for (const bytes of [...cases.map((c) => Uint8Array.from(c)), all]) {
		assert.equal(utf8Decode(bytes), new TextDecoder().decode(bytes), String([...bytes].slice(0, 6)));
	}
});
