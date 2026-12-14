<script lang="ts">
	let count = $state(0);
	let seconds = $state(0);
	let draft = $state('');
	let nextId = 1;
	let todos = $state<{ id: number; text: string }[]>([]);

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
	<text size={22} weight="bold">Svelte on AppKit</text>
	<text color="secondary">Native views, driven by a Svelte custom renderer.</text>

	<box direction="row" gap={8} align="center">
		<button onclick={() => count--}>−</button>
		<text size={16} weight="medium">Count: {count}</text>
		<button onclick={() => count++}>+</button>
	</box>
	{#if count !== 0}
		<text color={count > 0 ? 'accent' : '#c0392b'}>{count > 0 ? 'Positive' : 'Negative'}</text>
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

	<!-- The list scrolls; the footer below stays on screen. -->
	<scroll gap={6} grow>
		{#each todos as todo (todo.id)}
			<box direction="row" gap={8} align="center" padding={6} background="#8e8e9333" radius={6}>
				<text grow>{todo.text}</text>
				<button onclick={() => remove(todo.id)}>Remove</button>
			</box>
		{:else}
			<text color="secondary">Nothing to do.</text>
		{/each}
	</scroll>

	<text color="secondary" size={11}>{todos.length} to-do(s) · running for {seconds}s</text>
</box>
