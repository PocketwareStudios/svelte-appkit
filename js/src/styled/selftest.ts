// The self-test of the styled demo (./run.sh --styled --self-test <dir>): checks the sizes and colors
// the native views end up with. See ../selftest.ts for the driver; `appearance` and `hover` are extra.
const failures: string[] = [];
let log = '';
const test = <T = boolean>(command: string, arg: string | number = '') => globalThis.__native!.test!(command, arg) as T;
const settle = () => new Promise<void>((resolve) => setTimeout(resolve, 300));

function ok(success: unknown, message: string) {
	if (!success) failures.push(message);
}

let tree = '';
async function step(name: string) {
	await settle();
	tree = test<string>('tree');
	log += `── ${name}\n${tree}`;
	test('snapshot', name);
}

/** The line of the view showing `text`, parsed. */
function view(text: string) {
	const line = tree.split('\n').find((l) => l.includes(`"${text}"`)) ?? '';
	ok(line, `no view "${text}"`);
	const [, x, , width, height] = (/\[(-?\d+),(-?\d+) (\d+)×(\d+)\]/.exec(line) ?? []).map(Number);
	return { line, x, width, height, background: /background (#\w+)/.exec(line)?.[1], border: /border ([\d.]+) (#\w+)/.exec(line)?.slice(1) };
}

/** Android delivers the change later: waits for the outer box (surface 50 or 950) to follow. */
async function appearance(name: 'light' | 'dark') {
	ok(test('appearance', name), `no ${name} appearance`);
	const background = name === 'light' ? ' background #fcfcfc' : ' background #121212';
	const isDone = () => test<string>('tree').split('\n')[1].endsWith(background);
	for (let i = 0; i < 50 && !isDone(); i++) await new Promise<void>((resolve) => setTimeout(resolve, 100));
	ok(isDone(), `the app didn't turn ${name}`);
}

async function run() {
	await appearance('light');
	await step('1-light');
	const filled = view('Filled 0');
	ok(filled.background, 'the filled button has no background');
	ok(view('Large').height > filled.height && filled.height > view('Small').height, 'btn-lg > btn > btn-sm');
	ok(!view('System').background && !view('System').border, 'a button without a class keeps the system look');
	ok(view('Outlined').border?.[0] === '1.0', 'the outlined button has a border');
	ok(view('Badge').background, 'a text has a background');
	ok(view('Badge').width > view('Badge').height, 'the badge fits its text on one line');
	ok(tree.split('\n').filter((l) => l.includes('<input>') && l.includes('border 1.0')).length === 2, 'two styled inputs have a border');
	ok(tree.includes('"••••" password background'), 'the password field is styled, and hidden');
	ok(view('Bigger').height > view('Inherits').height, 'text-2xl on its own class');
	ok(view('Attribute wins').height > view('Bigger').height, 'the size attribute beats the class');
	const inputs = tree.split('\n').filter((l) => l.includes('<input>')).map((l) => l.trim());
	const across = (line: string) => /\[(\d+),\d+ (\d+)×/.exec(line)?.slice(1).join();
	const cardLine = tree.split('\n').find((l) => l.includes('<box>') && l.includes('border 1.0')) ?? '';
	ok(across(inputs[0]) === across(cardLine), `styled inputs line up with the card (${inputs[0]})`);
	// The card hugs its content: 16 of padding above the first child and below the last (+1 for rounding).
	const lines = tree.split('\n');
	const rows = lines.slice(lines.indexOf(cardLine) + 1).filter((l) => /^      <box>/.test(l));
	const [, y, height] = (/,(\d+) \d+×(\d+)\]/.exec(rows[1]) ?? []).map(Number);
	const bottom = view('A card with a border') && Number(/×(\d+)\]/.exec(cardLine)?.[1]) - y - height;
	ok(Math.abs(bottom - 16) <= 1, `no extra space at the end of the card (${bottom})`);
	const [left, right] = [view('Left'), view('Right')];
	ok(right.x - left.x > 250, `justify-between spreads (${left.x}, ${right.x})`);
	const card = tree.split('\n').find((l) => l.includes('border 1.0') && l.includes('<box>')) ?? '';
	ok(card, 'the card has a border');

	// The driver finds styled inputs by placeholder, and typing reaches Svelte.
	ok(test('focus', 'Name') && test('type', 'Alice'), 'typing in a styled input');
	ok(test('focus', 'Secret') && test('type', '123456'), 'typing in a styled password input');
	await step('1b-typed');
	ok(tree.includes('"Alice" background') && tree.includes('"••••••" password background'), 'typed text shows in the styled inputs');

	// Same views, other colors: the host switches by itself.
	await appearance('dark');
	await step('2-dark');
	const darkCard = tree.split('\n').find((l) => l.includes('border 1.0') && l.includes('<box>')) ?? '';
	ok(darkCard && darkCard !== card, 'the card changes color in dark mode');
	ok(view('Tonal').background !== undefined, 'tonal in dark mode');

	await appearance('light');
	ok(test('hover', 'Filled 0'), 'no button to hover');
	await step('3-hover');
	ok(/hover/.test(view('Filled 0').line), 'the hover color shows');
	test('hover', '');

	// A class that changes, and text that inherits from it.
	ok(test('click', 'Toggle'), 'no Toggle');
	ok(test('click', 'Filled 0'), 'no Filled');
	await step('4-toggled');
	view('Filled 1');
	const toggled = tree.split('\n');
	const inherits = toggled.findIndex((l) => l.includes('"Inherits"'));
	const before = log.split('── ')[1].split('\n');
	const beforeLine = before.findIndex((l) => l.includes('"Inherits"'));
	ok(toggled[inherits - 1] !== before[beforeLine - 1], 'the box repaints when its class changes');

	test('appearance', 'auto');
	log += failures.length ? `FAIL\n${failures.join('\n')}\n` : 'PASS\n';
	test('finish', log);
}

globalThis.__runSelfTest = () => void run();
