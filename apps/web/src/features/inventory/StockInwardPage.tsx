import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { z } from "zod";
import { DownloadUrlResponse, Inward, InwardList, Supplier } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { useAuth } from "../../lib/auth-store.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDate, formatDateTime } from "../../lib/format.ts";
import { Banner, Button, Card, ConfirmDialog, EmptyState, errorText, ErrorState, Field, Modal, PageHeader, Pager, SearchBox, Segmented, SelectField, SkeletonRows, StatusBadge, TextareaField, useToast } from "../../components/ui.tsx";
import { emptyLine, INV, Line, LinesEditor, linesToItems, live, pieces, Qty, useApprovedProducts, useDebounced, useInventoryRefresh } from "./shared.tsx";
import { locationLabel } from "../../lib/locationName.ts";

type Tab = "PENDING" | "APPROVED" | "REJECTED" | "ALL";
const LIMIT = 25;

export function StockInwardPage() {
  const can = useCan(), write = can("inventory:write");
  const [tab, setTab] = useState<Tab>("PENDING"), [search, setSearch] = useState(""), q = useDebounced(search), [offset, setOffset] = useState(0);
  const [creating, setCreating] = useState(false), [open, setOpen] = useState<string | null>(null);
  const list = useQuery({
    queryKey: [INV, "inwards", tab, q, offset],
    queryFn: () => api(`/inventory/inwards?${new URLSearchParams({ limit: String(LIMIT), offset: String(offset), ...(tab !== "ALL" ? { status: tab } : {}), ...(q ? { search: q } : {}) })}`, {}, InwardList),
    ...live,
  });
  const rows = list.data?.items ?? [];
  return (
    <>
      <PageHeader title="Stock Inward" subtitle="Goods received from suppliers. An inward adds nothing to the godown until an administrator approves it, and an inward can be approved only once."
        actions={write ? <Button icon="plus" onClick={() => setCreating(true)}>New stock inward</Button> : undefined} />
      <Card>
        <div className="x-toolbar">
          <SearchBox value={search} onChange={v => { setSearch(v); setOffset(0); }} placeholder="Search reference, supplier or invoice number" />
          <Segmented value={tab} onChange={t => { setTab(t); setOffset(0); }} options={[{ value: "PENDING", label: "Waiting" }, { value: "APPROVED", label: "Approved" }, { value: "REJECTED", label: "Rejected" }, { value: "ALL", label: "All" }]} />
        </div>
        {list.isLoading ? <SkeletonRows onRetry={() => list.refetch()} /> : list.isError ? <ErrorState error={list.error} onRetry={() => list.refetch()} /> : rows.length === 0 ? (
          <EmptyState icon="inbox" title={q || tab !== "ALL" ? "No inward records here" : "No stock inwards yet"} action={write ? <Button icon="plus" onClick={() => setCreating(true)}>New stock inward</Button> : undefined}>{tab === "PENDING" && !q ? "Nothing is waiting for approval." : "Try a different search or tab."}</EmptyState>
        ) : (
          <div className="x-table-wrap"><table className="x-table cards" aria-label="Stock inwards"><thead><tr><th>Reference</th><th>Date</th><th>Supplier</th><th>Invoice no.</th><th className="num">Products</th><th className="num">Pieces</th><th>Entered by</th><th>Status</th></tr></thead><tbody>
            {rows.map(r => (
              <tr key={r.id}>
                <td className="lead"><button className="name x-linkbtn" onClick={() => setOpen(r.id)}>{r.inwardNumber}</button></td>
                <td data-label="Date">{formatDate(r.inwardDate)}</td><td data-label="Supplier">{r.supplier ?? "—"}</td><td data-label="Invoice no.">{r.supplierInvoiceNumber ?? "—"}</td>
                <td className="num" data-label="Products">{r.itemCount}</td><td className="num strong" data-label="Pieces">{r.totalPieces.toLocaleString("en-IN")}</td>
                <td data-label="Entered by">{r.submittedByName}</td><td data-label="Status"><StatusBadge status={r.status} /></td>
              </tr>))}
          </tbody></table></div>)}
        {list.data && <Pager offset={offset} limit={LIMIT} total={list.data.total} onPage={setOffset} />}
      </Card>
      {creating && <NewInward onClose={() => setCreating(false)} onCreated={id => { setCreating(false); setOpen(id); }} />}
      {open && <InwardDetail id={open} onClose={() => setOpen(null)} />}
    </>
  );
}

function DocumentLink({ fileId }: { fileId: string }) {
  const toast = useToast();
  const go = useMutation({ mutationFn: () => api(`/files/${fileId}/download-url`, {}, DownloadUrlResponse), onSuccess: d => { window.open(d.url, "_blank", "noopener"); }, onError: e => toast.error(errorText(e)) });
  return <Button sm variant="secondary" icon="file" loading={go.isPending} onClick={() => go.mutate()}>View supplier invoice</Button>;
}

function InwardDetail({ id, onClose }: { id: string; onClose: () => void }) {
  const me = useAuth(s => s.user)!, can = useCan(), toast = useToast(), refresh = useInventoryRefresh();
  const q = useQuery({ queryKey: [INV, "inward", id], queryFn: () => api(`/inventory/inwards/${id}`, {}, Inward), ...live });
  const [reject, setReject] = useState(false), [approve, setApprove] = useState(false);
  const d = q.data;
  const decide = useMutation({
    mutationFn: (v: { approve: boolean; note?: string }) => api(`/inventory/inwards/${id}/decision`, { method: "POST", body: JSON.stringify(v) }, Inward),
    onSuccess: (r, v) => { refresh(); setReject(false); setApprove(false); toast.success(v.approve ? `${r.inwardNumber} approved. Stock added to the godown.` : `${r.inwardNumber} rejected.`); },
    onError: e => { refresh(); toast.error(errorText(e)); },   // refresh: someone else may have decided it first
  });
  const own = d?.submittedBy === me.id, totalPieces = d?.items.reduce((t, i) => t + i.totalPieces, 0) ?? 0;
  return (
    <Modal title={d ? `Stock inward ${d.inwardNumber}` : "Stock inward"} onClose={onClose} wide footer={d?.status === "PENDING" && can("inventory:approve") ? (
      <><Button variant="danger-outline" onClick={() => setReject(true)}>Reject</Button><Button loading={decide.isPending} onClick={() => setApprove(true)}>Approve and add to stock</Button></>
    ) : <Button onClick={onClose}>Close</Button>}>
      {q.isLoading ? <SkeletonRows onRetry={() => q.refetch()} /> : q.isError ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : d && (
        <div style={{ display: "grid", gap: 14 }}>
          <dl className="x-dl" style={{ display: "grid", gap: 10, gridTemplateColumns: "repeat(auto-fit,minmax(170px,1fr))", margin: 0 }}>
            <div><dt className="muted small">Status</dt><dd style={{ margin: 0 }}><StatusBadge status={d.status} /></dd></div>
            <div><dt className="muted small">Date</dt><dd style={{ margin: 0 }}>{formatDate(d.inwardDate)}</dd></div>
            <div><dt className="muted small">Supplier</dt><dd style={{ margin: 0 }}>{d.supplier ?? "—"}</dd></div>
            <div><dt className="muted small">Supplier invoice no.</dt><dd style={{ margin: 0 }}>{d.supplierInvoiceNumber ?? "—"}</dd></div>
            <div><dt className="muted small">Received into</dt><dd style={{ margin: 0 }}>{locationLabel(d.godown)}</dd></div>
            <div><dt className="muted small">Entered by</dt><dd style={{ margin: 0 }}>{d.submittedByName}</dd></div>
            {d.approvedByName && <div><dt className="muted small">{d.status === "APPROVED" ? "Approved by" : "Rejected by"}</dt><dd style={{ margin: 0 }}>{d.approvedByName} · {formatDateTime(d.approvedAt)}</dd></div>}
          </dl>
          {d.decisionNote && <Banner tone={d.status === "REJECTED" ? "danger" : "info"}>{d.decisionNote}</Banner>}
          {d.notes && <p className="muted" style={{ margin: 0 }}>{d.notes}</p>}
          {d.documentFileId && <div><DocumentLink fileId={d.documentFileId} /></div>}
          <div className="x-table-wrap"><table className="x-table cards"><thead><tr><th>Product</th><th className="num">Per case</th><th className="num">Quantity</th><th className="num">Total pieces</th><th className="num">Cost / piece</th></tr></thead><tbody>
            {d.items.map(i => <tr key={i.productId}><td className="lead">{i.productName}<div className="muted small">{i.productCode}</div></td><td className="num" data-label="Per case">{i.piecesPerCase ?? "—"}</td>
              <td className="num" data-label="Quantity"><Qty cases={i.cases} loose={i.loosePieces} perCase={i.piecesPerCase} /></td><td className="num strong" data-label="Total pieces">{pieces(i.totalPieces)}</td><td className="num" data-label="Cost / piece">₹{i.unitCost}</td></tr>)}
          </tbody></table></div>
        </div>)}
      {approve && d && <ConfirmDialog title="Approve this stock inward?" confirmLabel="Yes, approve" busy={decide.isPending} onClose={() => setApprove(false)} onConfirm={() => decide.mutate({ approve: true })}>
        <span>This adds <b>{pieces(totalPieces)} pieces</b> ({d.items.length} {d.items.length === 1 ? "product" : "products"}) to {d.godown ? locationLabel(d.godown) : "the godown"} now. It is recorded once and cannot be undone.{own ? " You entered this inward yourself, so your name will be recorded as both the person who entered it and the person who approved it." : ""}</span>
      </ConfirmDialog>}
      {reject && <ConfirmDialog title="Reject this stock inward?" confirmLabel="Reject" danger busy={decide.isPending} reason={{ label: "Reason (shown to the person who entered it)", min: 3 }} onClose={() => setReject(false)} onConfirm={n => decide.mutate({ approve: false, note: n })}><span>No stock will be added and this inward is closed. The reason is recorded with your name and the time. It cannot be undone.</span></ConfirmDialog>}
    </Modal>
  );
}

function NewInward({ onClose, onCreated }: { onClose: () => void; onCreated: (id: string) => void }) {
  const toast = useToast(), refresh = useInventoryRefresh(), products = useApprovedProducts();
  const suppliers = useQuery({ queryKey: [INV, "suppliers"], queryFn: () => api("/inventory/suppliers", {}, z.array(Supplier)), staleTime: 60_000 });
  const [lines, setLines] = useState<Line[]>([emptyLine()]), [supplier, setSupplier] = useState(""), [invoice, setInvoice] = useState(""), [notes, setNotes] = useState("");
  const canWrite = useCan()("inventory:write"), qc = useQueryClient();
  const [adding, setAdding] = useState(false), [newName, setNewName] = useState(""), [addError, setAddError] = useState("");
  /** A supplier is added right here, selected at once, and never needs another page. The server refuses duplicates (case and spacing ignored) and checks the permission. */
  const addSupplier = useMutation({
    mutationFn: () => api("/inventory/suppliers", { method: "POST", body: JSON.stringify({ name: newName.trim() }) }, Supplier),
    onSuccess: async sup => { await qc.invalidateQueries({ queryKey: [INV, "suppliers"] }); setSupplier(sup.id); setAdding(false); setNewName(""); toast.success(`${sup.name} added and selected`); },
    onError: e => setAddError(errorText(e)),
  });
  const [error, setError] = useState("");   // no document upload here: the server never stores invoice PDFs, so the old "Attach document" button could only fail
  const create = useMutation({
    mutationFn: (body: unknown) => api("/inventory/inwards", { method: "POST", body: JSON.stringify(body) }, Inward),
    onSuccess: r => { refresh(); toast.success(`${r.inwardNumber} saved. It is waiting for administrator approval.`); onCreated(r.id); },
    onError: e => setError(errorText(e)),
  });
  const submit = () => {
    setError("");
    const built = linesToItems(lines, products.data ?? [], true);
    if ("error" in built) return setError(built.error);
    create.mutate({ items: built.items, supplierId: supplier || null, supplierInvoiceNumber: invoice.trim() || null, notes: notes.trim() || null });
  };
  return (
    <Modal title="New stock inward" onClose={onClose} wide footer={<><Button variant="secondary" onClick={onClose}>Cancel</Button><Button loading={create.isPending} onClick={submit}>Submit for approval</Button></>}>
      <div style={{ display: "grid", gap: 14 }}>
        <Banner tone="info">The reference number is created for you. Stock is added only after an administrator approves this inward.</Banner>
        <div className="x-form-grid">
          <div style={{ display: "grid", gap: 6, alignContent: "start" }}>
            <SelectField label="Supplier" value={supplier} onChange={e => setSupplier(e.target.value)} placeholder={suppliers.isLoading ? "Loading…" : "Choose a supplier (optional)"} options={(suppliers.data ?? []).map(s => ({ value: s.id, label: s.name }))} />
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
          <Field label="Supplier invoice number" value={invoice} maxLength={80} onChange={e => setInvoice(e.target.value)} />
        </div>
        <LinesEditor lines={lines} onChange={setLines} withCost />
        <TextareaField label="Notes (optional)" value={notes} maxLength={1000} onChange={e => setNotes(e.target.value)} />
        {error && <small className="x-err" role="alert">{error}</small>}
      </div>
    </Modal>
  );
}
