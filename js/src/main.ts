import { mount } from 'svelte-appkit';
import App from './App.svelte';
import './selftest'; // defines __runSelfTest; hosts call it only in self-test mode

mount(App);
