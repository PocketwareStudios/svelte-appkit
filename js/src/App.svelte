<script lang="ts">
	import logo from './logo';
	import { iconSrc } from 'svelte-appkit/icons';

	let count = $state(0);
	let seconds = $state(0);
	let draft = $state('');
	let nextId = 1;
	let todos = $state<{ id: number; text: string }[]>([]);
	let logoInfo = $state('logo loading');
	let showCounter = $state(true);
	let textSize = $state(15);
	let savedSize = $state(15); // set on release (onchange), unlike textSize (oninput)
	let lockCode = $state('2468');
	let note = $state('');
	let sortOrder = $state('Newest');
	let logLines = $state<string[]>([]);
	let drawerOpen = $state(false);
	let drawerTaps = $state(0);
	// A webview: the page tells the app it is ready, and answers what the app posts to it.
	let webLog = $state('waiting');
	const probePage = `<!doctype html><meta name=viewport content="width=device-width"><body style="margin:0;font:12px sans-serif;color:gray">web view
<script>
appkit.postMessage('ready');
window.addEventListener('message', function (e) { appkit.postMessage('pong: ' + e.data); });
<\/script>`;

	$effect(() => {
		const timer = setInterval(() => seconds++, 1000);
		return () => clearInterval(timer);
	});

	function add() {
		const text = draft.trim();
		if (!text) return;
		todos.push({ id: nextId++, text });
		draft = '';
	}

	function addMany() {
		for (let i = 1; i <= 20; i++) todos.push({ id: nextId++, text: `Item ${i}` });
	}

	function remove(id: number) {
		todos = todos.filter((t) => t.id !== id);
	}
</script>

<box gap={12} padding={20} grow>
	<!-- The logo and the counter's switch share a row: the self-test window is short. -->
	<box direction="row" gap={12} align="center">
		<img
			src={logo}
			alt="Logo"
			width={48}
			height={48}
			radius={10}
			onload={(e) => {
				const img = e.currentTarget as HTMLImageElement;
				logoInfo = `logo ${img.naturalWidth}×${img.naturalHeight}`;
			}}
			onerror={() => (logoInfo = 'logo failed')}
		/>
		<toggle checked={showCounter} onchange={(e) => (showCounter = e.currentTarget.checked)} />
		<text grow>Show the counter</text>
	</box>
	{#if showCounter}
		<box direction="row" gap={8} align="center">
			<button onclick={() => count--}>−</button>
			<text size={16} weight="medium">Count: {count}</text>
			<button onclick={() => count++}>+</button>
			{#if count !== 0}
				<text color={count > 0 ? 'accent' : '#c0392b'}>{count > 0 ? 'Positive' : 'Negative'}</text>
			{/if}
		</box>
	{/if}

	<box direction="row" gap={8} align="center">
		<input
			placeholder="New to-do"
			value={draft}
			oninput={(e) => (draft = e.currentTarget.value)}
			onsubmit={add}
			grow
		/>
		<button onclick={add}>Add</button>
		<button onclick={addMany}>Add 20</button>
	</box>

	<box direction="row" gap={8} align="center">
		<text>Lock code</text>
		<input type="password" placeholder="Code" value={lockCode} oninput={(e) => (lockCode = e.currentTarget.value)} grow />
		<text color="secondary">{lockCode.length} digits</text>
	</box>

	<box direction="row" gap={8} align="center">
		<textarea rows={1} placeholder="A note (Return adds a line)" value={note} oninput={(e) => (note = e.currentTarget.value)} grow />
		<text color="secondary">{note.length} chars</text>
	</box>

	<box direction="row" gap={8} align="center">
		<text>Text size {textSize}{textSize === savedSize ? '' : ' …'}</text>
		<slider
			min={11}
			max={28}
			step={1}
			value={textSize}
			oninput={(e) => (textSize = e.currentTarget.value)}
			onchange={(e) => (savedSize = e.currentTarget.value)}
			grow
		/>
		<text>Sorted: {sortOrder}</text>
		<select options={['Newest', 'Oldest']} value={sortOrder} onchange={(e) => (sortOrder = e.currentTarget.value)} />
	</box>

	<!-- The list scrolls; the footer below stays on screen. -->
	<scroll gap={6} grow>
		{#each todos as todo (todo.id)}
			<box direction="row" gap={8} align="center" padding={6} background="#8e8e9333" radius={6}>
				<text grow size={textSize}>{todo.text}</text>
				<button onclick={() => remove(todo.id)}>Remove</button>
			</box>
		{:else}
			<text color="secondary">Nothing to do.</text>
		{/each}
	</scroll>

	<!-- stick="end": a log that follows its newest line. -->
	<box direction="row" gap={8} align="center">
		<button onclick={() => logLines.push(`Line ${logLines.length + 1}`)}>Log line</button>
		<button onclick={() => (drawerOpen = true)}>Open drawer</button>
		<scroll stick="end" height={36} grow>
			{#each logLines as line (line)}
				<text size={12}>{line}</text>
			{/each}
		</scroll>
	</box>

	<!-- direction="row": scrolls horizontally. -->
	<scroll direction="row" gap={6} height={32}>
		{#each Array.from({ length: 16 }, (_, i) => i + 1) as n (n)}
			<box padding={6} background="#8e8e9333" radius={6}><text size={12}>Chip {n}</text></box>
		{/each}
	</scroll>

	<!-- webview: DOM content, with strings both ways. -->
	<box direction="row" gap={8} align="center">
		<text size={12}>Web: {webLog}</text>
		<webview name="probe" html={probePage} height={20} grow onmessage={(e) => (webLog = e.currentTarget.data)} />
	</box>

	<!-- overlay: a drawer above the window's content; its scrim closes it. -->
	{#if drawerOpen}
		<overlay edge="right" width={200} padding={12} gap={8} background="#2b2b30" onclose={() => (drawerOpen = false)}>
			<!-- an icon from the set, tinted -->
			<box direction="row" gap={8} align="center" onclick={() => drawerTaps++}>
				<img src={iconSrc('menu')} tint="#ffffff" width={20} height={20} alt="Menu icon" />
				<text color="#ffffff">Drawer open</text>
			</box>
			<text color="#ffffff" size={12}>Taps: {drawerTaps}</text>
			<button onclick={() => (drawerOpen = false)}>Close drawer</button>
		</overlay>
	{/if}

	<text color="secondary" size={11}>{todos.length} to-do(s) · running for {seconds}s · {logoInfo}</text>
</box>
