import './web'; // fetch, WebSocket, localStorage (before anything that might use them)
import { mount } from 'svelte';
import renderer, { root } from './renderer';
import App from './App.svelte';
import './selftest'; // defines __runSelfTest; hosts call it only in self-test mode

mount(App, { target: root, renderer });
