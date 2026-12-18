import { useState } from "react";
import { Navigate } from "react-router-dom";
import { OrderDetail } from "@inaivo/contracts";
import { useCan } from "../../lib/permissions.ts";
import { Banner, PageHeader } from "../../components/ui.tsx";
import { OrderWorkspace } from "./OrderWorkspace.tsx";
import { OrderSubmitted } from "./OrderSubmitted.tsx";
import { useOrderFlow } from "./PreparationPanel.tsx";

/** Create Bill is for administrators, office staff and salesmen: choose the customer (a salesman only among customers on his routes), select several products, enter quantities, review, Submit Order.
 *  It submits an ORDER through POST /orders. The result is always an order in SUBMITTED state: no invoice, no payment, no vehicle, no stock reservation and no stock deduction happens here,
 *  and nobody enters a discount. A customer is sent to their own Shop instead. */
export function CreateBillPage() {
  const can = useCan(), flow = useOrderFlow(), [done, setDone] = useState<OrderDetail | null>(null), [round, setRound] = useState(0);
  if (!can("order:create") && can("order:place")) return <Navigate to="/shop" replace />;
  const sub = "Choose the customer, select the products, enter quantities and submit the order. It goes to the agency for review; nothing is invoiced or deducted from stock here.";
  if (done) return <><PageHeader title="Create Bill" subtitle={sub} /><OrderSubmitted done={done} onAnother={() => { setDone(null); setRound(r => r + 1); }} anotherLabel="Create another" /></>;
  return (
    <>
      <PageHeader title="Create Bill" subtitle={sub} />
      {flow ? <OrderWorkspace key={round} mode="office" onDone={setDone} /> : <Banner tone="info">Creating orders for customers is not switched on yet.</Banner>}
    </>
  );
}
