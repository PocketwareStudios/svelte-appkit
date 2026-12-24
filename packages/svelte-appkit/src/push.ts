// Push notification registration, where the host registered a `push` native module
// (svelte-appkit/modules): built in on iOS (APNs), and for Android an app registers its own, since
// Firebase Cloud Messaging needs the app's Firebase project (see the README). Not on macOS.
//
//   import { pushAvailable, registerForPush, onPushToken } from 'svelte-appkit/push';
//   if (pushAvailable()) {
//     const { platform, token } = await registerForPush(); // asks the user for permission
//     await fetch(`${server}/devices`, { method: 'POST', body: JSON.stringify({ platform, token }) });
//     const off = onPushToken(({ token }) => { /* the token changed: tell your backend */ });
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
}

export const pushAvailable = () => hasNativeModule('push');

/** Asks for permission if needed, registers with the push service, and resolves with the device token. */
export const registerForPush = () => callNative<PushRegistration>('push', 'register');

/** Called when the token changes after the first registration. Returns the function that stops listening. */
export const onPushToken = (listener: (registration: PushRegistration) => void) => onNativeEvent('push', 'token', listener);
