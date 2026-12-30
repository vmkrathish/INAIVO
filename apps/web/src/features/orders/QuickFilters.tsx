import { filterOptions, NO_FILTERS, type ProductFilters } from "../../lib/productFilters.ts";

type Item = { categoryId?: string | null; brandId?: string | null; category?: string | null; brand?: string | null };

/** Two small Category / Brand buttons under the product search. They narrow the products already on screen. */
export function QuickFilters({ products, value, onChange }: { products: Item[]; value: ProductFilters; onChange: (f: ProductFilters) => void }) {
  const cats = filterOptions(products, "category", value), brands = filterOptions(products, "brand", value);
  if (!cats.length && !brands.length) return null;
  return (
    <div className="x-quickf" role="group" aria-label="Product filters">
      {cats.length > 0 && <select aria-label="Category" className={value.categoryId ? "on" : ""} value={value.categoryId} onChange={e => onChange({ ...value, categoryId: e.target.value })}>
        <option value="">Category: All</option>{cats.map(o => <option key={o.value} value={o.value}>{o.label}</option>)}</select>}
      {brands.length > 0 && <select aria-label="Brand" className={value.brandId ? "on" : ""} value={value.brandId} onChange={e => onChange({ ...value, brandId: e.target.value })}>
        <option value="">Brand: All</option>{brands.map(o => <option key={o.value} value={o.value}>{o.label}</option>)}</select>}
      {(value.categoryId || value.brandId) && <button type="button" className="x-link-btn small" onClick={() => onChange(NO_FILTERS)}>Clear</button>}
    </div>
  );
}
