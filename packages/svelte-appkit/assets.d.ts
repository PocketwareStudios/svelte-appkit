// Types for importing images in an app: `import logo from './logo.png'` is the image inlined in the
// bundle as a `data:` URL (the Vite setup in svelte-appkit/vite inlines every asset, whatever its
// size), ready for `<img src={logo} />`. Add `"types": ["svelte-appkit/assets"]` to tsconfig.json,
// or `/// <reference types="svelte-appkit/assets" />` in a .d.ts file.
declare module '*.png' { const src: string; export default src; }
declare module '*.jpg' { const src: string; export default src; }
declare module '*.jpeg' { const src: string; export default src; }
declare module '*.gif' { const src: string; export default src; }
declare module '*.webp' { const src: string; export default src; }
