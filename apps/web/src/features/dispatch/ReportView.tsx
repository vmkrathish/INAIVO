import { Fragment } from "react";
import { Badge, Card, CardHead, Thumb } from "../../components/ui.tsx";
import { formatDate } from "../../lib/format.ts";
import { rs } from "../invoices/shared.tsx";
import { DShop, PAY_LABEL, PAY_TONE, qtyLabel, Report } from "./types.ts";

/** The merged route-sales report: A. product summary, B. every shop on its own. Complimentary quantities are listed apart and never counted as payable. */
export function ReportView({ report }: { report: Report }) {
  const t = report.totals;
  return (
    <div style={{ display: "grid", gap: 16 }}>
      <Card>
        <CardHead title="Totals" sub={`${t.invoiceCount} invoices · ${t.shopCount} shops`} />
        <div className="x-card-pad" data-testid="report-totals" style={{ display: "grid", gap: 8, gridTemplateColumns: "repeat(auto-fit, minmax(150px, 1fr))" }}>
          <div><div className="muted small">Invoiced</div><b>{rs(t.invoiceTotal)}</b></div><div><div className="muted small">Paid</div><b>{rs(t.paid)}</b></div><div><div className="muted small">Balance due</div><b>{rs(t.due)}</b></div>
          <div><div className="muted small">Paid / partial / unpaid</div><b>{t.paidCount} / {t.partiallyPaidCount} / {t.unpaidCount}</b></div>
          <div><div className="muted small">Pieces (sold + complimentary)</div><b>{t.orderedPieces} + {t.complementaryPieces} = {t.totalPieces}</b></div>
        </div>
        <div className="x-card-pad muted small">Complimentary items carry no price and are not part of any payable amount.</div>
      </Card>
      {t.toCollect != null && <Card><CardHead title="Amount to collect" />
        <div className="x-card-pad" data-testid="report-collection" style={{ display: "grid", gap: 8, gridTemplateColumns: "repeat(auto-fit, minmax(150px, 1fr))" }}>
          <div><div className="muted small">This dispatch bills (unpaid)</div><b>{rs(t.due)}</b></div><div><div className="muted small">Previous outstanding</div><b>{rs(t.previousDue)}</b></div><div><div className="muted small">Total to collect</div><b>{rs(t.toCollect)}</b></div>
        </div></Card>}
      <Card>
        <CardHead title="A. Consolidated product summary" sub="Merged by product (never by look-alike names), using each product's own pieces per case" />
        <div className="x-table-wrap"><table className="x-table cards" aria-label="Consolidated products"><thead><tr><th>Product</th><th className="num">Cases</th><th className="num">Loose pieces</th><th className="num">Total pieces</th><th className="num">Complimentary</th><th className="num">Total incl. complimentary</th></tr></thead><tbody>
          {report.products.map((p, i) => (
            <Fragment key={p.productId}>
            {(i === 0 || report.products[i - 1].brand !== p.brand) && <tr data-testid="brand-head"><th colSpan={6} scope="colgroup" style={{ textAlign: "left" }}>{p.brand ?? "No brand"}</th></tr>}
            <tr data-testid="product-row">
              <td className="lead"><span style={{ display: "inline-flex", gap: 10, alignItems: "center" }}><Thumb fileId={p.imageFileId} name={p.name} viewable={false} /><span><span className="name">{p.name}</span><br /><span className="muted small">{[p.brand, p.code, p.piecesPerCase ? `${p.piecesPerCase} per case` : null].filter(Boolean).join(" · ")}</span></span></span></td>
              <td className="num" data-label="Cases">{p.ordered.cases}</td><td className="num" data-label="Loose pieces">{p.ordered.loose}</td><td className="num strong" data-label="Total pieces">{p.ordered.pieces}</td>
              <td className="num" data-label="Complimentary">{p.complementary.pieces ? qtyLabel(p.complementary.cases, p.complementary.loose, p.complementary.pieces) : "—"}</td>
              <td className="num" data-label="Total incl. complimentary">{qtyLabel(p.total.cases, p.total.loose)} <span className="muted small">({p.total.pieces} pcs)</span></td>
            </tr>
            {(i === report.products.length - 1 || report.products[i + 1].brand !== p.brand) && (() => { const b = report.brands?.find(x => x.brand === p.brand); return b ? <tr data-testid="brand-subtotal" className="muted"><td className="lead"><b>{p.brand ?? "No brand"} subtotal</b> <span className="small">({b.productCount} {b.productCount === 1 ? "product" : "products"})</span></td><td className="num muted">—</td><td className="num muted">—</td><td className="num strong">{b.orderedPieces}</td><td className="num">{b.complementaryPieces || "—"}</td><td className="num"><b>{qtyLabel(b.cases, b.loose)}</b> <span className="small">({b.totalPieces} pcs)</span></td></tr> : null; })()}
            </Fragment>))}
        </tbody></table></div>
      </Card>
      <Card>
        <CardHead title="B. Individual shop breakdown" sub="Each original invoice stays a separate legal document" />
        <div className="x-card-pad" style={{ display: "grid", gap: 12 }}>{report.shops.map(s => <ShopBlock key={s.invoiceId} s={s} />)}</div>
      </Card>
    </div>
  );
}

function ShopBlock({ s }: { s: DShop }) {
  return (
    <div className="x-shop-card" data-testid="shop-block">
      <div className="head"><div className="name">{s.sequence}. {s.shopName}</div><Badge tone={PAY_TONE[s.paymentStatus] as "success"}>{PAY_LABEL[s.paymentStatus]}</Badge></div>
      <div className="muted small">{[s.routeName ? `Route ${s.routeName}` : null, s.customerCode, s.phone].filter(Boolean).join(" · ")}</div>
      <ul style={{ margin: 0, paddingLeft: 18 }}>
        {s.items.map(i => <li key={`o${i.productId}`}>{i.name} – {qtyLabel(i.cases, i.loose)}</li>)}
        {s.complementaryItems.map(i => <li key={`c${i.productId}`} style={{ color: "var(--info, #0e7490)" }}>Complimentary: {i.name} – {qtyLabel(i.cases, i.loose)} <span className="muted small">(not payable)</span></li>)}
      </ul>
      <div className="small">Invoice <b>{s.invoiceNumber}</b> · {formatDate(s.invoiceDate)} · Amount <b>{rs(s.total)}</b> · Paid <b>{rs(s.paid)}</b> · Balance due <b>{rs(s.due)}</b></div>
      {s.previousDue != null && <div className="small" data-testid="shop-collect"><b>Previous outstanding {rs(s.previousDue)} · To collect from shop {rs(s.shopToCollect)}</b>
        {s.previousBills?.map((o, i) => <div key={i} className="muted">Older bill {o.invoiceNumber} – {rs(o.due)}</div>)}</div>}
    </div>
  );
}
