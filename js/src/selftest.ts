// The self-test, shared by every platform: clicks through App.svelte with the host's real controls,
// checks the native view tree after each step, saves a snapshot per step and ends with PASS or FAIL.
//
// A host starts it by calling `__runSelfTest()` after the bundle has run. It drives the native side
// through one synchronous call, `__native.test(command, arg)`, which each platform implements with
// its own driver (AppKitTestDriver, UIKitTestDriver, SelfTest.kt):
//
//   click(title) type(text) submit() flipToggle() scrollToEnd() slide(value) release()  → boolean
//   inputValue() → string | null      tree() → the native view tree as text (`<kind> [x,y w×h] ...`)
//   visible(text) → is a label containing text entirely on screen, not clipped by a scroll view?
//   scrollMetrics() → '{"visible":…,"content":…}' | ''   (the first scroll, in points/dp)
//   snapshot(name) → saves <name>.png         finish(log) → writes tree.txt and ends the test run

type Command =
	| 'click' | 'type' | 'submit' | 'inputValue' | 'tree' | 'snapshot' | 'visible' | 'scrollMetrics'
	| 'scrollToEnd' | 'flipToggle' | 'slide' | 'release' | 'finish';

declare global {
	var __runSelfTest: () => void;
}

/** Time for the renderer's flush and the native layout pass before checking. */
const SETTLE_MS = 300;
const STEP_MS = 700;

const failures: string[] = [];
let log = '';

function test<T = boolean>(command: Command, arg?: string | number): T {
	const run = globalThis.__native?.test;
	if (!run) throw new Error('this host has no self-test driver (__native.test)');
	return run(command, arg ?? '') as T;
}

function ok(success: unknown, message: string) {
	if (!success) failures.push(message);
}

const sleep = (ms: number) => new Promise<void>((resolve) => setTimeout(resolve, ms));

/**
 * One native interaction, then a turn of the event loop, as between two real taps: Svelte and the
 * renderer flush before the next one. (Without it, "type, then Add" in one call would batch both,
 * and Svelte would see the input's value go from '' to '' and send nothing.)
 */
async function act(command: Command, arg: string | number | undefined, failure: string) {
	ok(test(command, arg), failure);
	await sleep(30);
}

const click = (title: string) => act('click', title, `no button "${title}"`);

const steps: [name: string, action: () => Promise<void> | void, check: (step: Check) => void][] = [
	['1-initial', () => {}, (c) => {
		c.expect('"Count: 0"'); c.expect('"Nothing to do."'); c.absent('Positive');
		// The logo: decoded natively, then Svelte's onload handler wrote its size in the footer.
		c.expect('<img> '); c.expect('loaded 64×64'); c.expect('· logo 64×64"');
		c.expect('<toggle> '); c.expect('] checked');
		c.expect('<slider> '); c.expect('] value 15'); c.expect('"Text size 15"');
	}],
	['2-plus-twice', async () => { await click('+'); await click('+'); }, (c) => {
		c.expect('"Count: 2"'); c.expect('"Positive"');
	}],
	['3-two-todos', async () => {
		await act('type', 'Buy milk', 'type'); await click('Add');
		await act('type', 'Call the choir', 'type'); await act('submit', undefined, 'submit');
	}, (c) => {
		c.expect('"Buy milk"'); c.expect('"Call the choir"'); c.absent('Nothing to do.');
		c.expect('"2 to-do(s)');
		c.ok(test<string | null>('inputValue') === '', 'input not cleared');
	}],
	['4-removed-first', () => click('Remove'), (c) => {
		c.absent('"Buy milk"'); c.expect('"Call the choir"'); c.expect('"1 to-do(s)');
	}],
	['5-minus-three', async () => { await click('−'); await click('−'); await click('−'); }, (c) => {
		c.expect('"Count: -1"'); c.expect('"Negative"');
	}],
	['6-twenty-more', () => click('Add 20'), (c) => {
		c.expect('"Item 20"'); c.expect('"21 to-do(s)');
		const json = test<string>('scrollMetrics');
		if (json) {
			const m = JSON.parse(json) as { visible: number; content: number };
			c.ok(m.content > m.visible + 1, `list doesn't overflow its scroll view (${json})`);
			c.ok(m.visible > 40, `scroll view has no room (${json})`);
		} else {
			c.ok(false, 'no scroll view');
		}
		// The footer sits below the scroll view and stays on screen; the end of the list doesn't.
		c.ok(test('visible', '21 to-do(s)'), 'footer pushed off screen');
		c.ok(test('visible', 'Call the choir'), 'first item hidden');
		c.ok(!test('visible', 'Item 20'), 'last item visible before scrolling');
	}],
	['7-scrolled-to-end', () => act('scrollToEnd', undefined, 'no scroll view'), (c) => {
		c.ok(test('visible', 'Item 20'), 'last item not visible after scrolling');
		c.ok(!test('visible', 'Call the choir'), 'first item still visible after scrolling');
		c.ok(test('visible', '21 to-do(s)'), 'footer pushed off screen');
	}],
	// Native switch → onchange → Svelte state → {#if} removes the counter's views.
	['8-counter-hidden', () => act('flipToggle', undefined, 'no toggle'), (c) => {
		c.expect('] unchecked'); c.absent('Count:'); c.absent('"Negative"');
	}],
	// Recreated from Svelte state: the count survived while hidden.
	['9-counter-shown', () => act('flipToggle', undefined, 'no toggle'), (c) => {
		c.expect('] checked'); c.expect('"Count: -1"'); c.expect('"Negative"');
	}],
	// Snapped to step 1 natively; oninput ran, onchange not yet (hence the "…").
	['10-slider-dragged', () => act('slide', 21.6, 'no slider'), (c) => {
		c.expect('] value 22'); c.expect('"Text size 22 …"');
	}],
	['11-slider-released', () => act('release', undefined, 'no slider'), (c) => {
		c.expect('] value 22'); c.expect('"Text size 22"');
	}]
];

interface Check {
	expect(fragment: string): void;
	absent(fragment: string): void;
	ok(success: unknown, message: string): void;
}

function capture(name: string, check: (c: Check) => void) {
	const tree = test<string>('tree');
	log += `── ${name}\n${tree}`;
	check({
		expect: (fragment) => ok(tree.includes(fragment), `${name}: missing ${fragment}`),
		absent: (fragment) => ok(!tree.includes(fragment), `${name}: unexpected ${fragment}`),
		ok: (success, message) => ok(success, `${name}: ${message}`)
	});
	test('snapshot', name);
}

globalThis.__runSelfTest = async () => {
	try {
		await sleep(1000); // the first frame, and the logo's decode
		for (const [name, action, check] of steps) {
			await action();
			await sleep(SETTLE_MS);
			capture(name, check);
			await sleep(STEP_MS - SETTLE_MS);
		}
	} catch (error) {
		failures.push(`self-test crashed: ${error}`);
	}
	log += failures.length ? `\nFAIL\n${failures.map((f) => `- ${f}`).join('\n')}\n` : '\nPASS\n';
	test('finish', log);
};

export {};
