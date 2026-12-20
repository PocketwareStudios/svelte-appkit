import { mount } from 'svelte-appkit';
import Styled from './Styled.svelte';
import './selftest'; // defines __runSelfTest; the host calls it only in self-test mode

mount(Styled);
