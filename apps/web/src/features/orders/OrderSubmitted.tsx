import { mixedText } from "../../lib/qty.ts";
import { Link } from "react-router-dom";
import { OrderDetail } from "@inaivo/contracts";
import { useCan } from "../../lib/permissions.ts";
import { Button, Card, CardHead, LinkButton } from "../../components/ui.tsx";
import { rupees, StateBadge } from "./shared.tsx";

/** What a person sees after Submit Order: the order number and its SUBMITTED status. No invoice has been made and no stock has been moved. Shared by Create Bill and the customer's Shop. */
export function OrderSubmitted({ done, onAnother, anotherLabel }: { done: OrderDetail; onAnother: () => void; anotherLabel: string }) {
  const can = useCan();
  return (
    <Card>
      <CardHead title="Order submitted" sub="It is now waiting for the agency to review it." />
      <div style={{ padding: 16, display: "grid", gap: 12 }} data-testid="order-success">
        <div style={{ display: "flex", gap: 12, alignItems: "center", flexWrap: "wrap" }}>
          <b style={{ fontSize: 18 }}>{done.orderNumber}</b><StateBadge status={done.status} /><span className="muted small" data-testid="order-status">Status: {done.status}</span>
          {done.shopName && <span className="muted">{done.shopName}</span>}
          {done.grandTotal !== undefined && <span style={{ marginLeft: "auto" }}>Total <b>{rupees(done.payableAmount ?? done.grandTotal)}</b></span>}
        </div>
        <span className="muted small">{done.lineCount} {done.lineCount === 1 ? "item" : "items"} · {mixedText(done.cases, done.loosePieces, done.pieces)}. {done.replayed ? "This order had already been submitted; nothing was created twice." : "No invoice has been made and no stock has been moved. The agency reviews the order first."}</span>
        <div style={{ display: "flex", gap: 8, flexWrap: "wrap" }}>
          <LinkButton to={`/orders/${done.id}`} icon="cart">View order</LinkButton>
          <Button variant="secondary" icon="plus" onClick={onAnother}>{anotherLabel}</Button>
          <Link className="muted small" to="/orders" style={{ alignSelf: "center" }}>{can("order:manage") ? "All orders" : "My Orders"}</Link>
        </div>
      </div>
    </Card>
  );
}
