// A file picker, through the built-in `files` native module (every svelte-appkit host registers it):
// the system's document picker (UIDocumentPickerViewController, NSOpenPanel, ACTION_OPEN_DOCUMENT).
//
//   import { pickFile } from 'svelte-appkit/files';
//   const file = await pickFile({ types: ['image/*', 'application/pdf'] });
//   if (file) await fetch(presignedUrl, { method: 'PUT', headers: { 'Content-Type': file.type }, body: file.bytes });
//
// The file is read whole into memory (`maxBytes`, default 50 MB, rejects with code 'too-large'), so
// this is for uploads of a few megabytes, not for streaming. Resolves null when the user cancels.
// Android apps forward `onActivityResult` to `SvelteHost.onActivityResult` (see the README).

import { base64Decode } from './bytes';
import { callNative, hasNativeModule } from './modules';

export interface PickFileOptions {
	/** MIME types to allow: 'image/*', 'audio/mpeg', 'application/pdf'. Default: any file. */
	types?: string[];
	/** Default 50 MB. */
	maxBytes?: number;
	/** A picture comes back as a JPEG whose longest side is at most this (whatever it was: HEIC, PNG…), upright and without its
	 *  metadata. `maxBytes` is about the original. */
	maxPixels?: number;
	/** iPhone: pick from the photo library instead of Files (pictures only). The others' pickers show both. */
	photos?: boolean;
}

export interface PickedFile {
	name: string;
	/** MIME type, 'application/octet-stream' when unknown. */
	type: string;
	size: number;
	bytes: Uint8Array;
}

/** Is the file picker there (every svelte-appkit host registers it)? */
export const filePickerAvailable = () => hasNativeModule('files');

/** Rejects with a NativeModuleError: 'too-large', 'read', 'busy' (already picking) or 'unavailable'. */
export async function pickFile(options: PickFileOptions = {}): Promise<PickedFile | null> {
	const picked = await callNative<{ name: string; type: string; size: number; data: string } | null>('files', 'pick', options);
	return picked && { name: picked.name, type: picked.type, size: picked.size, bytes: base64Decode(picked.data) };
}
