// "Sign in with Google", where the host registered the google native module (svelte-appkit/modules):
// on macOS and iOS, GoogleSignInModule from the SvelteGoogleSignIn Swift product (OAuth + PKCE in
// the system's sign-in sheet); on Android, GoogleSignInModule from the svelte-appkit-google library
// (Credential Manager: an ID token only, no access token; scopes, loginHint and ephemeral ignored).
//
//   import { googleSignInAvailable, signInWithGoogle } from 'svelte-appkit/google';
//   if (googleSignInAvailable()) {
//     const { idToken, user } = await signInWithGoogle();
//     await fetch(`${server}/auth/google`, { method: 'POST', body: JSON.stringify({ idToken }) });
//   }
//
// Send the ID token to your backend and verify it there (Better Auth, for one, accepts it as
// `signIn.social({ provider: 'google', idToken: { token } })`). `user` is read from the token
// without checking it: fine to show, not to trust.
//
// It rejects with a NativeModuleError: code 'cancelled' when the user closed the sheet, else
// 'busy', 'config', 'network', 'session', 'state' or 'google' (Google refused; see the message);
// on Android also 'no-account' and 'unavailable' (no Google Play services), and 'network' when
// the device is offline (Google's sheet would otherwise report it as a cancel).

import { callNative, hasNativeModule } from './modules';

export interface GoogleSignInOptions {
	/** Default: ['openid', 'email', 'profile']. Keep 'openid' to get an ID token. */
	scopes?: string[];
	/** Pre-fills the account: an email address or a user ID. */
	loginHint?: string;
	/** Put into the ID token, for the backend to check against replays. */
	nonce?: string;
	/** e.g. 'select_account' to always show the account chooser. */
	prompt?: string;
	/** Only accounts of this Google Workspace domain. */
	hd?: string;
	/** Apple: don't share the browser's Google session (and skip the "wants to sign in" prompt). */
	ephemeral?: boolean;
}

export interface GoogleUser {
	/** Google's stable user ID (the token's `sub`). */
	id: string;
	email?: string;
	emailVerified?: boolean;
	name?: string;
	givenName?: string;
	familyName?: string;
	picture?: string;
}

export interface GoogleSignInResult {
	idToken: string;
	accessToken?: string;
	refreshToken?: string;
	/** Seconds the access token lasts. */
	expiresIn?: number;
	scope?: string;
	user: GoogleUser;
}

export function googleSignInAvailable(): boolean {
	return hasNativeModule('google');
}

export function signInWithGoogle(options: GoogleSignInOptions = {}): Promise<GoogleSignInResult> {
	return callNative<GoogleSignInResult>('google', 'signIn', options);
}

/** Closes an open sign-in sheet; its signInWithGoogle rejects with 'cancelled'. */
export function cancelGoogleSignIn(): Promise<void> {
	return callNative('google', 'cancel');
}
