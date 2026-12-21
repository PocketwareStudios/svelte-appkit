// "Sign in with Apple", where the host registered the apple native module (svelte-appkit/modules):
// AppleSignInModule from the SvelteAppleSignIn Swift product, on macOS and iOS. There is none on
// Android: `appleSignInAvailable()` is false there (Apple's web flow would go through your backend).
//
//   import { appleSignInAvailable, signInWithApple } from 'svelte-appkit/apple';
//   if (appleSignInAvailable()) {
//     const { idToken, user } = await signInWithApple();
//     await fetch(`${server}/auth/apple`, { method: 'POST', body: JSON.stringify({ idToken }) });
//   }
//
// Send the identity token to your backend and verify it there (signature, `aud` = the app's bundle
// ID, `nonce`). Better Auth accepts it as `signIn.social({ provider: 'apple', idToken: { token } })`.
// Apple gives the name and email only the first time the user signs in to the app: keep them then.
//
// It rejects with a NativeModuleError: code 'cancelled' when the user closed the sheet, else
// 'busy', 'unavailable', 'credential' or 'apple' (Apple refused: see the message, e.g. the app lacks
// the Sign in with Apple capability).

import { callNative, hasNativeModule } from './modules';

export interface AppleSignInOptions {
	/** Default: ['email', 'fullName']. */
	scopes?: ('email' | 'fullName')[];
	/** Put into the identity token, for the backend to check against replays. */
	nonce?: string;
}

export interface AppleSignInResult {
	/** The identity token (a JWT signed by Apple). */
	idToken: string;
	/** For your backend to trade for refresh tokens; short-lived. */
	authorizationCode?: string;
	user: { id: string; email?: string; givenName?: string; familyName?: string };
}

export const appleSignInAvailable = () => hasNativeModule('apple');

export const signInWithApple = (options: AppleSignInOptions = {}) => callNative<AppleSignInResult>('apple', 'signIn', options);
