// The icon set: Lucide's icons (what blabla v1's web app uses), as white PNG masks. Use one as an `img`, tinted:
//
//   <img src={iconSrc('menu')} tint="label" width={20} height={20} alt="Menu" />
//
// `tint` takes the same colors as `color` (`#hex`, `secondary`, `accent`, `label`, `light-dark(…)`).
import { ICONS } from './icons-data';

export type IconName = keyof typeof ICONS;

/** Every icon's name. */
export const iconNames = Object.keys(ICONS) as IconName[];

/** An icon as a `data:` URL, for `img`'s `src`. */
export function iconSrc(name: IconName): string {
	return `data:image/png;base64,${ICONS[name]}`;
}
