import type { StylePlugin } from '../src/style';

export interface SkeletonOptions {
	/** One of Skeleton's themes (`@skeletonlabs/skeleton/themes/<theme>`). Default `cerberus`. */
	theme?: string;
	/** More CSS for Tailwind: your own `@theme`, `@utility` or theme variables. */
	css?: string;
	/** Folders to look for class names in, relative to Vite's root. Default `['src']`. */
	content?: string[];
	/** Points per `rem`. Default 16; macOS text is usually smaller: 13 matches system controls. */
	rem?: number;
}

/**
 * Skeleton's classes and themes (and Tailwind's utilities) on native views. Needs `tailwindcss`,
 * `@tailwindcss/node` and `@skeletonlabs/skeleton` in the app.
 */
export function skeleton(options?: SkeletonOptions): StylePlugin;
export default skeleton;
