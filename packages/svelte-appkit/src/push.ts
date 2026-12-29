// Push notification registration, where the host registered a `push` native module
// (svelte-appkit/modules): built in on iOS (APNs), and for Android an app registers its own, since
// Firebase Cloud Messaging needs the app's Firebase project (see the README). Not on macOS.
//
//   import { pushAvailable, registerForPush, onPushToken } from 'svelte-appkit/push';
//   if (pushAvailable()) {
//     const { platform, token } = await registerForPush(); // asks the user for permission
//     await fetch(`${server}/devices`, { method: 'POST', body: JSON.stringify({ platform, token }) });
//     const off = onPushToken(({ token }) => { /* the token changed: tell your backend */ });
//     const stop = onNotificationTap((data) => { /* the user tapped a notification: its custom keys */ });
//   }
//
// `platform` is 'apns' or 'fcm': your backend sends the push to the matching service. It rejects with
// a NativeModuleError: code 'denied' (the user refused notifications) or 'register' (the service
// refused: see the message, e.g. the app lacks the Push Notifications capability).

import { callNative, hasNativeModule, onNativeEvent } from './modules';

export interface PushRegistration {
	platform: 'apns' | 'fcm' | (string & {});
	/** iOS: the APNs device token, hex. Android: the FCM registration token. */
	token: string;
	/** iOS: the bundle ID, the topic your backend sends to. */
	app?: string;
	/** iOS: the token is for APNs's sandbox (a build run from Xcode), not production (TestFlight, the App Store). */
	sandbox?: boolean;
}

export const pushAvailable = () => hasNativeModule('push');

/** Asks for permission if needed, registers with the push service, and resolves with the device token. */
export const registerForPush = () => callNative<PushRegistration>('push', 'register');

/** Called when the token changes after the first registration. Returns the function that stops listening. */
export const onPushToken = (listener: (registration: PushRegistration) => void) => onNativeEvent('push', 'token', listener);

/**
 * Calls `listener` with the custom data of each notification the user taps: the one that started the app
 * (asked once, now) and those tapped while it runs. Needs a host whose `push` module reports taps (iOS built
 * in, see PushNotifications.install(); on Android your own module answers `launch` and emits `tap`); on
 * others it never fires. Returns the function that stops listening.
 */
export function onNotificationTap(listener: (data: Record<string, unknown>) => void): () => void {
	if (!pushAvailable()) return () => {};
	const stop = onNativeEvent('push', 'tap', listener);
	callNative<Record<string, unknown> | null>('push', 'launch')
		.then((data) => data && listener(data))
		.catch(() => {}); // a module without `launch`
	return stop;
}
