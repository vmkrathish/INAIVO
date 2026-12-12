/** One place that decides the colour of a brand or category label. Purely presentational: nothing here touches data.
 *  Lookup is by a normalised name ("Coca-Cola", "coca cola" and "COCACOLA" are the same brand), so it is deterministic and
 *  needs no database field. Names we do not know get the neutral slate treatment, never a random colour.
 *  `bg` is a light tint, `fg` the text (>= 4.5:1 on `bg`, checked by tag-colors.test.ts), `accent` the stronger brand hue used for borders and the card stripe. */
export type Tint = { bg: string; fg: string; accent: string };

export const NEUTRAL_TINT: Tint = { bg: "#eceef0", fg: "#3d4650", accent: "#9aa3ad" };

const norm = (s: string | null | undefined) => (s ?? "").toLowerCase().replace(/[^a-z0-9]/g, "");

export const BRAND_TINTS: Record<string, Tint> = {
  bisleri: { bg: "#dff4f9", fg: "#0a5367", accent: "#29b6d3" },       // aqua / light blue
  bovonto: { bg: "#f7e4e7", fg: "#7a1428", accent: "#8b1a2b" },       // red / maroon
  cocacola: { bg: "#fde7e8", fg: "#a00f1b", accent: "#e41e2b" },      // Coca-Cola red
  dietcoke: { bg: "#eceef1", fg: "#3a3f47", accent: "#8f97a3" },      // silver
  fanta: { bg: "#ffeed8", fg: "#8a4600", accent: "#f58220" },         // orange
  kinley: { bg: "#e2ebfb", fg: "#1b459a", accent: "#2f6fd6" },        // blue
  limca: { bg: "#eef6d4", fg: "#476008", accent: "#9bc53d" },         // lime
  maaza: { bg: "#fff3c9", fg: "#725000", accent: "#f2a900" },         // mango yellow / orange
  minutemaid: { bg: "#e4f3e8", fg: "#17622f", accent: "#3aa655" },    // fresh green
  sprite: { bg: "#e1f5e5", fg: "#126327", accent: "#1fa24a" },        // green
  thumsup: { bg: "#e1e5f3", fg: "#16245a", accent: "#1a2a6c" },      // dark blue
  tilo: { bg: "#efe7f8", fg: "#55318a", accent: "#8a5cc9" },
  vibro: { bg: "#e2f0ef", fg: "#13605b", accent: "#2f9c94" },
};

/** Categories are drawn as outlined pills with a dot (brands are filled tiles), and use their own hues so the two never read as the same thing. */
export const CATEGORY_TINTS: Record<string, Tint> = {
  packageddrinkingwater: { bg: "#e0f6f7", fg: "#0a5a5e", accent: "#1fb5bd" },   // aqua
  softdrinks: { bg: "#efeafb", fg: "#4a2fa0", accent: "#7b5ce0" },              // violet
  juicesandfruitdrinks: { bg: "#fce7f1", fg: "#9a1650", accent: "#e0457f" },    // berry
  energydrinks: { bg: "#f6f2c6", fg: "#615200", accent: "#c9b400" },            // charged yellow
  sodaandclubsoda: { bg: "#e6edf3", fg: "#2d4a66", accent: "#5f87ad" },         // steel
};

export const brandTint = (name: string | null | undefined): Tint => BRAND_TINTS[norm(name)] ?? NEUTRAL_TINT;
export const categoryTint = (name: string | null | undefined): Tint => CATEGORY_TINTS[norm(name)] ?? NEUTRAL_TINT;

/** WCAG relative luminance contrast of two #rrggbb colours (used by the unit test). */
export function contrast(a: string, b: string): number {
  const lum = (h: string) => {
    const [r, g, bl] = [1, 3, 5].map(i => parseInt(h.slice(i, i + 2), 16) / 255).map(v => (v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4));
    return 0.2126 * r + 0.7152 * g + 0.0722 * bl;
  };
  const [x, y] = [lum(a), lum(b)].sort((p, q) => q - p);
  return (x + 0.05) / (y + 0.05);
}
