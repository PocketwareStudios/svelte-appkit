// Device features of the host, through its built-in native modules (svelte-appkit/modules).
//
//   import { keepScreenAwake } from 'svelte-appkit/device';
//   await keepScreenAwake(true);   // while hosting a session; false to let the screen sleep again
//   await copyText(code); await shareText(code); const pasted = await readText();
//
// iOS: UIApplication.isIdleTimerDisabled. macOS: a display-sleep power assertion. Android:
// FLAG_KEEP_SCREEN_ON on the activity's window. It lasts while the app is in front.

import { callNative, hasNativeModule } from './modules';

/** Is the screen module there (every svelte-appkit host registers it)? */
export const deviceAvailable = () => hasNativeModule('screen');

/**
 * Opens an http(s) or mailto: URL in the system's browser (or mail app). Resolves whether something
 * handled it; false where the host has no screen module. Other schemes are refused.
 */
export async function openUrl(url: string): Promise<boolean> {
	if (!hasNativeModule('screen')) return false;
	return (await callNative('screen', 'openUrl', url)) === true;
}

/** Puts text on the system clipboard. Resolves false where the host has no screen module. */
export async function copyText(text: string): Promise<boolean> {
	if (!hasNativeModule('screen')) return false;
	await callNative('screen', 'copyText', text);
	return true;
}

/**
 * The clipboard's text, or null when it holds none. iOS may show its "Allow Paste" prompt for text
 * from another app; Android 10+ answers null unless the app is in front.
 */
export async function readText(): Promise<string | null> {
	if (!hasNativeModule('screen')) return null;
	return ((await callNative('screen', 'readText')) as string | null) ?? null;
}

/**
 * Opens the system share sheet with some text (an invite code, a link). iOS and Android show their
 * sheet; macOS the share menu. Resolves whether it was shown / a target was picked (iOS tells a dismissed
 * sheet apart: false); false where the host has no screen module.
 */
export async function shareText(text: string): Promise<boolean> {
	if (!hasNativeModule('screen')) return false;
	return (await callNative('screen', 'shareText', text)) === true;
}

/** Stops (`true`) or allows (`false`) the screen going to sleep. Resolves false where the host has no such module. */
export async function keepScreenAwake(on = true): Promise<boolean> {
	if (!hasNativeModule('screen')) return false;
	await callNative('screen', 'keepAwake', on);
	return true;
}
