import { mount } from 'svelte';
import renderer, { root } from './renderer';
import App from './App.svelte';

mount(App, { target: root, renderer });
