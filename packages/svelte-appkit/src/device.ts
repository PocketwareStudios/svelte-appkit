// Device features of the host, through its built-in native modules (svelte-appkit/modules).
//
//   import { keepScreenAwake } from 'svelte-appkit/device';
//   await keepScreenAwake(true);   // while hosting a session; false to let the screen sleep again
//   await copyText(code); await shareText(code); const pasted = await readText();
//
// iOS: UIApplication.isIdleTimerDisabled. macOS: a display-sleep power assertion. Android:
// FLAG_KEEP_SCREEN_ON on the activity's window. It lasts while the app is in front.

import { callNative, hasNativeModule, onNativeEvent } from './modules';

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

/**
 * Makes this app light or dark, or follows the system again (`system`). Every svelte-appkit host handles
 * its native views' colors (`label`, `secondary`, `light-dark(…)`, the system controls). Resolves whether it
 * could: false where the host has no screen module, and on Android before 12.
 */
export async function setAppearance(mode: 'light' | 'dark' | 'system'): Promise<boolean> {
	if (!hasNativeModule('screen')) return false;
	return (await callNative('screen', 'setAppearance', mode)) === true;
}

/** Whether the app is shown dark now (its own choice, else the system's). Null where the host can't say: only the Mac does so far. */
export async function isDark(): Promise<boolean | null> {
	if (!hasNativeModule('screen')) return null;
	try {
		return (await callNative('screen', 'isDark')) === true;
	} catch {
		return null;
	}
}

/** Stops (`true`) or allows (`false`) the screen going to sleep. Resolves false where the host has no such module. */
export async function keepScreenAwake(on = true): Promise<boolean> {
	if (!hasNativeModule('screen')) return false;
	await callNative('screen', 'keepAwake', on);
	return true;
}

/**
 * Android: keeps the app running while it hosts something (a server on the local network) and the user is in
 * another app or the phone is locked: a foreground service with an ongoing notification (`title`, `text`)
 * that has a Stop button, plus a wake lock and a Wi-Fi lock. `keepRunning(false)` ends it. Resolves false
 * where the host has no such module (iOS and macOS: iOS suspends apps in the background, there is no equivalent).
 * Start it while the app is in front: Android refuses to start one from the background. The app should also
 * call `KeepRunning.stop(context)` when its activity is destroyed (see KeepRunning.kt). On Android 13+ the
 * notification only shows once the app has the notification permission.
 */
export async function keepRunning(on = true, notice: { title?: string; text?: string } = {}): Promise<boolean> {
	if (!hasNativeModule('background')) return false;
	if (on) await callNative('background', 'start', notice.title ?? '', notice.text ?? '');
	else await callNative('background', 'stop');
	return true;
}

/** Called when the user presses Stop on the keep-running notification. Returns the function that stops listening. */
export const onKeepRunningStopped = (listener: () => void) => onNativeEvent('background', 'stopped', listener);
