import { Icon } from "./Icon.tsx";
import { brandTint, categoryTint } from "../lib/tag-colors.ts";

/** Brand = filled tile with a tag icon, category = outlined pill with a dot. Colours come from lib/tag-colors.ts, so Products and Godown Stock always agree. */
export function BrandTag({ name }: { name: string }) {
  const t = brandTint(name);
  return <span className="x-sc-tag brand" data-brand={name} style={{ background: t.bg, color: t.fg, borderColor: t.accent }}><Icon name="tag" />{name}</span>;
}
export function CategoryTag({ name }: { name: string }) {
  const t = categoryTint(name);
  return <span className="x-sc-tag cat" data-category={name} style={{ background: "transparent", color: t.fg, borderColor: t.accent }}><i className="x-sc-dot" style={{ background: t.accent }} aria-hidden="true" />{name}</span>;
}
