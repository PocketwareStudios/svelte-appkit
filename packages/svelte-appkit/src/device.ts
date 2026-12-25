// Device features of the host, through its built-in native modules (svelte-appkit/modules).
//
//   import { keepScreenAwake } from 'svelte-appkit/device';
//   await keepScreenAwake(true);   // while hosting a session; false to let the screen sleep again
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

/** Stops (`true`) or allows (`false`) the screen going to sleep. Resolves false where the host has no such module. */
export async function keepScreenAwake(on = true): Promise<boolean> {
	if (!hasNativeModule('screen')) return false;
	await callNative('screen', 'keepAwake', on);
	return true;
}
