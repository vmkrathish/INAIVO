from datetime import date
from decimal import Decimal
from uuid import UUID

from fastapi import APIRouter, Depends, Header, Query, Response
from sqlalchemy.orm import Session

from app.api.deps import require, require_any
from app.core.db import get_db
from app.core.errors import AppError, bad_request, forbidden
from app.schemas.common import to_camel_dict
from app.schemas.orders import (OrderEditIn, ReplaceIn, CancelIn, ClosingCreate, ClosingReview, ConfirmIn, DiscountDecisionIn, DiscountIn, DiscountRequestIn, FulfilIn, OrderCreate, OrderDraftIn, OrderDraftSubmit, OrderDraftUpdate, OrderForCustomerCreate, PrepareIn, RejectIn, ReturnCreate, ReturnAssign, ReturnInspect,
                                ReturnResolve, RevIn, SaleCreate)
from app.security.principal import Principal
from app.services import customer_dashboard as cust_dash
from app.services import order_drafts as drafts
from app.services import order_prep as prep
from app.services import orders as svc
from app.services import returns as rsvc

router = APIRouter(tags=["orders"])
_KEY = Header(alias="Idempotency-Key", min_length=8, max_length=100, description="One value per intended action; a retry with the same value never repeats it")


def out(value):
    return to_camel_dict(value)


# ---- catalogue for ordering (customer) and selling (salesman) ------------------------------------------------------------------------------------------------
@router.get("/orders/catalogue")
def order_catalogue(search: str | None = Query(default=None, max_length=100), in_stock_only: bool = Query(default=True, alias="inStockOnly"), limit: int = Query(default=200, ge=1, le=500), offset: int = Query(default=0, ge=0),
                    principal: Principal = Depends(require("catalogue:read")), db: Session = Depends(get_db)):
    return out(svc.order_catalogue(db, principal, search=search, in_stock_only=in_stock_only, limit=limit, offset=offset))


@router.get("/customer/dashboard")
def customer_dashboard(period: str = Query(default="4w", pattern="^(7d|4w|2m)$"), principal: Principal = Depends(require("order:place")), db: Session = Depends(get_db)):
    """The signed-in customer's own outstanding balance and purchase analytics (never another customer's)."""
    return out(cust_dash.build(db, principal, period))


# ---- orders ------------------------------------------------------------------------------------------------------------------------------------------------
@router.get("/orders")
def list_orders(status: str | None = Query(default=None, pattern="^(SUBMITTED|CONFIRMED|INVOICED|PARTIALLY_DELIVERED|DELIVERED|CANCELLED|REJECTED)$"),
                order_type: str | None = Query(default=None, alias="orderType", pattern="^(CUSTOMER_ORDER|FIELD_SALE)$"), search: str | None = Query(default=None, max_length=100),
                customer_id: UUID | None = Query(default=None, alias="customerId"), limit: int = Query(default=50, ge=1, le=200), offset: int = Query(default=0, ge=0),
                order_number: str | None = Query(default=None, alias="orderNumber", max_length=40), customer_code: str | None = Query(default=None, alias="customerCode", max_length=40),
                shop: str | None = Query(default=None, max_length=100), route_id: UUID | None = Query(default=None, alias="routeId"),
                date_from: date | None = Query(default=None, alias="dateFrom"), date_to: date | None = Query(default=None, alias="dateTo"),
                origin: str | None = Query(default=None, pattern="^(CUSTOMER|OFFICE|SALESMAN)$"), created_by: UUID | None = Query(default=None, alias="createdBy"),
                preparation_status: str | None = Query(default=None, alias="preparationStatus", pattern="^(NOT_STARTED|IN_PREPARATION|PREPARED)$"),
                discount_status: str | None = Query(default=None, alias="discountStatus", pattern="^(NONE|PENDING_ADMIN_APPROVAL|APPROVED|REJECTED)$"),
                invoice_status: str | None = Query(default=None, alias="invoiceStatus", pattern="^(NONE|DRAFT|ISSUED)$"),
                delivery_status: str | None = Query(default=None, alias="deliveryStatus", pattern="^(NOT_DISPATCHED|PARTIALLY_DELIVERED|DELIVERED|CANCELLED)$"),
                principal: Principal = Depends(require("order:read")), db: Session = Depends(get_db)):
    return out(svc.list_orders(db, principal, status=status, order_type=order_type, search=search, customer_id=customer_id, limit=limit, offset=offset, order_number=order_number,
                               customer_code=customer_code, shop=shop, route_id=route_id, date_from=date_from, date_to=date_to, origin=origin, created_by=created_by,
                               preparation_status=preparation_status, discount_status=discount_status, invoice_status=invoice_status, delivery_status=delivery_status))


@router.post("/orders", status_code=201)
def place_order(body: OrderCreate, response: Response, key: str = _KEY, principal: Principal = Depends(require_any("order:place", "order:create")), db: Session = Depends(get_db)):
    """The single way to create an order, whoever the caller is. The result is always a CUSTOMER_ORDER in SUBMITTED state: no stock moves and nothing is invoiced here (stock is
    reserved when the agency approves it). Prices come from the approved price lists only. A repeat with the same Idempotency-Key and body returns the first order; a different body is a 409."""
    if principal.role == "CUSTOMER":
        if body.customer_id is not None:
            raise forbidden("A customer can only order for their own account")
        order, replayed = svc.place_order(db, principal, body, key)
    else:
        if body.customer_id is None:
            raise bad_request("CUSTOMER_REQUIRED", "Choose the customer this order is for")
        order, replayed = prep.place_for_customer(db, principal, OrderForCustomerCreate(customer_id=body.customer_id, items=body.items, notes=body.notes), key)
    if replayed:
        response.status_code = 200
    return out({**order, "replayed": replayed})


# ---- order drafts (D1): the creator's private working copy; nothing is invoiced, paid, reserved or moved until the creator submits it ------------------------------------
_DRAFT_ACCESS = require_any("order:place", "order:create")


@router.get("/order-drafts")
def list_order_drafts(status: str = Query(default="DRAFT", pattern="^(DRAFT|SUBMITTED|DISCARDED)$"), principal: Principal = Depends(_DRAFT_ACCESS), db: Session = Depends(get_db)):
    return out(drafts.list_drafts(db, principal, status))


@router.post("/order-drafts", status_code=201)
def create_order_draft(body: OrderDraftIn, response: Response, key: str = _KEY, principal: Principal = Depends(_DRAFT_ACCESS), db: Session = Depends(get_db)):
    d, replayed = drafts.create_draft(db, principal, body, key)
    if replayed:
        response.status_code = 200
    return out(d)


@router.get("/order-drafts/{draft_id}")
def get_order_draft(draft_id: UUID, principal: Principal = Depends(_DRAFT_ACCESS), db: Session = Depends(get_db)):
    return out(drafts.get_draft(db, principal, draft_id))


@router.put("/order-drafts/{draft_id}")
def update_order_draft(draft_id: UUID, body: OrderDraftUpdate, principal: Principal = Depends(_DRAFT_ACCESS), db: Session = Depends(get_db)):
    return out(drafts.update_draft(db, principal, draft_id, body))


@router.delete("/order-drafts/{draft_id}", status_code=204)
def discard_order_draft(draft_id: UUID, principal: Principal = Depends(_DRAFT_ACCESS), db: Session = Depends(get_db)):
    drafts.discard_draft(db, principal, draft_id)
    return Response(status_code=204)


@router.post("/order-drafts/{draft_id}/submit", status_code=201)
def submit_order_draft(draft_id: UUID, body: OrderDraftSubmit, response: Response, principal: Principal = Depends(_DRAFT_ACCESS), db: Session = Depends(get_db)):
    order, replayed = drafts.submit_draft(db, principal, draft_id, body.rev)
    if replayed:
        response.status_code = 200
    return out({**order, "replayed": replayed})


@router.post("/orders/quote")
def quote_order(body: OrderCreate, principal: Principal = Depends(require_any("order:place", "order:create")), db: Session = Depends(get_db)):
    """Server-side price and discount preview for the Create Bill screen. Creates nothing: no order, reservation, stock movement or invoice."""
    return out(prep.quote(db, principal, body))


@router.get("/orders/reservations")
def reservations(status: str | None = Query(default=None, pattern="^(ACTIVE|CONSUMED|RELEASED)$"), product_id: UUID | None = Query(default=None, alias="productId"),
                 order_id: UUID | None = Query(default=None, alias="orderId"), limit: int = Query(default=100, ge=1, le=300), offset: int = Query(default=0, ge=0),
                 _: Principal = Depends(require("order:manage")), db: Session = Depends(get_db)):
    return out(svc.list_reservations(db, status=status, product_id=product_id, order_id=order_id, limit=limit, offset=offset))


# ---- P1: orders placed for a customer, preparation, the overall bill discount, rejection (all off until the app setting `orders.preparation_flow` is on) --------------------------------
@router.get("/orders/flow")
def order_flow(_: Principal = Depends(require("order:read")), db: Session = Depends(get_db)):
    """Whether order preparation / placing orders for customers is switched on (the screens show their new controls only then)."""
    return {"enabled": prep.flow_on(db)}


@router.get("/orders/customer-picker")
def customer_picker(search: str | None = Query(default=None, max_length=100), limit: int = Query(default=25, ge=1, le=50), route_id: UUID | None = Query(default=None, alias="routeId"), principal: Principal = Depends(require("order:create")), db: Session = Depends(get_db)):
    """Profile fields only (shop, owner, city, phone): choosing a customer for an order shows no balance, credit, invoice or payment."""
    return out(prep.customer_picker(db, principal, search, limit, route_id))


@router.post("/orders/for-customer", status_code=201)
def place_for_customer(body: OrderForCustomerCreate, response: Response, key: str = _KEY, principal: Principal = Depends(require("order:create")), db: Session = Depends(get_db)):
    order, replayed = prep.place_for_customer(db, principal, body, key)
    if replayed:
        response.status_code = 200
    return out({**order, "replayed": replayed})


@router.post("/orders/{order_id}/reject")
def reject_order(order_id: UUID, body: RejectIn, principal: Principal = Depends(require("order:manage")), db: Session = Depends(get_db)):
    return out(prep.reject(db, principal, order_id, body.reason, body.internal_note))


@router.post("/orders/{order_id}/preparation/start")
def prepare_start(order_id: UUID, principal: Principal = Depends(require("order:manage")), db: Session = Depends(get_db)):
    return out(prep.prepare_start(db, principal, order_id))


@router.put("/orders/{order_id}/preparation")
def prepare_set(order_id: UUID, body: PrepareIn, principal: Principal = Depends(require("order:manage")), db: Session = Depends(get_db)):
    return out(prep.prepare_set(db, principal, order_id, body))


@router.post("/orders/{order_id}/preparation/confirm")
def prepare_confirm(order_id: UUID, body: RevIn, principal: Principal = Depends(require("order:manage")), db: Session = Depends(get_db)):
    return out(prep.prepare_confirm(db, principal, order_id, body.expected_rev))


@router.put("/orders/{order_id}/discount")
def discount_set(order_id: UUID, body: DiscountIn, principal: Principal = Depends(require("order:manage")), db: Session = Depends(get_db)):
    return out(prep.discount_set(db, principal, order_id, body))


@router.post("/orders/{order_id}/discount/request")
def discount_request(order_id: UUID, body: DiscountRequestIn, principal: Principal = Depends(require("order:manage")), db: Session = Depends(get_db)):
    return out(prep.discount_request(db, principal, order_id, body))


@router.post("/orders/{order_id}/discount/apply-default")
def discount_apply_default(order_id: UUID, body: RevIn, principal: Principal = Depends(require("order:manage")), db: Session = Depends(get_db)):
    return out(prep.discount_apply_default(db, principal, order_id, body.expected_rev))


@router.get("/orders/discount-requests")
def discount_requests(status: str | None = Query(default=None, pattern="^(PENDING|APPROVED|REJECTED|SUPERSEDED)$"), order_id: UUID | None = Query(default=None, alias="orderId"),
                      principal: Principal = Depends(require("order:manage")), db: Session = Depends(get_db)):
    return out(prep.discount_requests(db, principal, status, order_id))


@router.post("/orders/discount-requests/{request_id}/decide")
def discount_decide(request_id: UUID, body: DiscountDecisionIn, principal: Principal = Depends(require("discount:approve")), db: Session = Depends(get_db)):
    return out(prep.discount_decide(db, principal, request_id, body.approve, body.note))


@router.post("/orders/{order_id}/discount/confirm")
def discount_confirm(order_id: UUID, body: RevIn, principal: Principal = Depends(require("order:manage")), db: Session = Depends(get_db)):
    return out(prep.discount_confirm(db, principal, order_id, body.expected_rev))


@router.post("/orders/{order_id}/generate-invoice")
def generate_invoice(order_id: UUID, body: RevIn, key: str | None = Header(default=None, alias="Idempotency-Key", min_length=8, max_length=100),
                     principal: Principal = Depends(require("order:manage")), db: Session = Depends(get_db)):
    return out(prep.generate_invoice(db, principal, order_id, body.expected_rev, key))


@router.post("/orders/{order_id}/issue-invoice")
def issue_invoice(order_id: UUID, body: RevIn, key: str | None = Header(default=None, alias="Idempotency-Key", min_length=8, max_length=100),
                  principal: Principal = Depends(require("order:manage")), _inv: Principal = Depends(require("invoice:manage")), db: Session = Depends(get_db)):
    return out(prep.issue_invoice(db, principal, order_id, body.expected_rev, key))


@router.post("/orders/{order_id}/sync-invoice")
def sync_invoice(order_id: UUID, body: RevIn, principal: Principal = Depends(require("order:manage")), db: Session = Depends(get_db)):
    return out(prep.sync_invoice(db, principal, order_id, body.expected_rev))


@router.get("/orders/{order_id}")
def get_order(order_id: UUID, principal: Principal = Depends(require("order:read")), db: Session = Depends(get_db)):
    return out(svc.get_order(db, principal, order_id))


@router.post("/orders/{order_id}/cancel")
def cancel_order(order_id: UUID, body: CancelIn, principal: Principal = Depends(require("order:cancel")), db: Session = Depends(get_db)):
    return out(svc.cancel_order(db, principal, order_id, body.reason))


@router.post("/orders/{order_id}/confirm")
def confirm_order(order_id: UUID, body: ConfirmIn, principal: Principal = Depends(require("order:manage")), db: Session = Depends(get_db)):
    if body.discount is not None or prep.lock_applies(db, order_id):   # with E1 installed every approval of a customer order goes through approve(), which locks it
        return out(prep.approve(db, principal, order_id, body.godown_id, body.note, body.discount))
    return out(svc.confirm_order(db, principal, order_id, body.godown_id, body.note))


@router.post("/orders/{order_id}/edit-preview")
def edit_preview(order_id: UUID, body: OrderEditIn, principal: Principal = Depends(require("order:manage")), db: Session = Depends(get_db)):
    return out(prep.edit_preview(db, order_id, body))


@router.put("/orders/{order_id}")
def edit_order(order_id: UUID, body: OrderEditIn, principal: Principal = Depends(require("order:manage")), db: Session = Depends(get_db)):
    return out(prep.edit_submitted(db, principal, order_id, body))


@router.post("/orders/{order_id}/replace", status_code=201)
def replace_order(order_id: UUID, body: ReplaceIn, principal: Principal = Depends(require("order:manage")), db: Session = Depends(get_db)):
    return out(prep.replace(db, principal, order_id, body.reason))


@router.get("/orders/{order_id}/approval-preview")
def approval_preview(order_id: UUID, type: str = Query(default="NONE", pattern="^(NONE|DEFAULT|PERCENT|FIXED)$"), value: Decimal = Query(default=Decimal("0"), ge=0, le=100_000_000),
                     principal: Principal = Depends(require("order:manage")), db: Session = Depends(get_db)):
    return out(prep.approval_preview(db, order_id, type, value))


@router.post("/orders/{order_id}/invoice")
def invoice_order(order_id: UUID, principal: Principal = Depends(require("order:manage")), db: Session = Depends(get_db)):
    if prep.flow_on(db):   # the database refuses it as well; this gives the clean message
        raise AppError(409, "USE_ORDER_PREPARATION", "With order preparation on, prepare the order and generate its invoice from there")
    return out(svc.invoice_order(db, principal, order_id))


@router.post("/orders/{order_id}/fulfil")
def fulfil_order(order_id: UUID, body: FulfilIn, key: str = _KEY, principal: Principal = Depends(require("order:manage")), db: Session = Depends(get_db)):
    order, replayed = svc.fulfil_order(db, principal, order_id, body, key)
    return out({**order, "replayed": replayed})


# ---- salesman sales ------------------------------------------------------------------------------------------------------------------------------------------
# The two reads below are view-only ("sale:view"): the salesman dashboard and the shop list of the location request use them even while Direct Route Sales are off.
@router.get("/sales/dashboard")
def sales_dashboard(principal: Principal = Depends(require("sale:view")), db: Session = Depends(get_db)):
    return out(svc.sales_dashboard(db, principal))


@router.get("/sales/customers")
def sale_customers(search: str | None = Query(default=None, max_length=100), _: Principal = Depends(require("sale:view")), db: Session = Depends(get_db)):
    return out(svc.sale_customers(db, search))


@router.post("/sales", status_code=201)
def create_sale(body: SaleCreate, response: Response, key: str = _KEY, principal: Principal = Depends(require("sale:direct")), db: Session = Depends(get_db)):
    """A direct route sale: the salesman sells from his OWN vehicle. Priced from approved prices only; stock leaves his vehicle exactly once (sale_post)."""
    order, replayed = svc.create_sale(db, principal, body, key)
    if replayed:
        response.status_code = 200
        response.headers["Idempotent-Replay"] = "true"
    return out(order)


@router.get("/sales")
def list_sales(search: str | None = Query(default=None, max_length=100), limit: int = Query(default=50, ge=1, le=200), offset: int = Query(default=0, ge=0),
               _: Principal = Depends(require("sale:read")), db: Session = Depends(get_db)):
    return out(svc.list_orders(db, status=None, order_type="FIELD_SALE", search=search, customer_id=None, limit=limit, offset=offset))


# ---- returns ----------------------------------------------------------------------------------------------------------------------------------------------
@router.get("/returns/eligible")
def eligible(order_id: UUID = Query(alias="orderId"), _: Principal = Depends(require("return:read")), db: Session = Depends(get_db)):
    return out(rsvc.eligible_items(db, order_id))


@router.get("/returns")
def list_returns(status: str | None = Query(default=None, pattern="^(REQUESTED|APPROVED|REJECTED|COMPLETED)$"), search: str | None = Query(default=None, max_length=100),
                 limit: int = Query(default=50, ge=1, le=200), offset: int = Query(default=0, ge=0), _: Principal = Depends(require("return:read")), db: Session = Depends(get_db)):
    return out(rsvc.list_returns(db, status=status, search=search, limit=limit, offset=offset))


@router.post("/returns", status_code=201)
def create_return(body: ReturnCreate, principal: Principal = Depends(require("return:request")), db: Session = Depends(get_db)):
    return out(rsvc.create_return(db, principal, body))


@router.get("/returns/inspectors")
def return_inspectors(_: Principal = Depends(require("return:manage")), db: Session = Depends(get_db)):
    return out(rsvc.inspectors(db))


@router.get("/returns/assigned")
def assigned_returns(_: Principal = Depends(require("return:inspect")), db: Session = Depends(get_db)):
    return out(rsvc.assigned_returns(db))


@router.get("/returns/assigned/{return_id}")
def assigned_return(return_id: UUID, _: Principal = Depends(require("return:inspect")), db: Session = Depends(get_db)):
    return out(rsvc.assigned_return(db, return_id))


@router.post("/returns/assigned/{return_id}/reply")
def inspect_return(return_id: UUID, body: ReturnInspect, principal: Principal = Depends(require("return:inspect")), db: Session = Depends(get_db)):
    return out(rsvc.inspect_return(db, principal, return_id, body))


@router.post("/returns/{return_id}/assign")
def assign_return(return_id: UUID, body: ReturnAssign, principal: Principal = Depends(require("return:manage")), db: Session = Depends(get_db)):
    return out(rsvc.assign_return(db, principal, return_id, body))


@router.get("/returns/{return_id}")
def get_return(return_id: UUID, principal: Principal = Depends(require("return:read")), db: Session = Depends(get_db)):
    return out(rsvc.get_return(db, principal, return_id))


@router.post("/returns/{return_id}/resolve")
def resolve_return(return_id: UUID, body: ReturnResolve, principal: Principal = Depends(require("return:manage")), db: Session = Depends(get_db)):
    return out(rsvc.resolve_return(db, principal, return_id, body))


# ---- daily vehicle closing ------------------------------------------------------------------------------------------------------------------------------------
@router.get("/closings/preview")
def closing_preview(vehicle_id: UUID | None = Query(default=None, alias="vehicleId"), principal: Principal = Depends(require("closing:submit")), db: Session = Depends(get_db)):
    return out(rsvc.closing_preview(db, principal, vehicle_id))


@router.get("/closings")
def list_closings(status: str | None = Query(default=None, pattern="^(SUBMITTED|REVIEWED|REJECTED)$"), limit: int = Query(default=50, ge=1, le=200), offset: int = Query(default=0, ge=0),
                  _: Principal = Depends(require("closing:read")), db: Session = Depends(get_db)):
    return out(rsvc.list_closings(db, status=status, limit=limit, offset=offset))


@router.post("/closings", status_code=201)
def submit_closing(body: ClosingCreate, principal: Principal = Depends(require("closing:submit")), db: Session = Depends(get_db)):
    return out(rsvc.submit_closing(db, principal, body))


@router.get("/closings/{closing_id}")
def get_closing(closing_id: UUID, _: Principal = Depends(require("closing:read")), db: Session = Depends(get_db)):
    return out(rsvc.get_closing(db, closing_id))


@router.post("/closings/{closing_id}/review")
def review_closing(closing_id: UUID, body: ClosingReview, principal: Principal = Depends(require("closing:review")), db: Session = Depends(get_db)):
    return out(rsvc.review_closing(db, principal, closing_id, body.approve, body.note))
