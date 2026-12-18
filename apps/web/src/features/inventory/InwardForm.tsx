import { useMemo, useRef, useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { z } from "zod";
import { Inward, Product, Supplier } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { check, normalize, piecesText, casesText } from "../../lib/qty.ts";
import { Banner, Button, errorText, Field, Modal, SearchBox, SelectField, TextareaField, useToast } from "../../components/ui.tsx";
import { Icon } from "../../components/Icon.tsx";
import { QtyFields } from "../../components/QtyFields.tsx";
import { ProdSection } from "../catalogue/product-kit.tsx";
import { INV, Line, linesToItems, useApprovedProducts, useInventoryRefresh } from "./shared.tsx";

type ProductT = z.infer<typeof Product>;
const COST_OK = /^\d+(\.\d{1,4})?$/;

/** Choose any number of products in one go. Ticks survive searching; products already on the inward are shown as added and cannot be picked again. */
export function ProductPicker({ products, loading, failed, taken, onAdd, onClose }: { products: ProductT[]; loading: boolean; failed: boolean; taken: Set<string>; onAdd: (ids: string[]) => void; onClose: () => void }) {
  const [search, setSearch] = useState(""), [picked, setPicked] = useState<string[]>([]);
  const needle = search.trim().toLowerCase();
  const shown = useMemo(() => products.filter(p => !needle || p.name.toLowerCase().includes(needle) || p.productCode.toLowerCase().includes(needle)), [products, needle]);
  const toggle = (id: string) => setPicked(l => (l.includes(id) ? l.filter(x => x !== id) : [...l, id]));
  const n = picked.length;
  return (
    <Modal title="Add products" onClose={onClose} wide footer={<>
      <span className="muted small ip-count" data-testid="picked-count" aria-live="polite">{n === 0 ? "No products selected" : `${n} selected`}</span>
      <Button variant="secondary" onClick={onClose}>Cancel</Button>
      <Button disabled={n === 0} icon="plus" onClick={() => onAdd(picked)}>{n === 0 ? "Add selected products" : `Add ${n} ${n === 1 ? "product" : "products"}`}</Button>
    </>}>
      <div className="ip" data-testid="product-picker">
        <SearchBox value={search} onChange={setSearch} placeholder="Search products by name or code" />
        {loading ? <p className="muted">Loading products…</p> : failed ? <small className="x-err" role="alert">The product list could not be loaded. Close this window and try again.</small>
          : shown.length === 0 ? <p className="muted" data-testid="picker-empty">No product matches “{search.trim()}”.</p>
          : <ul className="ip-list" aria-label="Products">
            {shown.map(p => {
              const added = taken.has(p.id), on = picked.includes(p.id);
              return (
                <li key={p.id}>
                  <label className={`ip-row${on ? " on" : ""}${added ? " added" : ""}`}>
                    <input type="checkbox" checked={on || added} disabled={added} onChange={() => toggle(p.id)} aria-label={`${p.name} (${p.productCode})`} />
                    <span className="ip-main"><b>{p.name}</b><span className="muted small">{p.productCode}</span></span>
                    <span className="ip-per">{added ? "Already added" : p.piecesPerCase ? `${p.piecesPerCase} / case` : "No case size"}</span>
                  </label>
                </li>);
            })}
          </ul>}
      </div>
    </Modal>
  );
}

/** One product's received quantities. Cases and loose pieces use the shared quantity inputs, so the conversion (extra loose pieces become cases) is exactly the existing rule. */
function ProductCard({ line, product, onChange, onRemove }: { line: Line; product: ProductT; onChange: (l: Line) => void; onRemove: () => void }) {
  const per = product.piecesPerCase, c = check(line.cases, line.loose, per, undefined, true), cost = (line.unitCost ?? "").trim();
  const costBad = cost !== "" && !COST_OK.test(cost), empty = !c.ok && /greater than zero/.test(c.message);
  return (
    <div className={`ip-card${!c.ok && !empty || costBad ? " bad" : empty ? " todo" : ""}`} data-testid="inward-card" aria-label={product.name}>
      <div className="ip-card-head">
        <div className="ip-title"><span className="p-sec-ic t-blue"><Icon name="package" /></span><div style={{ minWidth: 0 }}><b className="ip-name">{product.name}</b><div className="muted small">{product.productCode} · {per ? `${per} ${per === 1 ? "piece" : "pieces"} per case` : "No case size"}</div></div></div>
        <button type="button" className="ip-del" onClick={onRemove} aria-label={`Remove ${product.name}`} title="Remove"><Icon name="trash" /></button>
      </div>
      <div className="ip-qty">
        <QtyFields perCase={per} cases={line.cases} loose={line.loose} onChange={(cs, lo) => onChange({ ...line, cases: cs, loose: lo })} casesLabel="Cases received" looseLabel="Loose pieces received">
          <Field label="Cost per piece (₹)" inputMode="decimal" value={line.unitCost ?? ""} placeholder="0.00" error={costBad ? "Enter a number such as 12.50" : undefined}
            onChange={e => onChange({ ...line, unitCost: e.target.value.replace(/[^\d.]/g, "") })} />
        </QtyFields>
      </div>
      <small className="muted ip-hint">Cost is per piece and optional; left empty it is recorded as 0.</small>
      {!c.ok && !empty && <small className="x-err" role="alert">{c.message}</small>}
      {empty && <small className="ip-todo">Enter cases and/or loose pieces.</small>}
    </div>
  );
}

export function NewInward({ onClose, onCreated }: { onClose: () => void; onCreated: (id: string) => void }) {
  const toast = useToast(), refresh = useInventoryRefresh(), products = useApprovedProducts(), qc = useQueryClient(), canWrite = useCan()("inventory:write");
  const suppliers = useQuery({ queryKey: [INV, "suppliers"], queryFn: () => api("/inventory/suppliers", {}, z.array(Supplier)), staleTime: 60_000 });
  const [lines, setLines] = useState<Line[]>([]), [supplier, setSupplier] = useState(""), [invoice, setInvoice] = useState(""), [notes, setNotes] = useState("");
  const [confirmed, setConfirmed] = useState(false), [picking, setPicking] = useState(false), [error, setError] = useState("");
  const [adding, setAdding] = useState(false), [newName, setNewName] = useState(""), [addError, setAddError] = useState("");
  const inFlight = useRef(false);
  const list = products.data ?? [];
  /** Any change to what is being confirmed takes the tick away: the person must confirm what is now on screen. */
  const edit = <T,>(set: (v: T) => void) => (v: T) => { set(v); setConfirmed(false); setError(""); };
  const setLinesE = edit(setLines), setSupplierE = edit(setSupplier), setInvoiceE = edit(setInvoice);

  const addSupplier = useMutation({
    mutationFn: () => api("/inventory/suppliers", { method: "POST", body: JSON.stringify({ name: newName.trim() }) }, Supplier),
    onSuccess: async sup => { await qc.invalidateQueries({ queryKey: [INV, "suppliers"] }); setSupplierE(sup.id); setAdding(false); setNewName(""); toast.success(`${sup.name} added and selected`); },
    onError: e => setAddError(errorText(e)),
  });
  const create = useMutation({
    mutationFn: (body: unknown) => api("/inventory/inwards", { method: "POST", body: JSON.stringify(body) }, Inward),
    onSuccess: r => { refresh(); toast.success(`${r.inwardNumber} saved. It is waiting for administrator approval.`); onCreated(r.id); },
    onError: e => setError(errorText(e)),
    onSettled: () => { inFlight.current = false; },
  });

  const byId = useMemo(() => new Map(list.map(p => [p.id, p])), [list]);
  const problems: string[] = [];
  let totalCases = 0, totalLoose = 0, totalPieces = 0;
  if (lines.length === 0) problems.push("Add at least one product.");
  for (const l of lines) {
    const p = byId.get(l.productId);
    if (!p) { problems.push("A product on this inward could not be found. Remove it and add it again."); continue; }
    const c = check(l.cases, l.loose, p.piecesPerCase, undefined, true);
    if (!c.ok) problems.push(`${p.name}: ${c.message}`);
    const cost = (l.unitCost ?? "").trim();
    if (cost !== "" && !COST_OK.test(cost)) problems.push(`${p.name}: enter the cost as a number, for example 12.50.`);
    const n = c.ok ? normalize(l.cases, l.loose, p.piecesPerCase) : null;
    if (n) { totalCases += n.cases; totalLoose += n.loose; totalPieces += n.total; }
  }
  const ready = problems.length === 0, canSubmit = ready && confirmed && !create.isPending;

  const add = (ids: string[]) => {
    const have = new Set(lines.map(l => l.productId));
    const fresh = ids.filter(id => !have.has(id) && byId.has(id));   // a product can be on an inward only once
    setLinesE([...lines, ...fresh.map(id => ({ productId: id, cases: "", loose: "", unitCost: "" }))]);
    setPicking(false);
  };
  const submit = () => {
    if (inFlight.current || !canSubmit) return;
    const built = linesToItems(lines, list, true);
    if ("error" in built) return setError(built.error);
    inFlight.current = true; setError("");
    create.mutate({ items: built.items, supplierId: supplier || null, supplierInvoiceNumber: invoice.trim() || null, notes: notes.trim() || null });
  };
  const taken = useMemo(() => new Set(lines.map(l => l.productId)), [lines]);

  return (
    <>
      <Modal title="New stock inward" onClose={() => { if (!picking) onClose(); }} wide footer={<>
        <label className={`x-check ip-confirm${confirmed ? " on" : ""}`}>
          <input type="checkbox" checked={confirmed} disabled={!ready} onChange={e => setConfirmed(e.target.checked)} data-testid="confirm-inward" />
          <span>I confirm that all product quantities and purchase details entered above are correct.</span>
        </label>
        <Button variant="secondary" onClick={onClose}>Cancel</Button>
        <Button loading={create.isPending} disabled={!canSubmit} icon="check" onClick={submit}>Submit for approval</Button>
      </>}>
        <div className="ip-page" data-testid="inward-form">
          <Banner tone="info">The reference number is created for you. Stock is added only after an administrator approves this inward.</Banner>
          <ProdSection tone="slate" icon="warehouse" title="Supplier and invoice" sub="Who the goods came from. All three are optional." testId="supplier-section">
            <div className="x-form-grid">
              <div style={{ display: "grid", gap: 6, alignContent: "start" }}>
                <SelectField label="Supplier" value={supplier} onChange={e => setSupplierE(e.target.value)} placeholder={suppliers.isLoading ? "Loading…" : "Choose a supplier (optional)"} options={(suppliers.data ?? []).map(s => ({ value: s.id, label: s.name }))} />
                {canWrite && !adding && <button type="button" className="x-linkbtn" style={{ justifySelf: "start" }} onClick={() => setAdding(true)}>+ Add supplier</button>}
                {canWrite && adding && (
                  <div className="x-addsupplier" role="group" aria-label="Add supplier">
                    <Field label="New supplier name" value={newName} maxLength={200} autoFocus onChange={e => { setNewName(e.target.value); setAddError(""); }}
                      onKeyDown={e => { if (e.key === "Enter") { e.preventDefault(); if (newName.trim().length >= 2) addSupplier.mutate(); } }} error={addError || undefined} />
                    <div style={{ display: "flex", gap: 8 }}>
                      <Button sm loading={addSupplier.isPending} disabled={newName.trim().length < 2} onClick={() => addSupplier.mutate()}>Save supplier</Button>
                      <Button sm variant="secondary" onClick={() => { setAdding(false); setNewName(""); setAddError(""); }}>Cancel</Button>
                    </div>
                  </div>)}
              </div>
              <Field label="Supplier invoice number" value={invoice} maxLength={80} onChange={e => setInvoiceE(e.target.value)} />
            </div>
            <div style={{ marginTop: 12 }}><TextareaField label="Notes (optional)" value={notes} maxLength={1000} onChange={e => setNotes(e.target.value)} /></div>
          </ProdSection>

          <ProdSection tone="blue" icon="package" title="Products received" sub="Pick all the products on this delivery at once, then fill in each one." testId="products-section">
            {lines.length === 0
              ? <div className="ip-empty" data-testid="no-products"><Icon name="inbox" /><div><b>No products added yet</b><div className="muted small">Choose the products that arrived, then enter their quantities.</div></div></div>
              : <div className="ip-cards">{lines.map((l, i) => {
                const p = byId.get(l.productId);
                return p ? <ProductCard key={l.productId} line={l} product={p} onChange={nl => setLinesE(lines.map((x, k) => (k === i ? nl : x)))} onRemove={() => setLinesE(lines.filter((_, k) => k !== i))} /> : null;
              })}</div>}
            <div style={{ marginTop: 12 }}><Button variant={lines.length ? "secondary" : "primary"} icon="plus" onClick={() => setPicking(true)}>{lines.length ? "Add more products" : "Add products"}</Button></div>
          </ProdSection>

          <ProdSection tone="green" icon="check" title="Summary" testId="inward-summary">
            <div className="ip-sum">
              <div><span className="k">Products</span><b data-testid="sum-products">{lines.length}</b></div>
              <div><span className="k">Total cases</span><b data-testid="sum-cases">{totalCases.toLocaleString("en-IN")}</b></div>
              <div><span className="k">Total loose pieces</span><b data-testid="sum-loose">{totalLoose.toLocaleString("en-IN")}</b></div>
              <div className="big"><span className="k">Total received pieces</span><b data-testid="sum-pieces">{totalPieces.toLocaleString("en-IN")}</b></div>
            </div>
            <small className="muted">{lines.length ? `${casesText(totalCases)} and ${piecesText(totalLoose)} loose, ${piecesText(totalPieces)} in all.` : "Totals appear once products are added."}</small>
          </ProdSection>

          {!ready && <div className="ip-blockers" role="status" data-testid="blockers"><b>Before you can submit</b><ul>{problems.slice(0, 6).map((m, i) => <li key={i}>{m}</li>)}{problems.length > 6 && <li>…and {problems.length - 6} more.</li>}</ul></div>}
          {ready && !confirmed && <div className="ip-blockers ok" role="status" data-testid="blockers">Everything is filled in. Tick the confirmation below to submit.</div>}
          {error && <small className="x-err" role="alert">{error}</small>}
        </div>
      </Modal>
      {picking && <ProductPicker products={list} loading={products.isLoading} failed={products.isError} taken={taken} onAdd={add} onClose={() => setPicking(false)} />}
    </>
  );
}
