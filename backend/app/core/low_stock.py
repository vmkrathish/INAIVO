"""The global low-stock default (in CASES). One reader for the dashboard, the stock lists and the reports; a product's own level (products.low_stock_pieces) overrides it."""
from sqlalchemy import text
from sqlalchemy.orm import Session

LOW_STOCK_KEY, LOW_STOCK_MIN, LOW_STOCK_MAX, LOW_STOCK_DEFAULT = "inventory.low_stock_cases", 5, 20, 10


def low_stock_default_cases(db: Session) -> int:
    """The global default low-stock level in CASES. One reader for the dashboard, the stock lists and the reports. A stored value outside 5-20 (written before
    the range existed) is ignored and the built-in default is used, so a warning is never driven by an out-of-range number."""
    raw = db.execute(text("select setting_value #>> '{}' from app_settings where setting_key = :k"), {"k": LOW_STOCK_KEY}).scalar()
    try:
        v = int(raw) if raw is not None and str(raw).isdigit() else None
    except ValueError:
        v = None
    return v if v is not None and LOW_STOCK_MIN <= v <= LOW_STOCK_MAX else LOW_STOCK_DEFAULT
