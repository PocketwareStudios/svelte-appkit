import assert from 'node:assert/strict';
import { test } from 'node:test';
import { ICONS } from '../src/icons-data.ts';

test('every icon is a PNG', () => {
	const names = Object.keys(ICONS);
	assert.ok(names.length > 50);
	for (const name of names) assert.equal(Buffer.from(ICONS[name], 'base64').subarray(1, 4).toString(), 'PNG', name);
});

test('the icons the apps need are there', () => {
	for (const name of ['menu', 'x', 'layout-dashboard', 'message-square', 'settings', 'log-out', 'smile']) assert.ok(name in ICONS, name);
});
