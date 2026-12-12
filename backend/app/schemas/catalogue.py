import re
from typing import Annotated

from pydantic import StringConstraints
from datetime import datetime
from decimal import Decimal
from uuid import UUID

from pydantic import Field, field_validator, model_validator

from .common import CamelModel

Money = Decimal  # NUMERIC(14,2) in the database, Decimal in Python: never float


class PackagingOut(CamelModel):
    """Quantities only. Intermediate (half / quarter case) PRICES are internal and never part of the catalogue."""
    pieces_per_case: int | None
    half_case_pieces: int | None
    quarter_case_pieces: int | None


class PendingPriceOut(CamelModel):
    id: UUID
    piece_mrp: Decimal | None
    case_mrp: Decimal | None
    retailer_case_price: Decimal | None  # None = "Pending retailer price": an administrator has not entered it yet
    created_at: datetime


class UpdateOutcome(CamelModel):
    """What one edit did. Fields in `applied` are already in effect; fields in `pending` wait for an administrator and the approved values stay active until then."""
    applied: list[str] = []
    pending: list[str] = []
    request_id: UUID | None = None
    message: str | None = None


class ProductOut(CamelModel):
    """The catalogue presentation: image, name, code, category, brand, pieces per case, piece MRP, case MRP, retailer price per case, status.
    There is deliberately no retailer price per piece anywhere in this shape."""
    id: UUID
    product_code: str
    name: str
    description: str | None
    barcode: str | None
    status: str
    category_id: UUID | None
    category: str | None
    brand_id: UUID | None
    brand: str | None
    manufacturer_id: UUID | None
    manufacturer: str | None
    image_file_id: UUID | None
    pieces_per_case: int | None
    piece_mrp: Decimal | None = None   # price fields are left out entirely for a salesman (the key is absent), see services.catalogue.build_views
    case_mrp: Decimal | None = None
    retailer_case_price: Decimal | None = None
    price_effective_from: datetime | None = None
    hsn_code: str | None = None
    tax_rate: Decimal | None = None
    packaging: PackagingOut
    pending_price: PendingPriceOut | None = None
    pending_change_requests: int = 0
    rejection_reason: str | None = None
    update_outcome: UpdateOutcome | None = None   # present only on the response to an edit: what was saved now and what went to an administrator


class OrderUnitOut(CamelModel):
    id: UUID
    unit_code: str
    display_name: str
    piece_quantity: int
    amount: Decimal | None


class PriceHistoryOut(CamelModel):
    id: UUID
    piece_mrp: Decimal | None
    case_mrp: Decimal | None
    retailer_case_price: Decimal | None
    pieces_per_case: int | None
    approval_status: str
    effective_from: datetime
    effective_to: datetime | None
    created_by_name: str | None
    approved_by_name: str | None
    created_at: datetime
    approved_at: datetime | None
    rejection_reason: str | None


def _money(v: Decimal) -> Decimal:
    if v.as_tuple().exponent < -2:
        raise ValueError("Amounts have at most two decimal places")
    return v


_HSN_RE = re.compile(r"^[0-9]{4}([0-9]{2}([0-9]{2})?)?$")


def _hsn(v):
    """HSN code typed by hand: optional, digits only, 4, 6 or 8 long. Blank means none."""
    if v is None:
        return None
    t = str(v).strip().replace(" ", "")
    if not t:
        return None
    if not _HSN_RE.match(t):
        raise ValueError("HSN code must be 4, 6 or 8 digits (numbers only)")
    return t


def _money_opt(v):
    return v if v is None else _money(v)


class ProductCreate(CamelModel):
    product_code: Annotated[str, StringConstraints(strip_whitespace=True, min_length=2, max_length=60, pattern=r"^[A-Za-z0-9][A-Za-z0-9._/-]*$")]
    name: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=200)]   # spaces alone are not a name
    description: str | None = Field(default=None, max_length=2000)
    barcode: str | None = Field(default=None, max_length=100)
    category_id: UUID | None = None  # the product's own category; omitted = the brand's default category
    brand_id: UUID | None = None   # required (checked in the service so the message can say why)
    manufacturer_id: UUID | None = None  # ignored: the Brand decides the Manufacturer
    pieces_per_case: int = Field(ge=1, le=100000)
    half_case_pieces: int | None = Field(default=None, ge=1)
    quarter_case_pieces: int | None = Field(default=None, ge=1)
    piece_mrp: Decimal = Field(ge=0, max_digits=14, decimal_places=2)
    retailer_case_price: Decimal | None = Field(default=None, ge=0, max_digits=14, decimal_places=2)  # optional: an administrator can enter it later
    hsn_code: str | None = None
    approve_now: bool = False

    _m1 = field_validator("piece_mrp", "retailer_case_price")(_money_opt)
    _h = field_validator("hsn_code", mode="before")(_hsn)

    @field_validator("barcode", "description", mode="before")
    @classmethod
    def _blank(cls, v):
        return None if isinstance(v, str) and not v.strip() else v


class ProductUpdate(CamelModel):
    name: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=200)] | None = None
    description: str | None = Field(default=None, max_length=2000)
    barcode: str | None = Field(default=None, max_length=100)
    category_id: UUID | None = None
    brand_id: UUID | None = None
    manufacturer_id: UUID | None = None
    clear_brand: bool = False
    clear_manufacturer: bool = False
    clear_barcode: bool = False
    hsn_code: str | None = None
    clear_hsn: bool = False
    status: str | None = Field(default=None, pattern="^(APPROVED|INACTIVE)$")

    _h = field_validator("hsn_code", mode="before")(_hsn)


class PackagingUpdate(CamelModel):
    pieces_per_case: int = Field(ge=1, le=100000)
    half_case_pieces: int | None = Field(default=None, ge=1)
    quarter_case_pieces: int | None = Field(default=None, ge=1)


class PriceProposal(CamelModel):
    piece_mrp: Decimal = Field(ge=0, max_digits=14, decimal_places=2)
    retailer_case_price: Decimal | None = Field(default=None, ge=0, max_digits=14, decimal_places=2)
    approve_now: bool = False

    _m1 = field_validator("piece_mrp", "retailer_case_price")(_money_opt)


class PricingSave(CamelModel):
    """Everything an administrator edits in the Pricing section. Case MRP is not an input: it is always piece MRP x pieces per case."""
    pieces_per_case: int = Field(ge=1, le=100000)
    half_case_pieces: int | None = Field(default=None, ge=1)
    quarter_case_pieces: int | None = Field(default=None, ge=1)
    piece_mrp: Decimal = Field(ge=0, max_digits=14, decimal_places=2)
    retailer_case_price: Decimal | None = Field(default=None, ge=0, max_digits=14, decimal_places=2)
    approve_now: bool = False

    _m1 = field_validator("piece_mrp", "retailer_case_price")(_money_opt)


class RetailerPriceIn(CamelModel):
    retailer_case_price: Decimal = Field(ge=0, max_digits=14, decimal_places=2)

    _m1 = field_validator("retailer_case_price")(_money)


class RejectRequest(CamelModel):
    reason: Annotated[str, StringConstraints(strip_whitespace=True, min_length=3, max_length=500)]


class RejectOptional(CamelModel):
    """Rejecting a price or a product edit may come with a reason, but does not need one."""
    reason: Annotated[str, StringConstraints(strip_whitespace=True, max_length=500)] | None = None


class SetImageRequest(CamelModel):
    file_id: UUID


class MasterIn(CamelModel):
    name: str = Field(min_length=1, max_length=150)
    description: str | None = Field(default=None, max_length=1000)
    manufacturer_id: UUID | None = None  # brands only
    category_id: UUID | None = None  # brands only
    active: bool = True

    @model_validator(mode="after")
    def _strip(self):
        self.name = self.name.strip()
        if not self.name:
            raise ValueError("A name is required")
        return self


class MasterOut(CamelModel):
    id: UUID
    name: str
    active: bool
    description: str | None = None
    manufacturer_id: UUID | None = None
    manufacturer: str | None = None
    category_id: UUID | None = None
    category: str | None = None
    product_count: int = 0


class LookupOut(CamelModel):
    id: UUID
    name: str
    detail: str | None = None


class ApprovalProduct(CamelModel):
    id: UUID
    product_code: str
    name: str
    created_by_name: str | None
    created_at: datetime
    kind: str


class ApprovalPrice(CamelModel):
    id: UUID
    product_id: UUID
    product_code: str
    product_name: str
    piece_mrp: Decimal | None
    case_mrp: Decimal | None
    retailer_case_price: Decimal | None
    current_retailer_case_price: Decimal | None
    current_piece_mrp: Decimal | None = None
    current_case_mrp: Decimal | None = None
    request_type: str = "Price Change"
    created_by_name: str | None
    created_at: datetime


class ApprovalFieldChange(CamelModel):
    field: str
    label: str
    current: str | None          # the approved value today
    requested: str | None        # what the office staff member asked for
    conflict: bool = False       # the approved value changed after the request was made (an administrator or another approval edited it)


class ApprovalChange(CamelModel):
    id: UUID
    product_id: UUID | None
    product_code: str | None
    product_name: str | None
    request_type: str
    proposed_data: dict
    requested_by_name: str | None
    created_at: datetime
    status: str = "PENDING"
    changes: list[ApprovalFieldChange] = []
    conflict: bool = False


class ApproveChangeBody(CamelModel):
    acknowledge_conflict: bool = False   # the administrator has seen that the approved values moved on since the request and still wants to apply it


class NotificationOut(CamelModel):
    id: UUID
    title: str
    body: str | None
    kind: str
    reference_type: str | None
    reference_id: UUID | None
    read_at: datetime | None
    created_at: datetime


class NotificationsOut(CamelModel):
    unread: int
    items: list[NotificationOut]


class ApprovalsOut(CamelModel):
    products: list[ApprovalProduct]
    prices: list[ApprovalPrice]
    change_requests: list[ApprovalChange]
    stock_inwards: int
    total: int


class UploadUrlRequest(CamelModel):
    purpose: str
    filename: str = Field(min_length=1, max_length=255)
    mime_type: str = Field(min_length=3, max_length=150)
    size_bytes: int
    entity_type: str | None = Field(default=None, max_length=50)
    entity_id: UUID | None = None


class UploadUrlResponse(CamelModel):
    file_id: UUID
    bucket: str
    path: str
    upload_url: str
    token: str
    method: str
    headers: dict[str, str]


class FileOut(CamelModel):
    id: UUID
    bucket_name: str
    original_filename: str
    mime_type: str
    file_size_bytes: int
    upload_status: str


class DownloadUrlItem(CamelModel):
    file_id: UUID
    url: str
    expires_in_seconds: int


class DownloadUrlsResponse(CamelModel):
    items: list[DownloadUrlItem]
    missing: list[UUID]


class DownloadUrlResponse(CamelModel):
    file_id: UUID
    url: str
    expires_in_seconds: int
    filename: str
    mime_type: str
