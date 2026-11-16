import type { z } from "zod";
import type { Product as ProductSchema } from "@inaivo/contracts";

type Product = z.infer<typeof ProductSchema>;

/** Category and brand filters work on the list already on screen: no request, any role, and the server's alphabetical order is kept. */
export type FilterOption = { value: string; label: string };
export type ProductFilters = { categoryId: string; brandId: string };
export const NO_FILTERS: ProductFilters = { categoryId: "", brandId: "" };

export function filterProducts<T extends Pick<Product, "categoryId" | "brandId">>(list: T[], f: ProductFilters): T[] {
  return list.filter(p => (!f.categoryId || p.categoryId === f.categoryId) && (!f.brandId || p.brandId === f.brandId));
}
/** Options for one filter: what exists in the list (narrowed by the OTHER filter, so a combination never dead-ends), plus the current choice. */
export function filterOptions(list: Product[], kind: "category" | "brand", f: ProductFilters): FilterOption[] {
  const idKey = kind === "category" ? "categoryId" : "brandId", nameKey = kind, other = kind === "category" ? f.brandId : f.categoryId, otherKey = kind === "category" ? "brandId" : "categoryId";
  const m = new Map<string, string>();
  for (const p of list) { const id = p[idKey], name = p[nameKey]; if (id && name && (!other || p[otherKey] === other)) m.set(id, name); }
  const cur = f[idKey]; if (cur && !m.has(cur)) { const hit = list.find(p => p[idKey] === cur); if (hit?.[nameKey]) m.set(cur, hit[nameKey]!); }
  return [...m].map(([value, label]) => ({ value, label })).sort((a, b) => a.label.localeCompare(b.label, undefined, { sensitivity: "base" }));
}
