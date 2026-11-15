import { useNavigate } from "react-router-dom";
import { PageHeader } from "../../components/ui.tsx";
import { OrderBuilder } from "./OrderBuilder.tsx";

/** Customer: browse approved products and prices, build a cart, place the order. */
export function ShopPage() {
  const nav = useNavigate();
  return (
    <>
      <PageHeader title="Shop" subtitle="Choose products and quantities. The agency confirms your order and keeps the stock for you." />
      <OrderBuilder mode="order" onDone={o => nav(`/orders/${o.id}`)} />
    </>
  );
}
