// Types for the native elements in .svelte files (see renderer.ts and NativeTree.swift).
//
// `box` is new. `text`, `button` and `input` already exist (SVG <text>, HTML <button>/<input>), and
// existing element types can't be replaced, only extended: their native attributes are added to
// the existing attribute types. Event handlers keep their DOM types; the native events carry
// `currentTarget.value` like the DOM does, so `e.currentTarget.value` works in both.

declare module 'svelte/elements' {
	interface NativeClass {
		/** Needs a styling engine: `svelteAppKit({ style })`. Attributes win over it. */
		class?: ClassValue | null;
	}

	interface NativeLayout {
		/** take the remaining space along the parent box's axis */
		grow?: boolean;
		width?: number;
		/** At most this wide, centered when its column is wider (a child of a column). */
		maxwidth?: number;
		height?: number;
	}

	export interface SvelteHTMLElements {
		/**
		 * A scrolling column, or with `direction="row"` a horizontally scrolling row. Give it `grow`
		 * or a `height`: it has no size of its own.
		 */
		scroll: NativeLayout & NativeClass & {
			children?: import('svelte').Snippet;
			/** `column` (default, scrolls vertically) or `row` (scrolls horizontally) */
			direction?: 'row' | 'column';
			/**
			 * `end`: start scrolled to the end, and follow the content as it grows unless the user
			 * scrolled away from the end (a chat log, newest last). Vertical scrolls only.
			 */
			stick?: 'end';
			gap?: number;
			padding?: number;
			align?: 'start' | 'center' | 'end' | 'fill';
			background?: string;
			radius?: number;
		};
		/** An on/off switch (NSSwitch / UISwitch). Put a `text` next to it for its label. */
		toggle: NativeLayout & NativeClass & {
			checked?: boolean;
			disabled?: boolean;
			/** flipped by the user: `e.currentTarget.checked` is the new state */
			onchange?: (e: { currentTarget: { checked: boolean } }) => void;
		};
		/** A horizontal slider (NSSlider / UISlider). Values snap to `step` (none: continuous). */
		slider: NativeLayout & NativeClass & {
			value?: number;
			/** default 0 */
			min?: number;
			/** default 100 */
			max?: number;
			step?: number;
			disabled?: boolean;
			/** while dragging: `e.currentTarget.value` */
			oninput?: (e: { currentTarget: { value: number } }) => void;
			/** once, when released */
			onchange?: (e: { currentTarget: { value: number } }) => void;
		};
		/**
		 * A panel drawn above the rest of the window, over a scrim: a popup menu, a side drawer, a sheet,
		 * a dialog. Mount it when it is open (`{#if open}`) and unmount it to close it. Its children lay
		 * out like a `box`'s (`direction`, `gap`, `padding`, `align`, `background`, `radius`, `width`,
		 * `height`). It is not part of its parent's layout: put it anywhere in the tree.
		 */
		overlay: NativeLayout & NativeClass & {
			children?: import('svelte').Snippet;
			/**
			 * Where the panel sits in the window (default `center`): `left` / `right` (a drawer: the full
			 * height, `width` wide), `top` / `bottom` (the full width, as high as its content or `height`),
			 * `center`, or `top-left` / `top-right` (a popup menu: `x` from the side and `y` from the top).
			 */
			edge?: 'left' | 'right' | 'top' | 'bottom' | 'center' | 'top-left' | 'top-right';
			/** distance from the window's side (`top-left` / `top-right`) */
			x?: number;
			/** distance from the window's top (`top-left` / `top-right`) */
			y?: number;
			/** the color behind the panel (`#rrggbb` or `#rrggbbaa`; default a dark veil; `none`: invisible) */
			scrim?: string;
			/** the scrim was tapped (or clicked): close the overlay */
			onclose?: () => void;
			direction?: 'row' | 'column';
			gap?: number;
			padding?: number;
			align?: 'start' | 'center' | 'end' | 'fill';
			background?: string;
			radius?: number;
		};
		box: NativeLayout & NativeClass & {
			/** The box is tappable (a tap on a button or an input inside it still goes to that): an icon and a label as one button, a card. */
			onclick?: (e: { currentTarget: unknown }) => void;
			children?: import('svelte').Snippet;
			/** `column` (default) or `row` */
			direction?: 'row' | 'column';
			gap?: number;
			padding?: number;
			/** cross-axis alignment; default: `fill` in a column, `center` in a row */
			align?: 'start' | 'center' | 'end' | 'fill';
			/** `#rrggbb` or `#rrggbbaa` */
			background?: string;
			radius?: number;
			/**
			 * Let the user reorder the children: press and hold one, drag it along the box's axis and drop
			 * it. The view only moves it while dragging and puts it back; `onreorder` says where it came
			 * from and was dropped (indices among the children), and the app reorders its own list (see
			 * `arrayMove` in `svelte-appkit/sortable`). Taps on buttons inside keep working.
			 */
			sortable?: boolean;
			onreorder?: (e: { currentTarget: { from: number; to: number } }) => void;
		};
	}

	// <text>
	interface SVGAttributes<T> extends NativeLayout {
		size?: number;
		weight?: 'regular' | 'medium' | 'semibold' | 'bold';
		/** at most this many lines, then an ellipsis (default: as many as it takes) */
		lines?: number;
		// `color` already exists: `#rrggbb`, or `secondary` / `accent` / `label` (system colors)
	}
	interface HTMLButtonAttributes extends NativeLayout {}
	// <webview>: a web view (WKWebView / android.webkit.WebView), for what needs the DOM: a score
	// renderer, lyrics. `src` (a URL) already exists; `html` is a page to show (`baseUrl`: what its
	// relative links resolve against), `name` is what `postToWebView` / `evaluateInWebView`
	// (svelte-appkit/webview) find it by. Give it `grow` or a `height`. The page sends strings with
	// `appkit.postMessage(string)`: `onmessage`, `e.currentTarget.data`. `onload` fires when the page
	// finished loading, `onerror` when it couldn't (`e.currentTarget.message`).
	interface HTMLWebViewAttributes extends NativeLayout {
		html?: string;
		baseUrl?: string;
		name?: string;
		onmessage?: (e: { currentTarget: { data: string } }) => void;
	}
	// <select>: a pop-up menu of strings (NSPopUpButton / UIMenu button / Spinner). No <option>
	// children: pass `options`. `value` is the selected option (default: the first), `disabled`, and
	// `onchange` fires once the user picks: `e.currentTarget.value` is the chosen option.
	interface HTMLSelectAttributes extends NativeLayout {
		options?: string[];
	}
	// <img>: `src` (data: or http(s) URL), `alt`, `width`, `height`; `onload` / `onerror`
	// (`e.currentTarget.naturalWidth` / `naturalHeight` after a load). `width`/`height` already exist.
	interface HTMLImgAttributes {
		/** `contain` (default: whole image, letterboxed), `cover` (fills, cropped), `fill` (stretched) */
		fit?: 'contain' | 'cover' | 'fill';
		/** draw the image's opaque pixels in this color (`#rrggbb[aa]`, `secondary`, `accent`, `label`, `light-dark(…)`): for icons (`svelte-appkit/icons`) */
		tint?: string;
		radius?: number;
		grow?: boolean;
	}
	// <textarea>: several lines of text. `value`, `placeholder`, `disabled`, `oninput` (each edit);
	// `rows` is its height in lines (default 3; it scrolls past that). Return adds a line; on the Mac, with
	// `enterkeyhint="send"`, it fires `onsubmit` instead (Shift+Return adds the line).
	interface HTMLTextareaAttributes extends NativeLayout {}
	// <input>: `value`, `placeholder`, `oninput` (each keystroke) and `onsubmit` (Return).
	// `type`: `password` hides the text (NSSecureTextField cell, isSecureTextEntry, a password
	// input type), `email` gets the email keyboard on iOS and Android; other types are plain text.
	interface HTMLInputAttributes extends NativeLayout {
		onsubmit?: import('svelte/elements').EventHandler<SubmitEvent, HTMLInputElement> | null;
	}
}

export {};
