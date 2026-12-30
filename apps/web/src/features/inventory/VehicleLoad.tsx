import { mixedText } from "../../lib/qty.ts";
import { useState } from "react";
import { Link } from "react-router-dom";
import { useQuery } from "@tanstack/react-query";
import { z } from "zod";
import { api } from "../../lib/api.ts";
import { formatDateTime, money } from "../../lib/format.ts";
import { Badge, Banner, Card, CardHead, ErrorState, Pager, SkeletonRows } from "../../components/ui.tsx";

/** What a salesman's vehicle is carrying: the bills on its dispatches, added up per product, less what has been delivered. Read only: it moves no stock. */
const N = z.number();
const Head = z.object({ id: z.string(), dispatchNumber: z.string(), vehicleId: z.string(), status: z.string(), salesmanName: z.string().nullish() }).passthrough();
const Heads = z.object({ items: z.array(Head) });
const Line = z.object({ productId: z.string(), name: z.string(), pieces: N, piecesPerCase: z.number().nullish() }).passthrough();
const Full = Head.extend({ report: z.object({ shops: z.array(z.object({ invoiceId: z.string(), invoiceNumber: z.string().nullish(), shopName: z.string().nullish(), total: z.string().nullish(), deliveryStatus: z.string().nullish(), items: z.array(Line), complementaryItems: z.array(Line).optional() }).passthrough()) }) });
const Mine = z.object({ items: z.array(z.object({ id: z.string(), invoiceId: z.string(), status: z.string().nullish(), returnedPieces: N.optional(), deliveredPieces: N.optional(), outstandingPieces: N.optional() }).passthrough()) });
const Detail = z.object({ items: z.array(z.object({ productId: z.string(), deliveredQuantityPieces: N }).passthrough()) }).passthrough();

type Bill = { shop: z.infer<typeof Full>["report"]["shops"][number]; mine?: z.infer<typeof Mine>["items"][number]; salesman: string; done: boolean; cases: number; loose: number };
type Sum = { name: string; per: number | null; loaded: number; delivered: number };
const split = (pieces: number, per?: number | null) => (per ? { cases: Math.floor(pieces / per), loose: pieces % per } : { cases: 0, loose: pieces });
const today = () => new Date(Date.now() + 330 * 60_000).toISOString().slice(0, 10);

async function load(vehicleId: string) {
  const heads = new Map<string, z.infer<typeof Head>>();
  for (const q of ["status=OUT_FOR_DELIVERY&limit=50", `dateFrom=${today()}&dateTo=${today()}&limit=50`]) {
    for (const d of (await api(`/dispatches?${q}`, {}, Heads)).items) if (d.vehicleId === vehicleId && d.status !== "CANCELLED") heads.set(d.id, d);
  }
  const all = [...heads.values()], finished = all.filter(d => d.status === "COMPLETED").map(d => d.dispatchNumber);
  const live = all.filter(d => d.status === "OUT_FOR_DELIVERY");
  const lines = new Map<string, Sum>(), bills: Bill[] = [];
  if (live.length === 0) return { lines: [] as Sum[], bills, finished };
  const full = await Promise.all(live.map(d => api(`/dispatches/${d.id}`, {}, Full)));
  const mine = new Map<string, z.infer<typeof Mine>["items"][number]>();
  for (const d of (await api("/deliveries?limit=200", {}, Mine)).items) if (!mine.has(d.invoiceId)) mine.set(d.invoiceId, d);   // open deliveries come first
  for (const d of full) {
    for (const shop of d.report.shops) {
      const own = mine.get(shop.invoiceId), done = shop.deliveryStatus === "DELIVERED";
      let part: Map<string, number> | null = null;   // part deliveries and door returns: exact pieces come from the delivery record
      if (own && ((own.returnedPieces ?? 0) > 0 || ((own.deliveredPieces ?? 0) > 0 && (own.outstandingPieces ?? 0) > 0))) {
        part = new Map();
        for (const i of (await api(`/deliveries/${own.id}`, {}, Detail)).items) part.set(i.productId, (part.get(i.productId) ?? 0) + i.deliveredQuantityPieces);
      }
      const bill: Bill = { shop, mine: own, salesman: d.salesmanName ?? "", done, cases: 0, loose: 0 }, per = new Map<string, number>();
      for (const i of [...shop.items, ...(shop.complementaryItems ?? [])]) {
        const line = lines.get(i.productId) ?? { name: i.name, per: i.piecesPerCase ?? null, loaded: 0, delivered: 0 };
        lines.set(i.productId, line);
        line.loaded += i.pieces; per.set(i.productId, (per.get(i.productId) ?? 0) + i.pieces);
        const q = split(i.pieces, i.piecesPerCase); bill.cases += q.cases; bill.loose += q.loose;
      }
      per.forEach((pieces, id) => { lines.get(id)!.delivered += Math.min(part ? part.get(id) ?? 0 : done ? pieces : 0, pieces); });
      bills.push(bill);
    }
  }
  return { lines: [...lines.values()].sort((a, b) => a.name.localeCompare(b.name)), bills, finished };
}

const Qty = ({ label, pieces, per }: { label: string; pieces: number; per: number | null }) => {
  const q = split(pieces, per);
  return <div><div className="muted small">{label}</div>{per ? <b>{q.cases} case{q.cases === 1 ? "" : "s"}</b> : null}<div>{q.loose} pc{q.loose === 1 ? "" : "s"}</div></div>;
};

export function VehicleLoadView({ vehicleId }: { vehicleId: string }) {
  const q = useQuery({ queryKey: ["vehicle-load", vehicleId], queryFn: () => load(vehicleId), staleTime: 0 });
  if (q.isLoading) return <Card><SkeletonRows onRetry={() => q.refetch()} /></Card>;
  if (q.isError || !q.data) return <Card><ErrorState error={q.error} onRetry={() => q.refetch()} /></Card>;
  const { lines, bills, finished } = q.data;
  const left = lines.map(l => split(l.loaded - l.delivered, l.per));
  return (
    <div className="x-stack" data-testid="vehicle-load">
      {finished.map(n => <Banner key={n} tone="success">Dispatch {n} is finished.</Banner>)}
      {bills.length === 0 ? <Card><CardHead title="Bills on vehicle" /><div className="x-card-pad">No bills are out for delivery on this vehicle. They appear here when the office sends them out.</div></Card> : <>
        <Card><div className="x-card-pad" style={{ display: "grid", gridTemplateColumns: "repeat(3, 1fr)", gap: 8 }}>
          <div><h2 style={{ margin: 0 }}>{bills.filter(b => b.done).length} of {bills.length}</h2><span className="muted small">Bills delivered</span></div>
          <div><h2 style={{ margin: 0 }}>{left.reduce((t, x) => t + x.cases, 0)}</h2><span className="muted small">Cases left</span></div>
          <div><h2 style={{ margin: 0 }}>{left.reduce((t, x) => t + x.loose, 0)}</h2><span className="muted small">Loose pieces left</span></div>
        </div></Card>
        <Card><CardHead title="Products on vehicle" sub="All bills added together" /><div className="x-card-pad" style={{ display: "grid", gap: 12 }}>
          {lines.map(l => <div key={l.name}><b>{l.name}</b><div style={{ display: "grid", gridTemplateColumns: "repeat(3, 1fr)", gap: 8 }}>
            <Qty label="Loaded" pieces={l.loaded} per={l.per} /><Qty label="Delivered" pieces={l.delivered} per={l.per} /><Qty label="Left" pieces={l.loaded - l.delivered} per={l.per} /></div></div>)}
        </div></Card>
        <Card><CardHead title="Bills to deliver" sub="Open a bill to mark it delivered and enter the money" /><div className="x-card-pad" style={{ display: "grid", gap: 10 }}>
          {bills.map(b => <div key={b.shop.invoiceId} className="x-shop-card" data-testid="load-bill">
            <div className="head"><div className="name">{b.mine ? <Link to={`/deliveries/${b.mine.id}`}>{b.shop.shopName}</Link> : b.shop.shopName}</div><Badge tone={b.done ? "success" : "warn"}>{b.done ? "Delivered" : "Out for delivery"}</Badge></div>
            <div className="muted small">{b.shop.invoiceNumber} · {money(b.shop.total ?? "0")}</div>
            <div className="small">{[b.cases > 0 && `${b.cases} case${b.cases === 1 ? "" : "s"}`, b.loose > 0 && `${b.loose} pc${b.loose === 1 ? "" : "s"}`].filter(Boolean).join(" + ")}{!b.mine && b.salesman ? ` · Delivery by ${b.salesman}` : ""}</div>
          </div>)}
        </div></Card>
      </>}
    </div>
  );
}

const Done = z.object({ total: z.number(), items: z.array(z.object({ id: z.string(), deliveredCases: z.number().optional(), deliveredLoosePieces: z.number().optional(), shopName: z.string().nullish(), invoiceNumber: z.string().nullish(), deliveredAt: z.string().nullish(), closedAt: z.string().nullish(), invoiceTotal: z.string().nullish(), paidTotal: z.string().nullish(), collectedPending: z.string().nullish(), deliveredPieces: N }).passthrough()) });

/** Delivered bills from the vehicle: as stock that left (movements), or with what is paid on each. */
export function DeliveredList({ movements }: { movements: boolean }) {
  const [offset, setOffset] = useState(0);
  const q = useQuery({ queryKey: ["deliveries", "delivered", offset], queryFn: () => api(`/deliveries?stage=delivered&limit=25&offset=${offset}`, {}, Done), staleTime: 0 });
  return (
    <Card data-testid={movements ? "delivered-moves" : "delivered-bills"}>
      <CardHead title={movements ? "Delivered to shops" : "Bills delivered"} sub={movements ? "Goods that left your vehicle, newest first" : "What you delivered and what is paid"} />
      {q.isLoading ? <SkeletonRows onRetry={() => q.refetch()} /> : q.isError || !q.data ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : (
        <div className="x-card-pad" style={{ display: "grid", gap: 10 }}>
          {q.data.items.length === 0 && <div className="muted">Nothing delivered yet</div>}
          {q.data.items.map(d => {
            const total = Number(d.invoiceTotal ?? 0), got = Number(d.paidTotal ?? 0) + Number(d.collectedPending ?? 0), pending = Math.max(total - got, 0), at = d.deliveredAt ?? d.closedAt;
            return <div key={d.id} className="x-shop-card">
              <div className="head"><div className="name"><Link to={`/deliveries/${d.id}`}>{d.shopName}</Link></div>{movements ? <b>-{mixedText(d.deliveredCases, d.deliveredLoosePieces, Number(d.deliveredPieces))}</b> : <Badge tone={pending > 0 ? "danger" : "success"}>{pending > 0 ? (got > 0 ? "Part paid" : "Not paid") : "Paid"}</Badge>}</div>
              <div className="muted small">{d.invoiceNumber}{at ? ` · ${formatDateTime(at)}` : ""}</div>
              {!movements && <div style={{ display: "grid", gridTemplateColumns: "repeat(3, 1fr)", gap: 8, textAlign: "center" }}>
                <div><div className="muted small">Bill</div><b>{money(total.toFixed(2))}</b></div><div><div className="muted small">Collected</div><b>{money(got.toFixed(2))}</b></div><div><div className="muted small">Pending</div><b>{money(pending.toFixed(2))}</b></div></div>}
              {!movements && got > total && <div className="muted small">{money((got - total).toFixed(2))} extra: for old bills or credit</div>}
            </div>;
          })}
        </div>)}
      {q.data && <Pager offset={offset} limit={25} total={q.data.total} onPage={setOffset} />}
    </Card>
  );
}
