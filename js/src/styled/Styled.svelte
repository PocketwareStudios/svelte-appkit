<script lang="ts">
	let on = $state(false);
	let name = $state('');
	let clicks = $state(0);
</script>

<box class="bg-surface-50-950 p-4 gap-3" grow>
	<text class="h4">Skeleton, natively</text>

	<box class="card bg-surface-100-900 border border-surface-200-800 p-4 gap-2">
		<text class="text-surface-600-400 text-sm">A card with a border</text>
		<box class="flex gap-2">
			<button class="btn preset-filled-primary-500" onclick={() => clicks++}>Filled {clicks}</button>
			<button class="btn preset-tonal">Tonal</button>
			<button class="btn preset-outlined-primary-500">Outlined</button>
			<button class="btn preset-filled-primary-500" disabled>Off</button>
		</box>
		<box class="flex gap-2">
			<button class="btn btn-sm preset-filled-success-500">Small</button>
			<button class="btn btn-lg preset-filled-error-500">Large</button>
			<text class="badge preset-filled-warning-500">Badge</text>
			<button>System</button>
		</box>
	</box>

	<input class="input" placeholder="Name" value={name} oninput={(e) => (name = e.currentTarget.value)} />
	<input class="input" type="password" placeholder="Secret" value="1234" />
	<input placeholder="System field" />

	<!-- The text takes the color and size of the box around it; its own class wins. -->
	<box class={['card p-3 gap-1 text-sm', on ? 'preset-filled-tertiary-500' : 'preset-tonal']}>
		<text>Inherits</text>
		<text class="text-2xl">Bigger</text>
		<text size={30} class="text-sm">Attribute wins</text>
	</box>

	<box class="flex justify-between">
		<text>Left</text>
		<button class="btn btn-sm preset-tonal-primary rounded-full" onclick={() => (on = !on)}>Toggle</button>
		<text>Right</text>
	</box>
	<box grow />
</box>
