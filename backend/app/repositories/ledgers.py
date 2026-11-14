import uuid

from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.models import StockMove, WalletLedger


def stock_available(db: Session, product_id: uuid.UUID) -> int:
    return int(db.scalar(select(func.coalesce(func.sum(StockMove.pieces), 0)).where(StockMove.product_id == product_id)))


def stock_balances(db: Session, product_ids: list[uuid.UUID]) -> dict[uuid.UUID, int]:
    if not product_ids:
        return {}
    rows = db.execute(select(StockMove.product_id, func.sum(StockMove.pieces)).where(StockMove.product_id.in_(product_ids))
                      .group_by(StockMove.product_id)).all()
    out = {pid: 0 for pid in product_ids}
    out.update({pid: int(total) for pid, total in rows})
    return out


def wallet_balance(db: Session, customer_id: uuid.UUID) -> int:
    return int(db.scalar(select(func.coalesce(func.sum(WalletLedger.paise), 0)).where(WalletLedger.customer_id == customer_id)))
