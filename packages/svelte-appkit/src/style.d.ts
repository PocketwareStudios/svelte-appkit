// The contract between a styling engine and the native views. An engine turns an element's `class`
// into a NativeStyle; the renderer merges it with the element's attributes (which win) and sends the
// result to the host. Neither the renderer nor the hosts know where the classes come from, so
// changing engines is one line in vite.config.ts: `svelteAppKit({ style: ... })`.

/** Resolved values only, in points. A color is `#rrggbb[aa]`, or `light-dark(#…, #…)`: the host follows the system. */
export interface NativeStyle {
	// Containers
	direction?: 'row' | 'column';
	gap?: number;
	align?: 'start' | 'center' | 'end' | 'fill';
	justify?: 'start' | 'center' | 'end' | 'between';
	// Any element
	/** One number, or "top right bottom left". */
	padding?: number | string;
	grow?: boolean;
	width?: number;
	height?: number;
	background?: string;
	borderWidth?: number;
	borderColor?: string;
	/** Clamped to half the view's smaller side: a large number is a pill. */
	radius?: number;
	/** 0–1 */
	opacity?: number;
	/** Buttons: the background while the pointer is over it. */
	hoverBackground?: string;
	/** Inputs. */
	placeholderColor?: string;
	// Text: inherited by the text inside a container
	color?: string;
	size?: number;
	weight?: 'regular' | 'medium' | 'semibold' | 'bold';
	textAlign?: 'start' | 'center' | 'end';
}

export interface StyleEngine {
	/** Called for each element with a `class`. Keep it fast: the renderer doesn't cache. */
	resolve(classes: string, element: string, state: { disabled: boolean }): NativeStyle;
}

/** A styling engine's build side: what `svelteAppKit({ style })` takes. */
export interface StylePlugin {
	name: string;
	/** Returns the source of an ES module whose default export is a StyleEngine. Runs at each build. */
	load(context: {
		/** Vite's root: the app's folder. */
		root: string;
		warn(message: string): void;
		/** Rebuild when this file changes (`vite build --watch`). */
		watch(file: string): void;
	}): string | Promise<string>;
}
