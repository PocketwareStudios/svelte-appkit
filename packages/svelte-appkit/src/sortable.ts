// Helpers for a `sortable` box (see elements.d.ts): its native view lets the user press, hold and drag a
// child, then fires `onreorder` with where it came from and where it was dropped. The view moves the child
// only while dragging and puts it back: the app reorders its own list, and Svelte moves the nodes.

/** The list with the item at `from` moved to index `to` (a copy; the same list's contents when nothing moves or an index is out of range). */
export function arrayMove<T>(list: readonly T[], from: number, to: number): T[] {
	const out = [...list];
	if (!Number.isInteger(from) || !Number.isInteger(to) || from < 0 || to < 0 || from >= out.length || to >= out.length || from === to) return out;
	out.splice(to, 0, out.splice(from, 1)[0]!);
	return out;
}

/**
 * Where a dragged child lands: the number of the other children whose centre is before the dragged one's
 * centre. `centres` are every child's centre along the box's axis, `from` the dragged child's index.
 * The native views use this same rule.
 */
export function dropIndex(centres: readonly number[], from: number, draggedCentre: number): number {
	return centres.filter((c, i) => i !== from && c < draggedCentre).length;
}
