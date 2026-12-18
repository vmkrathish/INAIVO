import { useState } from "react";
import { OrderDetail } from "@inaivo/contracts";
import { PageHeader } from "../../components/ui.tsx";
import { OrderWorkspace } from "./OrderWorkspace.tsx";
import { OrderSubmitted } from "./OrderSubmitted.tsx";

/** The customer's own shop: browse the catalogue, select several products, set cases and loose pieces in the cart, review the server's prices, Submit Order. The customer is the signed-in
 *  session: no customer is chosen or sent. Staff never see this screen; they use Create Bill. */
export function ShopPage() {
  const [done, setDone] = useState<OrderDetail | null>(null), [round, setRound] = useState(0);
  const sub = "Select the products you need, set the quantities and submit your order. The agency reviews it and keeps the stock for you once it is approved.";
  if (done) return <><PageHeader title="Shop" subtitle={sub} /><OrderSubmitted done={done} onAnother={() => { setDone(null); setRound(r => r + 1); }} anotherLabel="Order more" /></>;
  return <><PageHeader title="Shop" subtitle={sub} /><OrderWorkspace key={round} mode="order" onDone={setDone} /></>;
}
