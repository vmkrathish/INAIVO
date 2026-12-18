import { useNavigate } from "react-router-dom";
import { PageHeader } from "../../components/ui.tsx";
import { OrderBuilder } from "./OrderBuilder.tsx";

/** Salesman: a direct route sale. Pick the shop, add what is on the vehicle and record it. Prices come from the server; stock leaves his own vehicle once. */
export function SalePage() {
  const nav = useNavigate();
  return (
    <>
      <PageHeader title="Create bill" subtitle="Sell from your vehicle. Choose the shop and the products you are handing over." />
      <OrderBuilder mode="sale" onDone={o => nav(`/orders/${o.id}`)} />
    </>
  );
}
