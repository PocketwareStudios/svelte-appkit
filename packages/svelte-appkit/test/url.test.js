// URL and URLSearchParams (src/url.ts) against Node's own.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { URL as Polyfill, URLSearchParams as PolyfillParams } from '../src/url.ts';

const FIELDS = ['href', 'protocol', 'username', 'password', 'host', 'hostname', 'port', 'origin', 'pathname', 'search', 'hash'];

const cases = [
	['https://example.com'],
	['HTTPS://User:Pa ss@EXAMPLE.com:443/a/./b/../c?q=1&r=a b#frag ment'],
	['http://example.com:8080/x y/é?é=1#é'],
	['/path?x=1', 'https://a.com/b/c'], ['d/e', 'https://a.com/b/c'], ['../d', 'https://a.com/b/c/e'],
	['?z', 'https://a.com/b?y#h'], ['#only', 'https://a.com/b?y#h'], ['//other.org/p', 'https://a.com/b'],
	['http://127.0.0.1:8787/hello'], ['ws://localhost:1/ws'], ['file:///tmp/a%20b.txt'],
	['data:text/plain;base64,aGk='], ['mailto:a@b.c'], ['https://a.com/a//b/'], ['https://a.com/%7Efoo'],
	['https://a.com?x=1'], ['https://a.com/p?'], ['https://a.com/p#'], ['custom://host/path?q'],
	['http://a.com/a/b/..'], ['http://a.com/a/b/.'], ['http://a.com/..//x'], ['https://a.com:80/'],
	['http://a.com:80/'], ["https://a.com/p?q='x'"], ['  https://a.com/ '], ['https://[::1]:3000/x'],
	['https://a.com\\b\\c'], ['blabla-sync://x/y']
];

test('parses and resolves like the platform URL', () => {
	for (const [input, base] of cases) {
		const expected = new URL(input, base);
		const actual = new Polyfill(input, base);
		for (const field of FIELDS) assert.equal(actual[field], expected[field], `${input} | ${base} .${field}`);
	}
});

test('rejects what the platform URL rejects', () => {
	for (const input of ['', 'http://', 'nope', 'http://a b/', 'http://a.com:99999/']) {
		assert.throws(() => new Polyfill(input), TypeError, input);
		assert.equal(Polyfill.canParse(input), false);
	}
	assert.equal(Polyfill.canParse('/x', 'https://a.com'), true);
});

test('URLSearchParams parses, serialises and edits like the platform one', () => {
	const query = 'a=1&b=%C3%A9+x&a=2&c&=e&d=%zz&f=%F0%9F%98%80';
	const expected = new URLSearchParams(query);
	const actual = new PolyfillParams(query);
	assert.deepEqual([...actual], [...expected]);
	assert.deepEqual(actual.getAll('a'), expected.getAll('a'));
	for (const params of [expected, actual]) {
		params.append('z', 'a b&c=d/é*~');
		params.set('a', '9');
		params.delete('c');
		params.sort();
	}
	assert.equal(actual.toString(), expected.toString());
	assert.equal(actual.size, expected.size);
	assert.equal(new PolyfillParams({ x: '1', y: 'é' }).toString(), new URLSearchParams({ x: '1', y: 'é' }).toString());
	assert.equal(new PolyfillParams([['x', '1'], ['x', '2']]).toString(), 'x=1&x=2');
});

test('searchParams and the URL stay linked, and setters match', () => {
	const expected = new URL('https://a.com/p?x=1');
	const actual = new Polyfill('https://a.com/p?x=1');
	for (const url of [expected, actual]) {
		url.searchParams.append('y', 'a b');
		url.searchParams.delete('x');
	}
	assert.equal(actual.href, expected.href);
	for (const url of [expected, actual]) {
		url.search = '?q=é';
		url.hash = 'h h';
		url.pathname = '/a b';
		url.port = '8080';
	}
	assert.equal(actual.href, expected.href);
	assert.equal(actual.searchParams.get('q'), 'é');
});
