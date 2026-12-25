import { test } from 'node:test';
import assert from 'node:assert/strict';
import { arrayMove, dropIndex } from '../src/sortable.ts';

test('arrayMove moves one item, copies, and ignores impossible moves', () => {
	const list = ['a', 'b', 'c', 'd'];
	assert.deepEqual(arrayMove(list, 0, 2), ['b', 'c', 'a', 'd']);
	assert.deepEqual(arrayMove(list, 3, 0), ['d', 'a', 'b', 'c']);
	assert.deepEqual(arrayMove(list, 1, 1), list);
	assert.deepEqual(arrayMove(list, -1, 2), list);
	assert.deepEqual(arrayMove(list, 1, 9), list);
	assert.deepEqual(arrayMove(list, 1.5, 2), list);
	assert.deepEqual(list, ['a', 'b', 'c', 'd']); // untouched
});

test('dropIndex counts the other centres before the dragged one', () => {
	const centres = [20, 60, 100, 140]; // four rows 40 high
	assert.equal(dropIndex(centres, 0, 20), 0); // not moved
	assert.equal(dropIndex(centres, 0, 105), 2); // dragged the first row down past the third's centre
	assert.equal(dropIndex(centres, 3, 10), 0); // the last row to the top
	assert.equal(dropIndex(centres, 1, 61), 1);
	assert.equal(dropIndex(centres, 2, 500), 3);
});

test('dropIndex and arrayMove agree: dropping row `from` where dropIndex says gives that row at that index', () => {
	const rows = ['a', 'b', 'c', 'd', 'e'];
	const centres = rows.map((_, i) => i * 40 + 20);
	for (let from = 0; from < rows.length; from++) {
		for (const draggedCentre of [0, 35, 75, 115, 155, 400]) {
			const to = dropIndex(centres, from, draggedCentre);
			assert.equal(arrayMove(rows, from, to)[to], rows[from]);
		}
	}
});
