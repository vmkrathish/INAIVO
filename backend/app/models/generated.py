"""GENERATED from the migrated schema by sqlacodegen. Do not hand-edit.
Regenerate: sqlacodegen --generator declarative --options nojoined "$MIGRATION_DATABASE_URL" > app/models/generated.py
The database (alembic/sql/*.sql) is authoritative; exclusion constraints, triggers, policies and functions are not modelled."""
from sqlalchemy import BigInteger, Boolean, CHAR, CheckConstraint, Column, Date, DateTime, Enum, ForeignKeyConstraint, Index, Integer, Numeric, PrimaryKeyConstraint, SmallInteger, String, Table, Text, UniqueConstraint, Uuid, text
from sqlalchemy.dialects.postgresql import INET, JSONB
from typing import Optional
import datetime
import decimal
import enum
import uuid

from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column, relationship

class Base(DeclarativeBase):
    pass


class AckAction(str, enum.Enum):
    ACCEPTED = 'ACCEPTED'
    QUERIED = 'QUERIED'


class ApprovalStatus(str, enum.Enum):
    PENDING = 'PENDING'
    APPROVED = 'APPROVED'
    REJECTED = 'REJECTED'


class ChangeRequestType(str, enum.Enum):
    NEW_PRODUCT = 'NEW_PRODUCT'
    PRODUCT_UPDATE = 'PRODUCT_UPDATE'
    PRICE_UPDATE = 'PRICE_UPDATE'


class DecisionAction(str, enum.Enum):
    APPROVED = 'APPROVED'
    REJECTED = 'REJECTED'


class InwardStatus(str, enum.Enum):
    PENDING = 'PENDING'
    APPROVED = 'APPROVED'
    REJECTED = 'REJECTED'


class LocationType(str, enum.Enum):
    GODOWN = 'GODOWN'
    VEHICLE = 'VEHICLE'


class PaymentMethod(str, enum.Enum):
    CASH = 'CASH'
    UPI = 'UPI'
    BANK_TRANSFER = 'BANK_TRANSFER'
    OTHER = 'OTHER'


class PayoutMethod(str, enum.Enum):
    CASH = 'CASH'
    UPI = 'UPI'


class ProductStatus(str, enum.Enum):
    PENDING = 'PENDING'
    APPROVED = 'APPROVED'
    REJECTED = 'REJECTED'
    INACTIVE = 'INACTIVE'


class ShopStockSource(str, enum.Enum):
    AGENCY_DELIVERY = 'AGENCY_DELIVERY'
    CUSTOMER_REPORTED = 'CUSTOMER_REPORTED'
    CORRECTION = 'CORRECTION'


class UserRole(str, enum.Enum):
    ADMIN = 'ADMIN'
    OFFICE_STAFF = 'OFFICE_STAFF'
    SALESMAN = 'SALESMAN'
    CUSTOMER = 'CUSTOMER'


class UserStatus(str, enum.Enum):
    ACTIVE = 'ACTIVE'
    INACTIVE = 'INACTIVE'
    SUSPENDED = 'SUSPENDED'


class Categories(Base):
    __tablename__ = 'categories'
    __table_args__ = (
        CheckConstraint('parent_id IS NULL OR parent_id <> id', name='categories_check'),
        ForeignKeyConstraint(['parent_id'], ['categories.id'], name='categories_parent_id_fkey'),
        PrimaryKeyConstraint('id', name='categories_pkey'),
        Index('uq_categories_name', 'name', unique=True)
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    name: Mapped[str] = mapped_column(String(120), nullable=False)
    active: Mapped[bool] = mapped_column(Boolean, nullable=False, server_default=text('true'))
    parent_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    description: Mapped[Optional[str]] = mapped_column(Text)

    parent: Mapped[Optional['Categories']] = relationship('Categories', remote_side=[id], back_populates='parent_reverse')
    parent_reverse: Mapped[list['Categories']] = relationship('Categories', remote_side=[parent_id], back_populates='parent')
    products: Mapped[list['Products']] = relationship('Products', back_populates='category')


class HsnTaxCodes(Base):
    __tablename__ = 'hsn_tax_codes'
    __table_args__ = (
        CheckConstraint('(cgst_rate + sgst_rate) = tax_rate AND igst_rate = tax_rate', name='hsn_tax_codes_check'),
        CheckConstraint('cgst_rate >= 0::numeric', name='hsn_tax_codes_cgst_rate_check'),
        CheckConstraint('igst_rate >= 0::numeric', name='hsn_tax_codes_igst_rate_check'),
        CheckConstraint('sgst_rate >= 0::numeric', name='hsn_tax_codes_sgst_rate_check'),
        CheckConstraint('tax_rate >= 0::numeric AND tax_rate <= 100::numeric', name='hsn_tax_codes_tax_rate_check'),
        PrimaryKeyConstraint('id', name='hsn_tax_codes_pkey'),
        UniqueConstraint('hsn_code', name='hsn_tax_codes_hsn_code_key')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    hsn_code: Mapped[str] = mapped_column(String(20), nullable=False)
    description: Mapped[str] = mapped_column(Text, nullable=False)
    tax_rate: Mapped[decimal.Decimal] = mapped_column(Numeric(5, 2), nullable=False)
    cgst_rate: Mapped[decimal.Decimal] = mapped_column(Numeric(5, 2), nullable=False)
    sgst_rate: Mapped[decimal.Decimal] = mapped_column(Numeric(5, 2), nullable=False)
    igst_rate: Mapped[decimal.Decimal] = mapped_column(Numeric(5, 2), nullable=False)
    active: Mapped[bool] = mapped_column(Boolean, nullable=False, server_default=text('true'))

    products: Mapped[list['Products']] = relationship('Products', back_populates='hsn_tax_codes')


class InvoiceVersions(Base):
    __tablename__ = 'invoice_versions'
    __table_args__ = (
        CheckConstraint('cgst_total >= 0::numeric', name='invoice_versions_cgst_total_check'),
        CheckConstraint('discount_total >= 0::numeric', name='invoice_versions_discount_total_check'),
        CheckConstraint('grand_total = (subtotal - discount_total + cgst_total + sgst_total + igst_total - wallet_adjustment + round_off)', name='invoice_versions_check'),
        CheckConstraint('igst_total >= 0::numeric', name='invoice_versions_igst_total_check'),
        CheckConstraint("payment_status::text = ANY (ARRAY['UNPAID'::character varying, 'PARTIALLY_PAID'::character varying, 'PAID'::character varying]::text[])", name='invoice_versions_payment_status_check'),
        CheckConstraint('sgst_total >= 0::numeric', name='invoice_versions_sgst_total_check'),
        CheckConstraint('subtotal >= 0::numeric', name='invoice_versions_subtotal_check'),
        CheckConstraint('version_number >= 1', name='invoice_versions_version_number_check'),
        CheckConstraint('wallet_adjustment >= 0::numeric', name='invoice_versions_wallet_adjustment_check'),
        ForeignKeyConstraint(['created_by'], ['users.id'], name='invoice_versions_created_by_fkey'),
        ForeignKeyConstraint(['invoice_id'], ['invoices.id'], name='invoice_versions_invoice_id_fkey'),
        PrimaryKeyConstraint('id', name='invoice_versions_pkey'),
        UniqueConstraint('invoice_id', 'id', name='invoice_versions_invoice_id_id_key'),
        UniqueConstraint('invoice_id', 'version_number', name='invoice_versions_invoice_id_version_number_key')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    invoice_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    version_number: Mapped[int] = mapped_column(Integer, nullable=False)
    subtotal: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False)
    discount_total: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False, server_default=text('0'))
    cgst_total: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False, server_default=text('0'))
    sgst_total: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False, server_default=text('0'))
    igst_total: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False, server_default=text('0'))
    wallet_adjustment: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False, server_default=text('0'))
    round_off: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False, server_default=text('0'))
    grand_total: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False)
    payment_status: Mapped[str] = mapped_column(String(30), nullable=False, server_default=text("'UNPAID'::character varying"))
    created_by: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    revision_reason: Mapped[Optional[str]] = mapped_column(Text)

    users: Mapped['Users'] = relationship('Users', back_populates='invoice_versions')
    invoice: Mapped['Invoices'] = relationship('Invoices', foreign_keys=[invoice_id], back_populates='invoice_versions_invoice')
    invoices_id_current_version: Mapped[list['Invoices']] = relationship('Invoices', foreign_keys='[Invoices.id, Invoices.current_version_id]', back_populates='invoice_versions')
    invoice_acknowledgements: Mapped[list['InvoiceAcknowledgements']] = relationship('InvoiceAcknowledgements', back_populates='invoice_version')
    invoice_items: Mapped[list['InvoiceItems']] = relationship('InvoiceItems', back_populates='invoice_version')


class Invoices(Base):
    __tablename__ = 'invoices'
    __table_args__ = (
        CheckConstraint("status::text = ANY (ARRAY['ISSUED'::character varying, 'REVISION_PENDING'::character varying, 'ACKNOWLEDGED'::character varying, 'CANCELLED'::character varying]::text[])", name='invoices_status_check'),
        ForeignKeyConstraint(['created_by'], ['users.id'], name='invoices_created_by_fkey'),
        ForeignKeyConstraint(['customer_id'], ['customers.id'], name='invoices_customer_id_fkey'),
        ForeignKeyConstraint(['id', 'current_version_id'], ['invoice_versions.invoice_id', 'invoice_versions.id'], deferrable=True, initially='DEFERRED', name='fk_invoices_current_version'),
        ForeignKeyConstraint(['order_id'], ['orders.id'], name='invoices_order_id_fkey'),
        PrimaryKeyConstraint('id', name='invoices_pkey'),
        UniqueConstraint('invoice_number', name='invoices_invoice_number_key'),
        Index('ix_invoices_customer', 'customer_id', 'invoice_date'),
        Index('ix_invoices_order', 'order_id')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    invoice_number: Mapped[str] = mapped_column(String(50), nullable=False)
    customer_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    invoice_date: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    status: Mapped[str] = mapped_column(String(30), nullable=False, server_default=text("'ISSUED'::character varying"))
    created_by: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    order_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    current_version_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)

    invoice_versions_invoice: Mapped[list['InvoiceVersions']] = relationship('InvoiceVersions', foreign_keys='[InvoiceVersions.invoice_id]', back_populates='invoice')
    users: Mapped['Users'] = relationship('Users', back_populates='invoices')
    customer: Mapped['Customers'] = relationship('Customers', back_populates='invoices')
    invoice_versions: Mapped[Optional['InvoiceVersions']] = relationship('InvoiceVersions', foreign_keys=[id, current_version_id], back_populates='invoices_id_current_version')
    order: Mapped[Optional['Orders']] = relationship('Orders', back_populates='invoices')
    returns: Mapped[list['Returns']] = relationship('Returns', back_populates='invoice')
    payment_allocations: Mapped[list['PaymentAllocations']] = relationship('PaymentAllocations', back_populates='invoice')


class Manufacturers(Base):
    __tablename__ = 'manufacturers'
    __table_args__ = (
        PrimaryKeyConstraint('id', name='manufacturers_pkey'),
        UniqueConstraint('name', name='manufacturers_name_key')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    name: Mapped[str] = mapped_column(String(150), nullable=False)
    active: Mapped[bool] = mapped_column(Boolean, nullable=False, server_default=text('true'))
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    contact_details: Mapped[Optional[object]] = mapped_column(JSONB)

    brands: Mapped[list['Brands']] = relationship('Brands', back_populates='manufacturer')
    products: Mapped[list['Products']] = relationship('Products', back_populates='manufacturer')


class OutboxEvents(Base):
    __tablename__ = 'outbox_events'
    __table_args__ = (
        CheckConstraint('attempts >= 0', name='outbox_events_attempts_check'),
        CheckConstraint("status::text = ANY (ARRAY['PENDING'::character varying, 'PROCESSED'::character varying, 'FAILED'::character varying]::text[])", name='outbox_events_status_check'),
        PrimaryKeyConstraint('id', name='outbox_events_pkey'),
        UniqueConstraint('dedupe_key', name='outbox_events_dedupe_key_key'),
        Index('ix_outbox_due', 'status', 'next_attempt_at')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    event_type: Mapped[str] = mapped_column(String(120), nullable=False)
    aggregate_type: Mapped[str] = mapped_column(String(100), nullable=False)
    aggregate_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    payload: Mapped[object] = mapped_column(JSONB, nullable=False)
    status: Mapped[str] = mapped_column(String(30), nullable=False, server_default=text("'PENDING'::character varying"))
    attempts: Mapped[int] = mapped_column(Integer, nullable=False, server_default=text('0'))
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    dedupe_key: Mapped[Optional[str]] = mapped_column(String(150))
    last_error: Mapped[Optional[str]] = mapped_column(Text)
    next_attempt_at: Mapped[Optional[datetime.datetime]] = mapped_column(DateTime(True), server_default=text('now()'))
    processed_at: Mapped[Optional[datetime.datetime]] = mapped_column(DateTime(True))


class PriceCategories(Base):
    __tablename__ = 'price_categories'
    __table_args__ = (
        PrimaryKeyConstraint('id', name='price_categories_pkey'),
        UniqueConstraint('name', name='price_categories_name_key')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    name: Mapped[str] = mapped_column(String(120), nullable=False)
    active: Mapped[bool] = mapped_column(Boolean, nullable=False, server_default=text('true'))
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    description: Mapped[Optional[str]] = mapped_column(Text)

    price_category_products: Mapped[list['PriceCategoryProducts']] = relationship('PriceCategoryProducts', back_populates='price_category')
    product_prices: Mapped[list['ProductPrices']] = relationship('ProductPrices', back_populates='price_category')


class Routes(Base):
    __tablename__ = 'routes'
    __table_args__ = (
        PrimaryKeyConstraint('id', name='routes_pkey'),
        UniqueConstraint('route_name', name='routes_route_name_key')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    route_name: Mapped[str] = mapped_column(String(150), nullable=False)
    active: Mapped[bool] = mapped_column(Boolean, nullable=False, server_default=text('true'))
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    description: Mapped[Optional[str]] = mapped_column(Text)

    customers: Mapped[list['Customers']] = relationship('Customers', back_populates='route')
    salesman_route_assignments: Mapped[list['SalesmanRouteAssignments']] = relationship('SalesmanRouteAssignments', back_populates='route')
    customer_route_assignments: Mapped[list['CustomerRouteAssignments']] = relationship('CustomerRouteAssignments', back_populates='route')


class StatusTransitions(Base):
    __tablename__ = 'status_transitions'
    __table_args__ = (
        PrimaryKeyConstraint('entity', 'from_status', 'to_status', name='status_transitions_pkey'),
    )

    entity: Mapped[str] = mapped_column(String(40), primary_key=True)
    from_status: Mapped[str] = mapped_column(String(30), primary_key=True)
    to_status: Mapped[str] = mapped_column(String(30), primary_key=True)


class Suppliers(Base):
    __tablename__ = 'suppliers'
    __table_args__ = (
        PrimaryKeyConstraint('id', name='suppliers_pkey'),
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    name: Mapped[str] = mapped_column(String(200), nullable=False)
    active: Mapped[bool] = mapped_column(Boolean, nullable=False, server_default=text('true'))
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    gstin: Mapped[Optional[str]] = mapped_column(String(15))
    phone: Mapped[Optional[str]] = mapped_column(String(20))
    address: Mapped[Optional[str]] = mapped_column(Text)

    purchase_orders: Mapped[list['PurchaseOrders']] = relationship('PurchaseOrders', back_populates='supplier')
    stock_inwards: Mapped[list['StockInwards']] = relationship('StockInwards', back_populates='supplier')


class Users(Base):
    __tablename__ = 'users'
    __table_args__ = (
        CheckConstraint('email IS NULL OR email::text = lower(email::text)', name='users_email_check'),
        CheckConstraint('failed_login_count >= 0', name='users_failed_login_count_check'),
        CheckConstraint("phone::text ~ '^[0-9+]{8,20}$'::text", name='users_phone_check'),
        ForeignKeyConstraint(['created_by'], ['users.id'], name='users_created_by_fkey'),
        ForeignKeyConstraint(['updated_by'], ['users.id'], name='users_updated_by_fkey'),
        PrimaryKeyConstraint('id', name='users_pkey'),
        UniqueConstraint('phone', name='uq_users_phone'),
        Index('ix_users_role_status', 'role', 'status'),
        Index('uq_users_email', 'email', postgresql_where='(email IS NOT NULL)', unique=True)
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    full_name: Mapped[str] = mapped_column(String(150), nullable=False)
    phone: Mapped[str] = mapped_column(String(20), nullable=False)
    password_hash: Mapped[str] = mapped_column(Text, nullable=False)
    role: Mapped[UserRole] = mapped_column(Enum(UserRole, values_callable=lambda cls: [member.value for member in cls], name='user_role'), nullable=False)
    status: Mapped[UserStatus] = mapped_column(Enum(UserStatus, values_callable=lambda cls: [member.value for member in cls], name='user_status'), nullable=False, server_default=text("'ACTIVE'::user_status"))
    failed_login_count: Mapped[int] = mapped_column(Integer, nullable=False, server_default=text('0'))
    must_change_password: Mapped[bool] = mapped_column(Boolean, nullable=False, server_default=text('false'))
    password_changed_at: Mapped[Optional[datetime.datetime]] = mapped_column(DateTime(True))
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    updated_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    email: Mapped[Optional[str]] = mapped_column(String(255))
    locked_until: Mapped[Optional[datetime.datetime]] = mapped_column(DateTime(True))
    last_login_at: Mapped[Optional[datetime.datetime]] = mapped_column(DateTime(True))
    created_by: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    updated_by: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    avatar_file_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)

    invoice_versions: Mapped[list['InvoiceVersions']] = relationship('InvoiceVersions', back_populates='users')
    invoices: Mapped[list['Invoices']] = relationship('Invoices', back_populates='users')
    users: Mapped[Optional['Users']] = relationship('Users', remote_side=[id], foreign_keys=[created_by], back_populates='users_reverse')
    users_reverse: Mapped[list['Users']] = relationship('Users', remote_side=[created_by], foreign_keys=[created_by], back_populates='users')
    users_: Mapped[Optional['Users']] = relationship('Users', remote_side=[id], foreign_keys=[updated_by], back_populates='users__reverse')
    users__reverse: Mapped[list['Users']] = relationship('Users', remote_side=[updated_by], foreign_keys=[updated_by], back_populates='users_')
    announcements: Mapped[list['Announcements']] = relationship('Announcements', back_populates='users')
    app_settings: Mapped[list['AppSettings']] = relationship('AppSettings', back_populates='users')
    audit_logs: Mapped[list['AuditLogs']] = relationship('AuditLogs', back_populates='actor_user')
    customers_created_by: Mapped[list['Customers']] = relationship('Customers', foreign_keys='[Customers.created_by]', back_populates='users')
    customers_updated_by: Mapped[list['Customers']] = relationship('Customers', foreign_keys='[Customers.updated_by]', back_populates='users_')
    customers_user: Mapped['Customers'] = relationship('Customers', uselist=False, foreign_keys='[Customers.user_id]', back_populates='users_user')
    device_tokens: Mapped[list['DeviceTokens']] = relationship('DeviceTokens', back_populates='user')
    file_assets: Mapped[list['FileAssets']] = relationship('FileAssets', back_populates='owner_user')
    idempotency_keys: Mapped[list['IdempotencyKeys']] = relationship('IdempotencyKeys', back_populates='user')
    notifications: Mapped[list['Notifications']] = relationship('Notifications', back_populates='recipient_user')
    purchase_orders: Mapped[list['PurchaseOrders']] = relationship('PurchaseOrders', back_populates='users')
    refresh_tokens: Mapped[list['RefreshTokens']] = relationship('RefreshTokens', back_populates='user')
    salesman_route_assignments: Mapped[list['SalesmanRouteAssignments']] = relationship('SalesmanRouteAssignments', back_populates='salesman')
    salesman_settlements_reviewed_by: Mapped[list['SalesmanSettlements']] = relationship('SalesmanSettlements', foreign_keys='[SalesmanSettlements.reviewed_by]', back_populates='users')
    salesman_settlements_salesman: Mapped[list['SalesmanSettlements']] = relationship('SalesmanSettlements', foreign_keys='[SalesmanSettlements.salesman_id]', back_populates='salesman')
    vehicle_assignments: Mapped[list['VehicleAssignments']] = relationship('VehicleAssignments', back_populates='salesman')
    vehicle_loads_approved_by: Mapped[list['VehicleLoads']] = relationship('VehicleLoads', foreign_keys='[VehicleLoads.approved_by]', back_populates='users')
    vehicle_loads_created_by: Mapped[list['VehicleLoads']] = relationship('VehicleLoads', foreign_keys='[VehicleLoads.created_by]', back_populates='users_')
    vehicle_loads_salesman: Mapped[list['VehicleLoads']] = relationship('VehicleLoads', foreign_keys='[VehicleLoads.salesman_id]', back_populates='salesman')
    agency_profile: Mapped[list['AgencyProfile']] = relationship('AgencyProfile', back_populates='users')
    complaints: Mapped[list['Complaints']] = relationship('Complaints', back_populates='users')
    orders_created_by: Mapped[list['Orders']] = relationship('Orders', foreign_keys='[Orders.created_by]', back_populates='users')
    orders_salesman: Mapped[list['Orders']] = relationship('Orders', foreign_keys='[Orders.salesman_id]', back_populates='salesman')
    payments: Mapped[list['Payments']] = relationship('Payments', back_populates='users')
    products_approved_by: Mapped[list['Products']] = relationship('Products', foreign_keys='[Products.approved_by]', back_populates='users')
    products_created_by: Mapped[list['Products']] = relationship('Products', foreign_keys='[Products.created_by]', back_populates='users_')
    products_updated_by: Mapped[list['Products']] = relationship('Products', foreign_keys='[Products.updated_by]', back_populates='users1')
    returns: Mapped[list['Returns']] = relationship('Returns', back_populates='users')
    stock_inwards_approved_by: Mapped[list['StockInwards']] = relationship('StockInwards', foreign_keys='[StockInwards.approved_by]', back_populates='users')
    stock_inwards_submitted_by: Mapped[list['StockInwards']] = relationship('StockInwards', foreign_keys='[StockInwards.submitted_by]', back_populates='users_')
    collections: Mapped[list['Collections']] = relationship('Collections', back_populates='salesman')
    complaint_updates: Mapped[list['ComplaintUpdates']] = relationship('ComplaintUpdates', back_populates='users')
    deliveries: Mapped[list['Deliveries']] = relationship('Deliveries', back_populates='assigned_salesman')
    free_supply_entries: Mapped[list['FreeSupplyEntries']] = relationship('FreeSupplyEntries', back_populates='users')
    product_change_requests_requested_by: Mapped[list['ProductChangeRequests']] = relationship('ProductChangeRequests', foreign_keys='[ProductChangeRequests.requested_by]', back_populates='users')
    product_change_requests_reviewed_by: Mapped[list['ProductChangeRequests']] = relationship('ProductChangeRequests', foreign_keys='[ProductChangeRequests.reviewed_by]', back_populates='users_')
    product_prices_approved_by: Mapped[list['ProductPrices']] = relationship('ProductPrices', foreign_keys='[ProductPrices.approved_by]', back_populates='users')
    product_prices_created_by: Mapped[list['ProductPrices']] = relationship('ProductPrices', foreign_keys='[ProductPrices.created_by]', back_populates='users_')
    shop_stock_movements: Mapped[list['ShopStockMovements']] = relationship('ShopStockMovements', back_populates='users')
    stock_approvals: Mapped[list['StockApprovals']] = relationship('StockApprovals', back_populates='users')
    stock_movements: Mapped[list['StockMovements']] = relationship('StockMovements', back_populates='users')
    wallet_payout_requests: Mapped[list['WalletPayoutRequests']] = relationship('WalletPayoutRequests', back_populates='users')
    wallet_transactions: Mapped[list['WalletTransactions']] = relationship('WalletTransactions', back_populates='users')
    delivery_reminders: Mapped[list['DeliveryReminders']] = relationship('DeliveryReminders', back_populates='users')


t_v_reconciliation_discrepancies = Table(
    'v_reconciliation_discrepancies', Base.metadata,
    Column('kind', Text),
    Column('subject', Text),
    Column('detail', Text),
    Column('difference', Numeric)
)


t_v_stock_reconciliation = Table(
    'v_stock_reconciliation', Base.metadata,
    Column('product_id', Uuid),
    Column('stock_location_id', Uuid),
    Column('projected_pieces', BigInteger),
    Column('ledger_pieces', BigInteger),
    Column('difference', BigInteger)
)


t_v_wallet_reconciliation = Table(
    'v_wallet_reconciliation', Base.metadata,
    Column('wallet_account_id', Uuid),
    Column('customer_id', Uuid),
    Column('projected_balance', Numeric(14, 2)),
    Column('ledger_balance', Numeric),
    Column('difference', Numeric)
)


class Vehicles(Base):
    __tablename__ = 'vehicles'
    __table_args__ = (
        PrimaryKeyConstraint('id', name='vehicles_pkey'),
        UniqueConstraint('registration_number', name='vehicles_registration_number_key')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    registration_number: Mapped[str] = mapped_column(String(30), nullable=False)
    vehicle_name: Mapped[str] = mapped_column(String(100), nullable=False)
    active: Mapped[bool] = mapped_column(Boolean, nullable=False, server_default=text('true'))

    stock_locations: Mapped[Optional['StockLocations']] = relationship('StockLocations', uselist=False, back_populates='vehicle')
    vehicle_assignments: Mapped[list['VehicleAssignments']] = relationship('VehicleAssignments', back_populates='vehicle')
    vehicle_loads: Mapped[list['VehicleLoads']] = relationship('VehicleLoads', back_populates='vehicle')


class Announcements(Base):
    __tablename__ = 'announcements'
    __table_args__ = (
        CheckConstraint("status::text = ANY (ARRAY['DRAFT'::character varying, 'PUBLISHED'::character varying, 'EXPIRED'::character varying]::text[])", name='announcements_status_check'),
        ForeignKeyConstraint(['published_by'], ['users.id'], name='announcements_published_by_fkey'),
        PrimaryKeyConstraint('id', name='announcements_pkey')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    title: Mapped[str] = mapped_column(String(200), nullable=False)
    body: Mapped[str] = mapped_column(Text, nullable=False)
    published_by: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    status: Mapped[str] = mapped_column(String(30), nullable=False, server_default=text("'DRAFT'::character varying"))
    published_at: Mapped[Optional[datetime.datetime]] = mapped_column(DateTime(True))
    expires_at: Mapped[Optional[datetime.datetime]] = mapped_column(DateTime(True))

    users: Mapped['Users'] = relationship('Users', back_populates='announcements')


class AppSettings(Base):
    __tablename__ = 'app_settings'
    __table_args__ = (
        ForeignKeyConstraint(['updated_by'], ['users.id'], name='app_settings_updated_by_fkey'),
        PrimaryKeyConstraint('id', name='app_settings_pkey'),
        UniqueConstraint('setting_key', name='app_settings_setting_key_key')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    setting_key: Mapped[str] = mapped_column(String(120), nullable=False)
    setting_value: Mapped[object] = mapped_column(JSONB, nullable=False)
    updated_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    updated_by: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)

    users: Mapped[Optional['Users']] = relationship('Users', back_populates='app_settings')


class AuditLogs(Base):
    __tablename__ = 'audit_logs'
    __table_args__ = (
        ForeignKeyConstraint(['actor_user_id'], ['users.id'], name='audit_logs_actor_user_id_fkey'),
        PrimaryKeyConstraint('id', name='audit_logs_pkey'),
        Index('ix_audit_actor', 'actor_user_id', 'created_at'),
        Index('ix_audit_entity', 'entity_type', 'entity_id', 'created_at')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    action: Mapped[str] = mapped_column(String(100), nullable=False)
    entity_type: Mapped[str] = mapped_column(String(100), nullable=False)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    actor_user_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    entity_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    before_data: Mapped[Optional[object]] = mapped_column(JSONB)
    after_data: Mapped[Optional[object]] = mapped_column(JSONB)
    request_id: Mapped[Optional[str]] = mapped_column(String(100))
    ip_address: Mapped[Optional[object]] = mapped_column(INET)

    actor_user: Mapped[Optional['Users']] = relationship('Users', back_populates='audit_logs')


class Brands(Base):
    __tablename__ = 'brands'
    __table_args__ = (
        ForeignKeyConstraint(['manufacturer_id'], ['manufacturers.id'], name='brands_manufacturer_id_fkey'),
        PrimaryKeyConstraint('id', name='brands_pkey'),
        UniqueConstraint('name', 'manufacturer_id', name='brands_name_manufacturer_id_key')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    name: Mapped[str] = mapped_column(String(120), nullable=False)
    active: Mapped[bool] = mapped_column(Boolean, nullable=False, server_default=text('true'))
    manufacturer_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    category_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)  # 0034: the category every product of this brand takes

    manufacturer: Mapped[Optional['Manufacturers']] = relationship('Manufacturers', back_populates='brands')
    products: Mapped[list['Products']] = relationship('Products', back_populates='brand')


class Customers(Base):
    __tablename__ = 'customers'
    __table_args__ = (
        CheckConstraint('credit_limit >= 0::numeric', name='customers_credit_limit_check'),
        CheckConstraint("gstin IS NULL OR gstin::text ~ '^[0-3][0-9][A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$'::text", name='customers_gstin_check'),
        CheckConstraint("status::text = ANY (ARRAY['ACTIVE'::character varying, 'INACTIVE'::character varying, 'SUSPENDED'::character varying]::text[])", name='customers_status_check'),
        ForeignKeyConstraint(['created_by'], ['users.id'], name='customers_created_by_fkey'),
        ForeignKeyConstraint(['route_id'], ['routes.id'], name='customers_route_id_fkey'),
        ForeignKeyConstraint(['updated_by'], ['users.id'], name='customers_updated_by_fkey'),
        ForeignKeyConstraint(['user_id'], ['users.id'], name='customers_user_id_fkey'),
        PrimaryKeyConstraint('id', name='customers_pkey'),
        UniqueConstraint('user_id', name='customers_user_id_key'),
        Index('ix_customers_route', 'route_id'),
        Index('ix_customers_shop_name')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    user_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    shop_name: Mapped[str] = mapped_column(String(200), nullable=False)
    owner_name: Mapped[str] = mapped_column(String(150), nullable=False)
    address: Mapped[str] = mapped_column(Text, nullable=False)
    city: Mapped[str] = mapped_column(String(100), nullable=False)
    postal_code: Mapped[str] = mapped_column(String(15), nullable=False)
    phone: Mapped[str] = mapped_column(String(20), nullable=False)
    credit_limit: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False, server_default=text('0'))
    status: Mapped[str] = mapped_column(String(20), nullable=False, server_default=text("'ACTIVE'::character varying"))
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    updated_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    gstin: Mapped[Optional[str]] = mapped_column(String(15))
    route_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    created_by: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    updated_by: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    latitude: Mapped[Optional[decimal.Decimal]] = mapped_column(Numeric(9, 6))   # optional shop location (migration 0008); NULL = not set
    longitude: Mapped[Optional[decimal.Decimal]] = mapped_column(Numeric(9, 6))
    location_updated_at: Mapped[Optional[datetime.datetime]] = mapped_column(DateTime(True))

    invoices: Mapped[list['Invoices']] = relationship('Invoices', back_populates='customer')
    users: Mapped[Optional['Users']] = relationship('Users', foreign_keys=[created_by], back_populates='customers_created_by')
    route: Mapped[Optional['Routes']] = relationship('Routes', back_populates='customers')
    users_: Mapped[Optional['Users']] = relationship('Users', foreign_keys=[updated_by], back_populates='customers_updated_by')
    users_user: Mapped['Users'] = relationship('Users', foreign_keys=[user_id], back_populates='customers_user')
    complaints: Mapped[list['Complaints']] = relationship('Complaints', back_populates='customer')
    customer_route_assignments: Mapped[list['CustomerRouteAssignments']] = relationship('CustomerRouteAssignments', back_populates='customer')
    invoice_acknowledgements: Mapped[list['InvoiceAcknowledgements']] = relationship('InvoiceAcknowledgements', back_populates='customer')
    orders: Mapped[list['Orders']] = relationship('Orders', back_populates='customer')
    payments: Mapped[list['Payments']] = relationship('Payments', back_populates='customer')
    returns: Mapped[list['Returns']] = relationship('Returns', back_populates='customer')
    wallet_accounts: Mapped['WalletAccounts'] = relationship('WalletAccounts', uselist=False, back_populates='customer')
    collections: Mapped[list['Collections']] = relationship('Collections', back_populates='customer')
    free_supply_entries: Mapped[list['FreeSupplyEntries']] = relationship('FreeSupplyEntries', back_populates='customer')
    prebookings: Mapped[list['Prebookings']] = relationship('Prebookings', back_populates='customer')
    shop_stock_movements: Mapped[list['ShopStockMovements']] = relationship('ShopStockMovements', back_populates='customer')


class DeviceTokens(Base):
    __tablename__ = 'device_tokens'
    __table_args__ = (
        CheckConstraint("platform::text = ANY (ARRAY['android'::character varying, 'ios'::character varying, 'web'::character varying]::text[])", name='device_tokens_platform_check'),
        ForeignKeyConstraint(['user_id'], ['users.id'], ondelete='CASCADE', name='device_tokens_user_id_fkey'),
        PrimaryKeyConstraint('id', name='device_tokens_pkey'),
        UniqueConstraint('fcm_token', name='device_tokens_fcm_token_key'),
        Index('ix_device_tokens_user', 'user_id')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    user_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    platform: Mapped[str] = mapped_column(String(10), nullable=False)
    fcm_token: Mapped[str] = mapped_column(String(400), nullable=False)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    last_seen_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    family_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)

    user: Mapped['Users'] = relationship('Users', back_populates='device_tokens')
    notification_deliveries: Mapped[list['NotificationDeliveries']] = relationship('NotificationDeliveries', back_populates='device_token')


class FileAssets(Base):
    __tablename__ = 'file_assets'
    __table_args__ = (
        CheckConstraint("bucket_name::text = ANY (ARRAY['agency-assets'::character varying, 'product-images'::character varying, 'invoice-pdfs'::character varying, 'return-evidence'::character varying, 'user-avatars'::character varying, 'announcement-assets'::character varying]::text[])", name='file_assets_bucket_name_check'),
        CheckConstraint('file_size_bytes > 0', name='file_assets_file_size_bytes_check'),
        CheckConstraint("upload_status::text = ANY (ARRAY['PENDING'::character varying, 'UPLOADED'::character varying]::text[])", name='file_assets_upload_status_check'),
        CheckConstraint("visibility::text = 'PRIVATE'::text", name='file_assets_visibility_check'),
        ForeignKeyConstraint(['owner_user_id'], ['users.id'], name='file_assets_owner_user_id_fkey'),
        PrimaryKeyConstraint('id', name='file_assets_pkey'),
        UniqueConstraint('object_path', name='file_assets_object_path_key'),
        Index('ix_file_assets_entity', 'entity_type', 'entity_id'),
        Index('ix_file_assets_owner', 'owner_user_id')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    bucket_name: Mapped[str] = mapped_column(String(100), nullable=False)
    object_path: Mapped[str] = mapped_column(Text, nullable=False)
    original_filename: Mapped[str] = mapped_column(String(255), nullable=False)
    mime_type: Mapped[str] = mapped_column(String(150), nullable=False)
    file_size_bytes: Mapped[int] = mapped_column(BigInteger, nullable=False)
    visibility: Mapped[str] = mapped_column(String(20), nullable=False, server_default=text("'PRIVATE'::character varying"))
    upload_status: Mapped[str] = mapped_column(String(20), nullable=False, server_default=text("'PENDING'::character varying"))
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    owner_user_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    entity_type: Mapped[Optional[str]] = mapped_column(String(100))
    entity_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    uploaded_at: Mapped[Optional[datetime.datetime]] = mapped_column(DateTime(True))

    owner_user: Mapped[Optional['Users']] = relationship('Users', back_populates='file_assets')
    agency_profile: Mapped[list['AgencyProfile']] = relationship('AgencyProfile', back_populates='logo_file')
    products: Mapped[list['Products']] = relationship('Products', back_populates='image_file')


class IdempotencyKeys(Base):
    __tablename__ = 'idempotency_keys'
    __table_args__ = (
        ForeignKeyConstraint(['user_id'], ['users.id'], name='idempotency_keys_user_id_fkey'),
        PrimaryKeyConstraint('id', name='idempotency_keys_pkey'),
        UniqueConstraint('key', name='idempotency_keys_key_key'),
        Index('ix_idem_expiry', 'expires_at')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    key: Mapped[str] = mapped_column(String(150), nullable=False)
    operation: Mapped[str] = mapped_column(String(100), nullable=False)
    request_hash: Mapped[str] = mapped_column(Text, nullable=False)
    expires_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    user_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    response_status: Mapped[Optional[int]] = mapped_column(Integer)
    response_body: Mapped[Optional[object]] = mapped_column(JSONB)

    user: Mapped[Optional['Users']] = relationship('Users', back_populates='idempotency_keys')


class Notifications(Base):
    __tablename__ = 'notifications'
    __table_args__ = (
        ForeignKeyConstraint(['recipient_user_id'], ['users.id'], ondelete='CASCADE', name='notifications_recipient_user_id_fkey'),
        PrimaryKeyConstraint('id', name='notifications_pkey'),
        Index('ix_notifications_user', 'recipient_user_id', 'read_at', 'created_at'),
        Index('uq_notifications_dedupe', 'recipient_user_id', 'dedupe_key', postgresql_where='(dedupe_key IS NOT NULL)', unique=True)
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    recipient_user_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    title: Mapped[str] = mapped_column(String(200), nullable=False)
    body: Mapped[str] = mapped_column(Text, nullable=False)
    notification_type: Mapped[str] = mapped_column(String(50), nullable=False)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    reference_type: Mapped[Optional[str]] = mapped_column(String(50))
    reference_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    dedupe_key: Mapped[Optional[str]] = mapped_column(String(150))
    read_at: Mapped[Optional[datetime.datetime]] = mapped_column(DateTime(True))

    recipient_user: Mapped['Users'] = relationship('Users', back_populates='notifications')
    notification_deliveries: Mapped[list['NotificationDeliveries']] = relationship('NotificationDeliveries', back_populates='notification')


class PurchaseOrders(Base):
    __tablename__ = 'purchase_orders'
    __table_args__ = (
        CheckConstraint('grand_total = (subtotal + tax_total)', name='purchase_orders_check'),
        CheckConstraint("status::text = ANY (ARRAY['DRAFT'::character varying, 'ORDERED'::character varying, 'RECEIVED'::character varying, 'CANCELLED'::character varying]::text[])", name='purchase_orders_status_check'),
        CheckConstraint('subtotal >= 0::numeric', name='purchase_orders_subtotal_check'),
        CheckConstraint('tax_total >= 0::numeric', name='purchase_orders_tax_total_check'),
        ForeignKeyConstraint(['created_by'], ['users.id'], name='purchase_orders_created_by_fkey'),
        ForeignKeyConstraint(['supplier_id'], ['suppliers.id'], name='purchase_orders_supplier_id_fkey'),
        PrimaryKeyConstraint('id', name='purchase_orders_pkey'),
        UniqueConstraint('purchase_number', name='purchase_orders_purchase_number_key'),
        Index('ix_po_supplier', 'supplier_id', 'order_date')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    purchase_number: Mapped[str] = mapped_column(String(50), nullable=False)
    supplier_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    order_date: Mapped[datetime.date] = mapped_column(Date, nullable=False)
    status: Mapped[str] = mapped_column(String(30), nullable=False, server_default=text("'DRAFT'::character varying"))
    subtotal: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False, server_default=text('0'))
    tax_total: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False, server_default=text('0'))
    grand_total: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False, server_default=text('0'))
    created_by: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    expected_date: Mapped[Optional[datetime.date]] = mapped_column(Date)

    users: Mapped['Users'] = relationship('Users', back_populates='purchase_orders')
    supplier: Mapped['Suppliers'] = relationship('Suppliers', back_populates='purchase_orders')
    stock_inwards: Mapped[list['StockInwards']] = relationship('StockInwards', back_populates='purchase_order')
    purchase_order_items: Mapped[list['PurchaseOrderItems']] = relationship('PurchaseOrderItems', back_populates='purchase_order')


class RefreshTokens(Base):
    __tablename__ = 'refresh_tokens'
    __table_args__ = (
        ForeignKeyConstraint(['replaced_by'], ['refresh_tokens.id'], name='refresh_tokens_replaced_by_fkey'),
        ForeignKeyConstraint(['user_id'], ['users.id'], ondelete='CASCADE', name='refresh_tokens_user_id_fkey'),
        PrimaryKeyConstraint('id', name='refresh_tokens_pkey'),
        UniqueConstraint('token_hash', name='refresh_tokens_token_hash_key'),
        Index('ix_refresh_tokens_family', 'family_id'),
        Index('ix_refresh_tokens_user', 'user_id')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    user_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    token_hash: Mapped[str] = mapped_column(Text, nullable=False)
    family_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    expires_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    revoked_at: Mapped[Optional[datetime.datetime]] = mapped_column(DateTime(True))
    replaced_by: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    device_info: Mapped[Optional[object]] = mapped_column(JSONB)

    refresh_tokens: Mapped[Optional['RefreshTokens']] = relationship('RefreshTokens', remote_side=[id], back_populates='refresh_tokens_reverse')
    refresh_tokens_reverse: Mapped[list['RefreshTokens']] = relationship('RefreshTokens', remote_side=[replaced_by], back_populates='refresh_tokens')
    user: Mapped['Users'] = relationship('Users', back_populates='refresh_tokens')


class SalesmanRouteAssignments(Base):
    __tablename__ = 'salesman_route_assignments'
    __table_args__ = (
        CheckConstraint('effective_to IS NULL OR effective_to >= effective_from', name='salesman_route_assignments_check'),
        ForeignKeyConstraint(['route_id'], ['routes.id'], name='salesman_route_assignments_route_id_fkey'),
        ForeignKeyConstraint(['salesman_id'], ['users.id'], name='salesman_route_assignments_salesman_id_fkey'),
        PrimaryKeyConstraint('id', name='salesman_route_assignments_pkey'),
        Index('ix_sra_salesman', 'salesman_id', 'effective_from')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    salesman_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    effective_from: Mapped[datetime.date] = mapped_column(Date, nullable=False)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    assignment_mode: Mapped[str] = mapped_column(String, nullable=False, server_default=text("'SPECIFIC'"))   # 'ALL' (route_id NULL) or 'SPECIFIC' (migration 0008)
    route_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    effective_to: Mapped[Optional[datetime.date]] = mapped_column(Date)

    route: Mapped[Optional['Routes']] = relationship('Routes', back_populates='salesman_route_assignments')
    salesman: Mapped['Users'] = relationship('Users', back_populates='salesman_route_assignments')


class SalesmanSettlements(Base):
    __tablename__ = 'salesman_settlements'
    __table_args__ = (
        CheckConstraint('actual_cash >= 0::numeric', name='salesman_settlements_actual_cash_check'),
        CheckConstraint('actual_upi >= 0::numeric', name='salesman_settlements_actual_upi_check'),
        CheckConstraint('excess_amount >= 0::numeric', name='salesman_settlements_excess_amount_check'),
        CheckConstraint('expected_cash >= 0::numeric', name='salesman_settlements_expected_cash_check'),
        CheckConstraint('expected_upi >= 0::numeric', name='salesman_settlements_expected_upi_check'),
        CheckConstraint('shortage_amount >= 0::numeric', name='salesman_settlements_shortage_amount_check'),
        CheckConstraint("status::text = ANY (ARRAY['SUBMITTED'::character varying, 'REVIEWED'::character varying, 'CLOSED'::character varying]::text[])", name='salesman_settlements_status_check'),
        ForeignKeyConstraint(['reviewed_by'], ['users.id'], name='salesman_settlements_reviewed_by_fkey'),
        ForeignKeyConstraint(['salesman_id'], ['users.id'], name='salesman_settlements_salesman_id_fkey'),
        PrimaryKeyConstraint('id', name='salesman_settlements_pkey'),
        UniqueConstraint('salesman_id', 'settlement_date', name='salesman_settlements_salesman_id_settlement_date_key')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    salesman_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    settlement_date: Mapped[datetime.date] = mapped_column(Date, nullable=False)
    expected_cash: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False, server_default=text('0'))
    actual_cash: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False, server_default=text('0'))
    expected_upi: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False, server_default=text('0'))
    actual_upi: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False, server_default=text('0'))
    shortage_amount: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False, server_default=text('0'))
    excess_amount: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False, server_default=text('0'))
    status: Mapped[str] = mapped_column(String(30), nullable=False, server_default=text("'SUBMITTED'::character varying"))
    reviewed_by: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    notes: Mapped[Optional[str]] = mapped_column(Text)

    users: Mapped[Optional['Users']] = relationship('Users', foreign_keys=[reviewed_by], back_populates='salesman_settlements_reviewed_by')
    salesman: Mapped['Users'] = relationship('Users', foreign_keys=[salesman_id], back_populates='salesman_settlements_salesman')


class StockLocations(Base):
    __tablename__ = 'stock_locations'
    __table_args__ = (
        CheckConstraint("(location_type = 'VEHICLE'::location_type) = (vehicle_id IS NOT NULL)", name='stock_locations_check'),
        ForeignKeyConstraint(['vehicle_id'], ['vehicles.id'], name='stock_locations_vehicle_id_fkey'),
        PrimaryKeyConstraint('id', name='stock_locations_pkey'),
        UniqueConstraint('name', name='stock_locations_name_key'),
        UniqueConstraint('vehicle_id', name='stock_locations_vehicle_id_key')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    name: Mapped[str] = mapped_column(String(150), nullable=False)
    location_type: Mapped[LocationType] = mapped_column(Enum(LocationType, values_callable=lambda cls: [member.value for member in cls], name='location_type'), nullable=False)
    active: Mapped[bool] = mapped_column(Boolean, nullable=False, server_default=text('true'))
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    vehicle_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)

    vehicle: Mapped[Optional['Vehicles']] = relationship('Vehicles', back_populates='stock_locations')
    stock_inwards: Mapped[list['StockInwards']] = relationship('StockInwards', back_populates='destination_location')
    stock_balances: Mapped[list['StockBalances']] = relationship('StockBalances', back_populates='stock_location')
    stock_movements: Mapped[list['StockMovements']] = relationship('StockMovements', back_populates='stock_location')


class VehicleAssignments(Base):
    __tablename__ = 'vehicle_assignments'
    __table_args__ = (
        CheckConstraint('assigned_to IS NULL OR assigned_to > assigned_from', name='vehicle_assignments_check'),
        ForeignKeyConstraint(['salesman_id'], ['users.id'], name='vehicle_assignments_salesman_id_fkey'),
        ForeignKeyConstraint(['vehicle_id'], ['vehicles.id'], name='vehicle_assignments_vehicle_id_fkey'),
        PrimaryKeyConstraint('id', name='vehicle_assignments_pkey'),
        Index('ix_va_salesman', 'salesman_id', 'assigned_from')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    vehicle_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    salesman_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    assigned_from: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False)
    assigned_to: Mapped[Optional[datetime.datetime]] = mapped_column(DateTime(True))

    salesman: Mapped['Users'] = relationship('Users', back_populates='vehicle_assignments')
    vehicle: Mapped['Vehicles'] = relationship('Vehicles', back_populates='vehicle_assignments')


class VehicleLoads(Base):
    __tablename__ = 'vehicle_loads'
    __table_args__ = (
        CheckConstraint("direction::text = ANY (ARRAY['LOAD'::character varying, 'UNLOAD'::character varying]::text[])", name='vehicle_loads_direction_check'),
        CheckConstraint("status::text = ANY (ARRAY['PENDING'::character varying, 'APPROVED'::character varying, 'REJECTED'::character varying]::text[])", name='vehicle_loads_status_check'),
        ForeignKeyConstraint(['approved_by'], ['users.id'], name='vehicle_loads_approved_by_fkey'),
        ForeignKeyConstraint(['created_by'], ['users.id'], name='vehicle_loads_created_by_fkey'),
        ForeignKeyConstraint(['salesman_id'], ['users.id'], name='vehicle_loads_salesman_id_fkey'),
        ForeignKeyConstraint(['vehicle_id'], ['vehicles.id'], name='vehicle_loads_vehicle_id_fkey'),
        PrimaryKeyConstraint('id', name='vehicle_loads_pkey'),
        Index('ix_vl_vehicle', 'vehicle_id', 'load_date')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    vehicle_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    salesman_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    direction: Mapped[str] = mapped_column(String(10), nullable=False, server_default=text("'LOAD'::character varying"))
    load_date: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    status: Mapped[str] = mapped_column(String(30), nullable=False, server_default=text("'PENDING'::character varying"))
    created_by: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    approved_by: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)

    users: Mapped[Optional['Users']] = relationship('Users', foreign_keys=[approved_by], back_populates='vehicle_loads_approved_by')
    users_: Mapped['Users'] = relationship('Users', foreign_keys=[created_by], back_populates='vehicle_loads_created_by')
    salesman: Mapped['Users'] = relationship('Users', foreign_keys=[salesman_id], back_populates='vehicle_loads_salesman')
    vehicle: Mapped['Vehicles'] = relationship('Vehicles', back_populates='vehicle_loads')
    vehicle_load_items: Mapped[list['VehicleLoadItems']] = relationship('VehicleLoadItems', back_populates='vehicle_load')


class AgencyProfile(Base):
    __tablename__ = 'agency_profile'
    __table_args__ = (
        CheckConstraint("gstin IS NULL OR gstin::text ~ '^[0-3][0-9][A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$'::text", name='agency_profile_gstin_check'),
        CheckConstraint('id = 1', name='agency_profile_id_check'),
        ForeignKeyConstraint(['logo_file_id'], ['file_assets.id'], name='fk_agency_profile_logo'),
        ForeignKeyConstraint(['updated_by'], ['users.id'], name='fk_agency_profile_updated_by'),
        PrimaryKeyConstraint('id', name='agency_profile_pkey')
    )

    id: Mapped[int] = mapped_column(SmallInteger, primary_key=True, server_default=text('1'))
    owner_name: Mapped[Optional[str]] = mapped_column(String(150))
    legal_name: Mapped[str] = mapped_column(String(200), nullable=False)
    display_name: Mapped[str] = mapped_column(String(200), nullable=False)
    address_line1: Mapped[str] = mapped_column(Text, nullable=False)
    city: Mapped[str] = mapped_column(String(100), nullable=False)
    state: Mapped[str] = mapped_column(String(100), nullable=False)
    postal_code: Mapped[str] = mapped_column(String(15), nullable=False)
    country_code: Mapped[str] = mapped_column(CHAR(2), nullable=False, server_default=text("'IN'::bpchar"))
    phone: Mapped[str] = mapped_column(String(20), nullable=False)
    email: Mapped[str] = mapped_column(String(255), nullable=False)
    invoice_prefix: Mapped[str] = mapped_column(String(20), nullable=False, server_default=text("'INV'::character varying"))
    timezone: Mapped[str] = mapped_column(String(64), nullable=False, server_default=text("'Asia/Kolkata'::character varying"))
    currency_code: Mapped[str] = mapped_column(CHAR(3), nullable=False, server_default=text("'INR'::bpchar"))
    tax_enabled: Mapped[bool] = mapped_column(Boolean, nullable=False, server_default=text('true'))
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    updated_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    gstin: Mapped[Optional[str]] = mapped_column(String(15))
    address_line2: Mapped[Optional[str]] = mapped_column(Text)
    logo_file_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    invoice_footer: Mapped[Optional[str]] = mapped_column(Text)
    updated_by: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)

    logo_file: Mapped[Optional['FileAssets']] = relationship('FileAssets', back_populates='agency_profile')
    users: Mapped[Optional['Users']] = relationship('Users', back_populates='agency_profile')


class Complaints(Base):
    __tablename__ = 'complaints'
    __table_args__ = (
        CheckConstraint("status::text = ANY (ARRAY['OPEN'::character varying, 'IN_PROGRESS'::character varying, 'RESOLVED'::character varying, 'CLOSED'::character varying]::text[])", name='complaints_status_check'),
        ForeignKeyConstraint(['assigned_to'], ['users.id'], name='complaints_assigned_to_fkey'),
        ForeignKeyConstraint(['customer_id'], ['customers.id'], name='complaints_customer_id_fkey'),
        PrimaryKeyConstraint('id', name='complaints_pkey'),
        UniqueConstraint('complaint_number', name='complaints_complaint_number_key'),
        Index('ix_complaints_customer', 'customer_id', 'created_at'),
        Index('ix_complaints_status', 'status', 'assigned_to')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    complaint_number: Mapped[str] = mapped_column(String(50), nullable=False)
    customer_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    category: Mapped[str] = mapped_column(String(100), nullable=False)
    subject: Mapped[str] = mapped_column(String(200), nullable=False)
    description: Mapped[str] = mapped_column(Text, nullable=False)
    status: Mapped[str] = mapped_column(String(30), nullable=False, server_default=text("'OPEN'::character varying"))
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    assigned_to: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    resolved_at: Mapped[Optional[datetime.datetime]] = mapped_column(DateTime(True))

    users: Mapped[Optional['Users']] = relationship('Users', back_populates='complaints')
    customer: Mapped['Customers'] = relationship('Customers', back_populates='complaints')
    complaint_updates: Mapped[list['ComplaintUpdates']] = relationship('ComplaintUpdates', back_populates='complaint')


class CustomerRouteAssignments(Base):
    __tablename__ = 'customer_route_assignments'
    __table_args__ = (
        CheckConstraint('effective_to IS NULL OR effective_to >= effective_from', name='customer_route_assignments_check'),
        ForeignKeyConstraint(['customer_id'], ['customers.id'], name='customer_route_assignments_customer_id_fkey'),
        ForeignKeyConstraint(['route_id'], ['routes.id'], name='customer_route_assignments_route_id_fkey'),
        PrimaryKeyConstraint('id', name='customer_route_assignments_pkey'),
        Index('ix_cra_route', 'route_id', 'effective_from')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    customer_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    route_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    effective_from: Mapped[datetime.date] = mapped_column(Date, nullable=False)
    effective_to: Mapped[Optional[datetime.date]] = mapped_column(Date)

    customer: Mapped['Customers'] = relationship('Customers', back_populates='customer_route_assignments')
    route: Mapped['Routes'] = relationship('Routes', back_populates='customer_route_assignments')


class InvoiceAcknowledgements(Base):
    __tablename__ = 'invoice_acknowledgements'
    __table_args__ = (
        ForeignKeyConstraint(['customer_id'], ['customers.id'], name='invoice_acknowledgements_customer_id_fkey'),
        ForeignKeyConstraint(['invoice_version_id'], ['invoice_versions.id'], name='invoice_acknowledgements_invoice_version_id_fkey'),
        PrimaryKeyConstraint('id', name='invoice_acknowledgements_pkey'),
        Index('ix_ack_customer', 'customer_id', 'acknowledged_at'),
        Index('uq_ack_accepted_once', 'invoice_version_id', postgresql_where="(action = 'ACCEPTED'::ack_action)", unique=True)
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    invoice_version_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    customer_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    action: Mapped[AckAction] = mapped_column(Enum(AckAction, values_callable=lambda cls: [member.value for member in cls], name='ack_action'), nullable=False)
    acknowledged_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    note: Mapped[Optional[str]] = mapped_column(Text)

    customer: Mapped['Customers'] = relationship('Customers', back_populates='invoice_acknowledgements')
    invoice_version: Mapped['InvoiceVersions'] = relationship('InvoiceVersions', back_populates='invoice_acknowledgements')


class NotificationDeliveries(Base):
    __tablename__ = 'notification_deliveries'
    __table_args__ = (
        CheckConstraint("status::text = ANY (ARRAY['SENT'::character varying, 'FAILED'::character varying, 'NO_DEVICE'::character varying]::text[])", name='notification_deliveries_status_check'),
        ForeignKeyConstraint(['device_token_id'], ['device_tokens.id'], ondelete='SET NULL', name='notification_deliveries_device_token_id_fkey'),
        ForeignKeyConstraint(['notification_id'], ['notifications.id'], ondelete='CASCADE', name='notification_deliveries_notification_id_fkey'),
        PrimaryKeyConstraint('id', name='notification_deliveries_pkey'),
        Index('ix_nd_notification', 'notification_id')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    notification_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    channel: Mapped[str] = mapped_column(String(10), nullable=False, server_default=text("'push'::character varying"))
    status: Mapped[str] = mapped_column(String(12), nullable=False)
    attempted_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    device_token_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    error: Mapped[Optional[str]] = mapped_column(Text)

    device_token: Mapped[Optional['DeviceTokens']] = relationship('DeviceTokens', back_populates='notification_deliveries')
    notification: Mapped['Notifications'] = relationship('Notifications', back_populates='notification_deliveries')


class Orders(Base):
    __tablename__ = 'orders'
    __table_args__ = (
        CheckConstraint('discount_total >= 0::numeric', name='orders_discount_total_check'),
        CheckConstraint('grand_total = (subtotal - discount_total + tax_total)', name='orders_check'),
        CheckConstraint("status::text = ANY (ARRAY['SUBMITTED'::character varying, 'CONFIRMED'::character varying, 'INVOICED'::character varying, 'PARTIALLY_DELIVERED'::character varying, 'DELIVERED'::character varying, 'CANCELLED'::character varying]::text[])", name='orders_status_check'),
        CheckConstraint('subtotal >= 0::numeric', name='orders_subtotal_check'),
        CheckConstraint('tax_total >= 0::numeric', name='orders_tax_total_check'),
        ForeignKeyConstraint(['created_by'], ['users.id'], name='orders_created_by_fkey'),
        ForeignKeyConstraint(['customer_id'], ['customers.id'], name='orders_customer_id_fkey'),
        ForeignKeyConstraint(['salesman_id'], ['users.id'], name='orders_salesman_id_fkey'),
        PrimaryKeyConstraint('id', name='orders_pkey'),
        UniqueConstraint('order_number', name='orders_order_number_key'),
        Index('ix_orders_customer', 'customer_id', 'order_date'),
        Index('ix_orders_salesman', 'salesman_id', 'order_date'),
        Index('ix_orders_status', 'status', 'order_date')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    order_number: Mapped[str] = mapped_column(String(50), nullable=False)
    customer_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    order_date: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    status: Mapped[str] = mapped_column(String(30), nullable=False, server_default=text("'SUBMITTED'::character varying"))
    subtotal: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False, server_default=text('0'))
    discount_total: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False, server_default=text('0'))
    tax_total: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False, server_default=text('0'))
    grand_total: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False, server_default=text('0'))
    created_by: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    salesman_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    notes: Mapped[Optional[str]] = mapped_column(Text)

    invoices: Mapped[list['Invoices']] = relationship('Invoices', back_populates='order')
    users: Mapped['Users'] = relationship('Users', foreign_keys=[created_by], back_populates='orders_created_by')
    customer: Mapped['Customers'] = relationship('Customers', back_populates='orders')
    salesman: Mapped[Optional['Users']] = relationship('Users', foreign_keys=[salesman_id], back_populates='orders_salesman')
    deliveries: Mapped[list['Deliveries']] = relationship('Deliveries', back_populates='order')
    free_supply_entries: Mapped[list['FreeSupplyEntries']] = relationship('FreeSupplyEntries', back_populates='order')
    order_items: Mapped[list['OrderItems']] = relationship('OrderItems', back_populates='order')


class Payments(Base):
    __tablename__ = 'payments'
    __table_args__ = (
        CheckConstraint('amount > 0::numeric', name='payments_amount_check'),
        CheckConstraint("status::text = ANY (ARRAY['PENDING'::character varying, 'CONFIRMED'::character varying, 'FAILED'::character varying, 'REVERSED'::character varying]::text[])", name='payments_status_check'),
        ForeignKeyConstraint(['customer_id'], ['customers.id'], name='payments_customer_id_fkey'),
        ForeignKeyConstraint(['received_by'], ['users.id'], name='payments_received_by_fkey'),
        PrimaryKeyConstraint('id', name='payments_pkey'),
        UniqueConstraint('payment_reference', name='payments_payment_reference_key'),
        Index('ix_payments_customer', 'customer_id', 'received_at')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    customer_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    payment_reference: Mapped[str] = mapped_column(String(60), nullable=False)
    payment_method: Mapped[PaymentMethod] = mapped_column(Enum(PaymentMethod, values_callable=lambda cls: [member.value for member in cls], name='payment_method'), nullable=False)
    amount: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False)
    status: Mapped[str] = mapped_column(String(30), nullable=False, server_default=text("'CONFIRMED'::character varying"))
    received_by: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    received_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    transaction_reference: Mapped[Optional[str]] = mapped_column(String(150))

    customer: Mapped['Customers'] = relationship('Customers', back_populates='payments')
    users: Mapped['Users'] = relationship('Users', back_populates='payments')
    collections: Mapped['Collections'] = relationship('Collections', uselist=False, back_populates='payment')
    payment_allocations: Mapped[list['PaymentAllocations']] = relationship('PaymentAllocations', back_populates='payment')


class Products(Base):
    __tablename__ = 'products'
    __table_args__ = (
        CheckConstraint("(status = 'APPROVED'::product_status) = (approved_at IS NOT NULL AND approved_by IS NOT NULL) OR (status = ANY (ARRAY['INACTIVE'::product_status, 'REJECTED'::product_status])) OR status = 'PENDING'::product_status", name='products_check'),
        CheckConstraint('tax_rate >= 0::numeric AND tax_rate <= 100::numeric', name='products_tax_rate_check'),
        ForeignKeyConstraint(['approved_by'], ['users.id'], name='products_approved_by_fkey'),
        ForeignKeyConstraint(['brand_id'], ['brands.id'], name='products_brand_id_fkey'),
        ForeignKeyConstraint(['category_id'], ['categories.id'], name='products_category_id_fkey'),
        ForeignKeyConstraint(['created_by'], ['users.id'], name='products_created_by_fkey'),
        ForeignKeyConstraint(['hsn_code'], ['hsn_tax_codes.hsn_code'], name='products_hsn_code_fkey'),
        ForeignKeyConstraint(['image_file_id'], ['file_assets.id'], name='products_image_file_id_fkey'),
        ForeignKeyConstraint(['manufacturer_id'], ['manufacturers.id'], name='products_manufacturer_id_fkey'),
        ForeignKeyConstraint(['updated_by'], ['users.id'], name='products_updated_by_fkey'),
        PrimaryKeyConstraint('id', name='products_pkey'),
        UniqueConstraint('product_code', name='products_product_code_key'),
        Index('ix_products_brand', 'brand_id'),
        Index('ix_products_category', 'category_id'),
        Index('ix_products_name'),
        Index('ix_products_status', 'status'),
        Index('uq_products_barcode', 'barcode', postgresql_where='(barcode IS NOT NULL)', unique=True)
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    product_code: Mapped[str] = mapped_column(String(60), nullable=False)
    name: Mapped[str] = mapped_column(String(200), nullable=False)
    category_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    tax_rate: Mapped[decimal.Decimal] = mapped_column(Numeric(5, 2), nullable=False, server_default=text('0'))
    status: Mapped[ProductStatus] = mapped_column(Enum(ProductStatus, values_callable=lambda cls: [member.value for member in cls], name='product_status'), nullable=False, server_default=text("'PENDING'::product_status"))
    created_by: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    updated_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    description: Mapped[Optional[str]] = mapped_column(Text)
    brand_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    manufacturer_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    hsn_code: Mapped[Optional[str]] = mapped_column(String(20))
    barcode: Mapped[Optional[str]] = mapped_column(String(100))
    image_file_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    updated_by: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    approved_by: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    approved_at: Mapped[Optional[datetime.datetime]] = mapped_column(DateTime(True))
    rejection_reason: Mapped[Optional[str]] = mapped_column(Text)

    users: Mapped[Optional['Users']] = relationship('Users', foreign_keys=[approved_by], back_populates='products_approved_by')
    brand: Mapped[Optional['Brands']] = relationship('Brands', back_populates='products')
    category: Mapped['Categories'] = relationship('Categories', back_populates='products')
    users_: Mapped['Users'] = relationship('Users', foreign_keys=[created_by], back_populates='products_created_by')
    hsn_tax_codes: Mapped[Optional['HsnTaxCodes']] = relationship('HsnTaxCodes', back_populates='products')
    image_file: Mapped[Optional['FileAssets']] = relationship('FileAssets', back_populates='products')
    manufacturer: Mapped[Optional['Manufacturers']] = relationship('Manufacturers', back_populates='products')
    users1: Mapped[Optional['Users']] = relationship('Users', foreign_keys=[updated_by], back_populates='products_updated_by')
    free_supply_entries: Mapped[list['FreeSupplyEntries']] = relationship('FreeSupplyEntries', back_populates='product')
    invoice_items: Mapped[list['InvoiceItems']] = relationship('InvoiceItems', back_populates='product')
    prebookings: Mapped[list['Prebookings']] = relationship('Prebookings', back_populates='product')
    price_category_products: Mapped[list['PriceCategoryProducts']] = relationship('PriceCategoryProducts', back_populates='product')
    product_change_requests: Mapped[list['ProductChangeRequests']] = relationship('ProductChangeRequests', back_populates='product')
    product_packaging_options: Mapped[list['ProductPackagingOptions']] = relationship('ProductPackagingOptions', back_populates='product')
    product_prices: Mapped[list['ProductPrices']] = relationship('ProductPrices', back_populates='product')
    purchase_order_items: Mapped[list['PurchaseOrderItems']] = relationship('PurchaseOrderItems', back_populates='product')
    return_items: Mapped[list['ReturnItems']] = relationship('ReturnItems', back_populates='product')
    shop_stock_movements: Mapped[list['ShopStockMovements']] = relationship('ShopStockMovements', back_populates='product')
    stock_balances: Mapped[list['StockBalances']] = relationship('StockBalances', back_populates='product')
    stock_inward_items: Mapped[list['StockInwardItems']] = relationship('StockInwardItems', back_populates='product')
    stock_movements: Mapped[list['StockMovements']] = relationship('StockMovements', back_populates='product')
    vehicle_load_items: Mapped[list['VehicleLoadItems']] = relationship('VehicleLoadItems', back_populates='product')
    delivery_items: Mapped[list['DeliveryItems']] = relationship('DeliveryItems', back_populates='product')
    order_items: Mapped[list['OrderItems']] = relationship('OrderItems', back_populates='product')


class Returns(Base):
    __tablename__ = 'returns'
    __table_args__ = (
        CheckConstraint("status::text = ANY (ARRAY['REQUESTED'::character varying, 'APPROVED'::character varying, 'REJECTED'::character varying, 'COMPLETED'::character varying]::text[])", name='returns_status_check'),
        ForeignKeyConstraint(['customer_id'], ['customers.id'], name='returns_customer_id_fkey'),
        ForeignKeyConstraint(['invoice_id'], ['invoices.id'], name='returns_invoice_id_fkey'),
        ForeignKeyConstraint(['reviewed_by'], ['users.id'], name='returns_reviewed_by_fkey'),
        PrimaryKeyConstraint('id', name='returns_pkey'),
        UniqueConstraint('return_number', name='returns_return_number_key'),
        Index('ix_returns_customer', 'customer_id', 'requested_at')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    return_number: Mapped[str] = mapped_column(String(50), nullable=False)
    customer_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    status: Mapped[str] = mapped_column(String(30), nullable=False, server_default=text("'REQUESTED'::character varying"))
    requested_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    invoice_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    reviewed_by: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    reviewed_at: Mapped[Optional[datetime.datetime]] = mapped_column(DateTime(True))
    reason: Mapped[Optional[str]] = mapped_column(Text)

    customer: Mapped['Customers'] = relationship('Customers', back_populates='returns')
    invoice: Mapped[Optional['Invoices']] = relationship('Invoices', back_populates='returns')
    users: Mapped[Optional['Users']] = relationship('Users', back_populates='returns')
    return_items: Mapped[list['ReturnItems']] = relationship('ReturnItems', back_populates='return_')


class StockInwards(Base):
    __tablename__ = 'stock_inwards'
    __table_args__ = (
        CheckConstraint("status = 'PENDING'::inward_status OR approved_by IS NOT NULL AND approved_at IS NOT NULL", name='stock_inwards_check'),
        ForeignKeyConstraint(['approved_by'], ['users.id'], name='stock_inwards_approved_by_fkey'),
        ForeignKeyConstraint(['destination_location_id'], ['stock_locations.id'], name='stock_inwards_destination_location_id_fkey'),
        ForeignKeyConstraint(['purchase_order_id'], ['purchase_orders.id'], name='stock_inwards_purchase_order_id_fkey'),
        ForeignKeyConstraint(['submitted_by'], ['users.id'], name='stock_inwards_submitted_by_fkey'),
        ForeignKeyConstraint(['supplier_id'], ['suppliers.id'], name='stock_inwards_supplier_id_fkey'),
        PrimaryKeyConstraint('id', name='stock_inwards_pkey'),
        UniqueConstraint('inward_number', name='stock_inwards_inward_number_key'),
        Index('ix_inward_status', 'status', 'inward_date')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    inward_number: Mapped[str] = mapped_column(String(50), nullable=False)
    inward_date: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    destination_location_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    status: Mapped[InwardStatus] = mapped_column(Enum(InwardStatus, values_callable=lambda cls: [member.value for member in cls], name='inward_status'), nullable=False, server_default=text("'PENDING'::inward_status"))
    submitted_by: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    purchase_order_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    supplier_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    approved_by: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    approved_at: Mapped[Optional[datetime.datetime]] = mapped_column(DateTime(True))
    notes: Mapped[Optional[str]] = mapped_column(Text)

    users: Mapped[Optional['Users']] = relationship('Users', foreign_keys=[approved_by], back_populates='stock_inwards_approved_by')
    destination_location: Mapped['StockLocations'] = relationship('StockLocations', back_populates='stock_inwards')
    purchase_order: Mapped[Optional['PurchaseOrders']] = relationship('PurchaseOrders', back_populates='stock_inwards')
    users_: Mapped['Users'] = relationship('Users', foreign_keys=[submitted_by], back_populates='stock_inwards_submitted_by')
    supplier: Mapped[Optional['Suppliers']] = relationship('Suppliers', back_populates='stock_inwards')
    stock_approvals: Mapped['StockApprovals'] = relationship('StockApprovals', uselist=False, back_populates='stock_inward')
    stock_inward_items: Mapped[list['StockInwardItems']] = relationship('StockInwardItems', back_populates='stock_inward')


class WalletAccounts(Base):
    __tablename__ = 'wallet_accounts'
    __table_args__ = (
        CheckConstraint('balance >= 0::numeric', name='wallet_accounts_balance_check'),
        ForeignKeyConstraint(['customer_id'], ['customers.id'], name='wallet_accounts_customer_id_fkey'),
        PrimaryKeyConstraint('id', name='wallet_accounts_pkey'),
        UniqueConstraint('customer_id', name='wallet_accounts_customer_id_key')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    customer_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    currency_code: Mapped[str] = mapped_column(CHAR(3), nullable=False, server_default=text("'INR'::bpchar"))
    balance: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False, server_default=text('0'))
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))

    customer: Mapped['Customers'] = relationship('Customers', back_populates='wallet_accounts')
    wallet_payout_requests: Mapped[list['WalletPayoutRequests']] = relationship('WalletPayoutRequests', back_populates='wallet_account')
    wallet_transactions: Mapped[list['WalletTransactions']] = relationship('WalletTransactions', back_populates='wallet_account')


class Collections(Base):
    __tablename__ = 'collections'
    __table_args__ = (
        CheckConstraint('amount > 0::numeric', name='collections_amount_check'),
        CheckConstraint("settlement_status::text = ANY (ARRAY['UNSETTLED'::character varying, 'SETTLED'::character varying]::text[])", name='collections_settlement_status_check'),
        ForeignKeyConstraint(['customer_id'], ['customers.id'], name='collections_customer_id_fkey'),
        ForeignKeyConstraint(['payment_id'], ['payments.id'], name='collections_payment_id_fkey'),
        ForeignKeyConstraint(['salesman_id'], ['users.id'], name='collections_salesman_id_fkey'),
        PrimaryKeyConstraint('id', name='collections_pkey'),
        UniqueConstraint('payment_id', name='collections_payment_id_key'),
        Index('ix_collections_salesman', 'salesman_id', 'settlement_status')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    salesman_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    customer_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    payment_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    collection_date: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    amount: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False)
    settlement_status: Mapped[str] = mapped_column(String(30), nullable=False, server_default=text("'UNSETTLED'::character varying"))

    customer: Mapped['Customers'] = relationship('Customers', back_populates='collections')
    payment: Mapped['Payments'] = relationship('Payments', back_populates='collections')
    salesman: Mapped['Users'] = relationship('Users', back_populates='collections')


class ComplaintUpdates(Base):
    __tablename__ = 'complaint_updates'
    __table_args__ = (
        CheckConstraint("status::text = ANY (ARRAY['OPEN'::character varying, 'IN_PROGRESS'::character varying, 'RESOLVED'::character varying, 'CLOSED'::character varying]::text[])", name='complaint_updates_status_check'),
        ForeignKeyConstraint(['complaint_id'], ['complaints.id'], name='complaint_updates_complaint_id_fkey'),
        ForeignKeyConstraint(['updated_by'], ['users.id'], name='complaint_updates_updated_by_fkey'),
        PrimaryKeyConstraint('id', name='complaint_updates_pkey'),
        Index('ix_cu_complaint', 'complaint_id', 'created_at')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    complaint_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    updated_by: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    status: Mapped[str] = mapped_column(String(30), nullable=False)
    comment: Mapped[str] = mapped_column(Text, nullable=False)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))

    complaint: Mapped['Complaints'] = relationship('Complaints', back_populates='complaint_updates')
    users: Mapped['Users'] = relationship('Users', back_populates='complaint_updates')


class Deliveries(Base):
    __tablename__ = 'deliveries'
    __table_args__ = (
        CheckConstraint("status::text = ANY (ARRAY['PENDING'::character varying, 'SCHEDULED'::character varying, 'OUT_FOR_DELIVERY'::character varying, 'DELIVERED'::character varying, 'PARTIALLY_DELIVERED'::character varying, 'FAILED'::character varying, 'CANCELLED'::character varying]::text[])", name='deliveries_status_check'),
        ForeignKeyConstraint(['assigned_salesman_id'], ['users.id'], name='deliveries_assigned_salesman_id_fkey'),
        ForeignKeyConstraint(['order_id'], ['orders.id'], name='deliveries_order_id_fkey'),
        PrimaryKeyConstraint('id', name='deliveries_pkey'),
        UniqueConstraint('delivery_number', name='deliveries_delivery_number_key'),
        Index('ix_deliveries_order', 'order_id'),
        Index('ix_deliveries_salesman', 'assigned_salesman_id', 'status')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    order_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    delivery_number: Mapped[str] = mapped_column(String(50), nullable=False)
    status: Mapped[str] = mapped_column(String(30), nullable=False, server_default=text("'PENDING'::character varying"))
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    assigned_salesman_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    scheduled_at: Mapped[Optional[datetime.datetime]] = mapped_column(DateTime(True))
    delivered_at: Mapped[Optional[datetime.datetime]] = mapped_column(DateTime(True))

    assigned_salesman: Mapped[Optional['Users']] = relationship('Users', back_populates='deliveries')
    order: Mapped['Orders'] = relationship('Orders', back_populates='deliveries')
    delivery_items: Mapped[list['DeliveryItems']] = relationship('DeliveryItems', back_populates='delivery')
    delivery_reminders: Mapped[list['DeliveryReminders']] = relationship('DeliveryReminders', back_populates='delivery')


class FreeSupplyEntries(Base):
    __tablename__ = 'free_supply_entries'
    __table_args__ = (
        CheckConstraint('quantity_pieces > 0', name='free_supply_entries_quantity_pieces_check'),
        ForeignKeyConstraint(['customer_id'], ['customers.id'], name='free_supply_entries_customer_id_fkey'),
        ForeignKeyConstraint(['issued_by'], ['users.id'], name='free_supply_entries_issued_by_fkey'),
        ForeignKeyConstraint(['order_id'], ['orders.id'], name='free_supply_entries_order_id_fkey'),
        ForeignKeyConstraint(['product_id'], ['products.id'], name='free_supply_entries_product_id_fkey'),
        PrimaryKeyConstraint('id', name='free_supply_entries_pkey'),
        Index('ix_fse_customer', 'customer_id', 'created_at')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    customer_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    product_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    quantity_pieces: Mapped[int] = mapped_column(BigInteger, nullable=False)
    issued_by: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    order_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    reason: Mapped[Optional[str]] = mapped_column(Text)

    customer: Mapped['Customers'] = relationship('Customers', back_populates='free_supply_entries')
    users: Mapped['Users'] = relationship('Users', back_populates='free_supply_entries')
    order: Mapped[Optional['Orders']] = relationship('Orders', back_populates='free_supply_entries')
    product: Mapped['Products'] = relationship('Products', back_populates='free_supply_entries')


class InvoiceItems(Base):
    __tablename__ = 'invoice_items'
    __table_args__ = (
        CheckConstraint('cgst_amount >= 0::numeric', name='invoice_items_cgst_amount_check'),
        CheckConstraint('discount >= 0::numeric', name='invoice_items_discount_check'),
        CheckConstraint('igst_amount = 0::numeric OR cgst_amount = 0::numeric AND sgst_amount = 0::numeric', name='invoice_items_check'),
        CheckConstraint('igst_amount >= 0::numeric', name='invoice_items_igst_amount_check'),
        CheckConstraint('line_total >= 0::numeric', name='invoice_items_line_total_check'),
        CheckConstraint('quantity_pieces > 0', name='invoice_items_quantity_pieces_check'),
        CheckConstraint('sgst_amount >= 0::numeric', name='invoice_items_sgst_amount_check'),
        CheckConstraint('tax_rate >= 0::numeric AND tax_rate <= 100::numeric', name='invoice_items_tax_rate_check'),
        CheckConstraint('unit_price >= 0::numeric', name='invoice_items_unit_price_check'),
        ForeignKeyConstraint(['invoice_version_id'], ['invoice_versions.id'], name='invoice_items_invoice_version_id_fkey'),
        ForeignKeyConstraint(['product_id'], ['products.id'], name='invoice_items_product_id_fkey'),
        PrimaryKeyConstraint('id', name='invoice_items_pkey'),
        Index('ix_ii_version', 'invoice_version_id')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    invoice_version_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    product_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    product_name_snapshot: Mapped[str] = mapped_column(String(200), nullable=False)
    quantity_pieces: Mapped[int] = mapped_column(BigInteger, nullable=False)
    unit_price: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 4), nullable=False)
    discount: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False, server_default=text('0'))
    tax_rate: Mapped[decimal.Decimal] = mapped_column(Numeric(5, 2), nullable=False, server_default=text('0'))
    cgst_amount: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False, server_default=text('0'))
    sgst_amount: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False, server_default=text('0'))
    igst_amount: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False, server_default=text('0'))
    line_total: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False)
    hsn_code_snapshot: Mapped[Optional[str]] = mapped_column(String(20))

    invoice_version: Mapped['InvoiceVersions'] = relationship('InvoiceVersions', back_populates='invoice_items')
    product: Mapped['Products'] = relationship('Products', back_populates='invoice_items')


class PaymentAllocations(Base):
    __tablename__ = 'payment_allocations'
    __table_args__ = (
        CheckConstraint('allocated_amount > 0::numeric', name='payment_allocations_allocated_amount_check'),
        ForeignKeyConstraint(['invoice_id'], ['invoices.id'], name='payment_allocations_invoice_id_fkey'),
        ForeignKeyConstraint(['payment_id'], ['payments.id'], name='payment_allocations_payment_id_fkey'),
        PrimaryKeyConstraint('id', name='payment_allocations_pkey'),
        UniqueConstraint('payment_id', 'invoice_id', name='payment_allocations_payment_id_invoice_id_key'),
        Index('ix_pa_invoice', 'invoice_id')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    payment_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    invoice_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    allocated_amount: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))

    invoice: Mapped['Invoices'] = relationship('Invoices', back_populates='payment_allocations')
    payment: Mapped['Payments'] = relationship('Payments', back_populates='payment_allocations')


class Prebookings(Base):
    __tablename__ = 'prebookings'
    __table_args__ = (
        CheckConstraint('requested_quantity_pieces > 0', name='prebookings_requested_quantity_pieces_check'),
        CheckConstraint("status::text = ANY (ARRAY['REQUESTED'::character varying, 'NOTIFIED'::character varying, 'CONFIRMED'::character varying, 'EXPIRED'::character varying, 'CANCELLED'::character varying]::text[])", name='prebookings_status_check'),
        ForeignKeyConstraint(['customer_id'], ['customers.id'], name='prebookings_customer_id_fkey'),
        ForeignKeyConstraint(['product_id'], ['products.id'], name='prebookings_product_id_fkey'),
        PrimaryKeyConstraint('id', name='prebookings_pkey'),
        Index('ix_prebook_customer', 'customer_id', 'created_at'),
        Index('ix_prebook_product', 'product_id', 'status')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    customer_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    product_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    requested_quantity_pieces: Mapped[int] = mapped_column(BigInteger, nullable=False)
    status: Mapped[str] = mapped_column(String(30), nullable=False, server_default=text("'REQUESTED'::character varying"))
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    notified_at: Mapped[Optional[datetime.datetime]] = mapped_column(DateTime(True))
    confirmed_at: Mapped[Optional[datetime.datetime]] = mapped_column(DateTime(True))

    customer: Mapped['Customers'] = relationship('Customers', back_populates='prebookings')
    product: Mapped['Products'] = relationship('Products', back_populates='prebookings')


class PriceCategoryProducts(Base):
    __tablename__ = 'price_category_products'
    __table_args__ = (
        CheckConstraint('effective_to IS NULL OR effective_to > effective_from', name='price_category_products_check'),
        ForeignKeyConstraint(['price_category_id'], ['price_categories.id'], name='price_category_products_price_category_id_fkey'),
        ForeignKeyConstraint(['product_id'], ['products.id'], name='price_category_products_product_id_fkey'),
        PrimaryKeyConstraint('id', name='price_category_products_pkey'),
        Index('ix_pcp_category', 'price_category_id')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    price_category_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    product_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    effective_from: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    effective_to: Mapped[Optional[datetime.datetime]] = mapped_column(DateTime(True))

    price_category: Mapped['PriceCategories'] = relationship('PriceCategories', back_populates='price_category_products')
    product: Mapped['Products'] = relationship('Products', back_populates='price_category_products')


class ProductChangeRequests(Base):
    __tablename__ = 'product_change_requests'
    __table_args__ = (
        ForeignKeyConstraint(['product_id'], ['products.id'], name='product_change_requests_product_id_fkey'),
        ForeignKeyConstraint(['requested_by'], ['users.id'], name='product_change_requests_requested_by_fkey'),
        ForeignKeyConstraint(['reviewed_by'], ['users.id'], name='product_change_requests_reviewed_by_fkey'),
        PrimaryKeyConstraint('id', name='product_change_requests_pkey'),
        Index('ix_pcr_status', 'status', 'created_at')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    request_type: Mapped[ChangeRequestType] = mapped_column(Enum(ChangeRequestType, values_callable=lambda cls: [member.value for member in cls], name='change_request_type'), nullable=False)
    proposed_data: Mapped[object] = mapped_column(JSONB, nullable=False)
    status: Mapped[ApprovalStatus] = mapped_column(Enum(ApprovalStatus, values_callable=lambda cls: [member.value for member in cls], name='approval_status'), nullable=False, server_default=text("'PENDING'::approval_status"))
    requested_by: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    product_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    reviewed_by: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    review_note: Mapped[Optional[str]] = mapped_column(Text)
    reviewed_at: Mapped[Optional[datetime.datetime]] = mapped_column(DateTime(True))

    product: Mapped[Optional['Products']] = relationship('Products', back_populates='product_change_requests')
    users: Mapped['Users'] = relationship('Users', foreign_keys=[requested_by], back_populates='product_change_requests_requested_by')
    users_: Mapped[Optional['Users']] = relationship('Users', foreign_keys=[reviewed_by], back_populates='product_change_requests_reviewed_by')


class ProductPackagingOptions(Base):
    __tablename__ = 'product_packaging_options'
    __table_args__ = (
        CheckConstraint('piece_quantity > 0', name='product_packaging_options_piece_quantity_check'),
        CheckConstraint("unit_code::text <> 'PIECE'::text OR piece_quantity = 1", name='product_packaging_options_check'),
        CheckConstraint("unit_code::text = ANY (ARRAY['CASE'::character varying, 'HALF_CASE'::character varying, 'QUARTER_CASE'::character varying, 'PIECE'::character varying]::text[])", name='product_packaging_options_unit_code_check'),
        ForeignKeyConstraint(['product_id'], ['products.id'], name='product_packaging_options_product_id_fkey'),
        PrimaryKeyConstraint('id', name='product_packaging_options_pkey'),
        UniqueConstraint('id', 'product_id', name='product_packaging_options_id_product_id_key'),
        UniqueConstraint('product_id', 'unit_code', name='product_packaging_options_product_id_unit_code_key')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    product_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    unit_code: Mapped[str] = mapped_column(String(30), nullable=False)
    display_name: Mapped[str] = mapped_column(String(60), nullable=False)
    piece_quantity: Mapped[int] = mapped_column(BigInteger, nullable=False)
    customer_order_allowed: Mapped[bool] = mapped_column(Boolean, nullable=False, server_default=text('true'))
    office_order_allowed: Mapped[bool] = mapped_column(Boolean, nullable=False, server_default=text('true'))
    active: Mapped[bool] = mapped_column(Boolean, nullable=False, server_default=text('true'))
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))

    product: Mapped['Products'] = relationship('Products', back_populates='product_packaging_options')
    order_items: Mapped[list['OrderItems']] = relationship('OrderItems', back_populates='product_packaging_options')


class ProductPrices(Base):
    __tablename__ = 'product_prices'
    __table_args__ = (
        CheckConstraint('effective_to IS NULL OR effective_to > effective_from', name='product_prices_check'),
        CheckConstraint('full_case_price >= 0::numeric', name='product_prices_full_case_price_check'),
        CheckConstraint('piece_price >= 0::numeric', name='product_prices_piece_price_check'),
        ForeignKeyConstraint(['approved_by'], ['users.id'], name='product_prices_approved_by_fkey'),
        ForeignKeyConstraint(['created_by'], ['users.id'], name='product_prices_created_by_fkey'),
        ForeignKeyConstraint(['price_category_id'], ['price_categories.id'], name='product_prices_price_category_id_fkey'),
        ForeignKeyConstraint(['product_id'], ['products.id'], name='product_prices_product_id_fkey'),
        PrimaryKeyConstraint('id', name='product_prices_pkey'),
        Index('ix_product_prices_lookup', 'product_id', 'approval_status', 'effective_from')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    product_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    full_case_price: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False)
    piece_price: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 4), nullable=False)
    piece_mrp: Mapped[Optional[decimal.Decimal]] = mapped_column(Numeric(14, 2))
    pieces_per_case: Mapped[Optional[int]] = mapped_column(Integer)
    effective_from: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False)
    approval_status: Mapped[ApprovalStatus] = mapped_column(Enum(ApprovalStatus, values_callable=lambda cls: [member.value for member in cls], name='approval_status'), nullable=False, server_default=text("'PENDING'::approval_status"))
    created_by: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    price_category_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    effective_to: Mapped[Optional[datetime.datetime]] = mapped_column(DateTime(True))
    approved_by: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    approved_at: Mapped[Optional[datetime.datetime]] = mapped_column(DateTime(True))
    rejection_reason: Mapped[Optional[str]] = mapped_column(Text)

    users: Mapped[Optional['Users']] = relationship('Users', foreign_keys=[approved_by], back_populates='product_prices_approved_by')
    users_: Mapped['Users'] = relationship('Users', foreign_keys=[created_by], back_populates='product_prices_created_by')
    price_category: Mapped[Optional['PriceCategories']] = relationship('PriceCategories', back_populates='product_prices')
    product: Mapped['Products'] = relationship('Products', back_populates='product_prices')


class PurchaseOrderItems(Base):
    __tablename__ = 'purchase_order_items'
    __table_args__ = (
        CheckConstraint('line_total >= 0::numeric', name='purchase_order_items_line_total_check'),
        CheckConstraint('quantity_pieces > 0', name='purchase_order_items_quantity_pieces_check'),
        CheckConstraint('tax_rate >= 0::numeric AND tax_rate <= 100::numeric', name='purchase_order_items_tax_rate_check'),
        CheckConstraint('unit_cost >= 0::numeric', name='purchase_order_items_unit_cost_check'),
        ForeignKeyConstraint(['product_id'], ['products.id'], name='purchase_order_items_product_id_fkey'),
        ForeignKeyConstraint(['purchase_order_id'], ['purchase_orders.id'], name='purchase_order_items_purchase_order_id_fkey'),
        PrimaryKeyConstraint('id', name='purchase_order_items_pkey'),
        Index('ix_poi_po', 'purchase_order_id')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    purchase_order_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    product_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    quantity_pieces: Mapped[int] = mapped_column(BigInteger, nullable=False)
    unit_cost: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 4), nullable=False)
    tax_rate: Mapped[decimal.Decimal] = mapped_column(Numeric(5, 2), nullable=False, server_default=text('0'))
    line_total: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False)

    product: Mapped['Products'] = relationship('Products', back_populates='purchase_order_items')
    purchase_order: Mapped['PurchaseOrders'] = relationship('PurchaseOrders', back_populates='purchase_order_items')


class ReturnItems(Base):
    __tablename__ = 'return_items'
    __table_args__ = (
        CheckConstraint('approved_quantity_pieces <= quantity_pieces', name='return_items_check'),
        CheckConstraint('approved_quantity_pieces >= 0', name='return_items_approved_quantity_pieces_check'),
        CheckConstraint('approved_value >= 0::numeric', name='return_items_approved_value_check'),
        CheckConstraint('quantity_pieces > 0', name='return_items_quantity_pieces_check'),
        CheckConstraint('unit_value >= 0::numeric', name='return_items_unit_value_check'),
        ForeignKeyConstraint(['product_id'], ['products.id'], name='return_items_product_id_fkey'),
        ForeignKeyConstraint(['return_id'], ['returns.id'], name='return_items_return_id_fkey'),
        PrimaryKeyConstraint('id', name='return_items_pkey'),
        Index('ix_ri_return', 'return_id')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    return_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    product_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    quantity_pieces: Mapped[int] = mapped_column(BigInteger, nullable=False)
    approved_quantity_pieces: Mapped[int] = mapped_column(BigInteger, nullable=False, server_default=text('0'))
    unit_value: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 4), nullable=False)
    approved_value: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False, server_default=text('0'))

    product: Mapped['Products'] = relationship('Products', back_populates='return_items')
    return_: Mapped['Returns'] = relationship('Returns', back_populates='return_items')


class ShopStockMovements(Base):
    __tablename__ = 'shop_stock_movements'
    __table_args__ = (
        CheckConstraint("movement_type::text ~ '^[A-Z_]+$'::text", name='shop_stock_movements_movement_type_check'),
        CheckConstraint('quantity_delta_pieces <> 0', name='shop_stock_movements_quantity_delta_pieces_check'),
        ForeignKeyConstraint(['customer_id'], ['customers.id'], name='shop_stock_movements_customer_id_fkey'),
        ForeignKeyConstraint(['product_id'], ['products.id'], name='shop_stock_movements_product_id_fkey'),
        ForeignKeyConstraint(['recorded_by'], ['users.id'], name='shop_stock_movements_recorded_by_fkey'),
        PrimaryKeyConstraint('id', name='shop_stock_movements_pkey'),
        Index('ix_ssm_customer_product', 'customer_id', 'product_id', 'recorded_at')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    customer_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    product_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    quantity_delta_pieces: Mapped[int] = mapped_column(BigInteger, nullable=False)
    movement_type: Mapped[str] = mapped_column(String(30), nullable=False)
    source: Mapped[ShopStockSource] = mapped_column(Enum(ShopStockSource, values_callable=lambda cls: [member.value for member in cls], name='shop_stock_source'), nullable=False)
    recorded_by: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    recorded_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    reference_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    notes: Mapped[Optional[str]] = mapped_column(Text)

    customer: Mapped['Customers'] = relationship('Customers', back_populates='shop_stock_movements')
    product: Mapped['Products'] = relationship('Products', back_populates='shop_stock_movements')
    users: Mapped['Users'] = relationship('Users', back_populates='shop_stock_movements')


class StockApprovals(Base):
    __tablename__ = 'stock_approvals'
    __table_args__ = (
        ForeignKeyConstraint(['action_by'], ['users.id'], name='stock_approvals_action_by_fkey'),
        ForeignKeyConstraint(['stock_inward_id'], ['stock_inwards.id'], name='stock_approvals_stock_inward_id_fkey'),
        PrimaryKeyConstraint('id', name='stock_approvals_pkey'),
        UniqueConstraint('stock_inward_id', name='stock_approvals_stock_inward_id_key')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    stock_inward_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    action: Mapped[DecisionAction] = mapped_column(Enum(DecisionAction, values_callable=lambda cls: [member.value for member in cls], name='decision_action'), nullable=False)
    action_by: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    reason: Mapped[Optional[str]] = mapped_column(Text)

    users: Mapped['Users'] = relationship('Users', back_populates='stock_approvals')
    stock_inward: Mapped['StockInwards'] = relationship('StockInwards', back_populates='stock_approvals')


class StockBalances(Base):
    __tablename__ = 'stock_balances'
    __table_args__ = (
        CheckConstraint('quantity_pieces >= 0', name='stock_balances_quantity_pieces_check'),
        ForeignKeyConstraint(['product_id'], ['products.id'], name='stock_balances_product_id_fkey'),
        ForeignKeyConstraint(['stock_location_id'], ['stock_locations.id'], name='stock_balances_stock_location_id_fkey'),
        PrimaryKeyConstraint('id', name='stock_balances_pkey'),
        UniqueConstraint('product_id', 'stock_location_id', name='stock_balances_product_id_stock_location_id_key'),
        Index('ix_sb_location', 'stock_location_id')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    product_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    stock_location_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    quantity_pieces: Mapped[int] = mapped_column(BigInteger, nullable=False, server_default=text('0'))
    updated_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))

    product: Mapped['Products'] = relationship('Products', back_populates='stock_balances')
    stock_location: Mapped['StockLocations'] = relationship('StockLocations', back_populates='stock_balances')


class StockInwardItems(Base):
    __tablename__ = 'stock_inward_items'
    __table_args__ = (
        CheckConstraint('quantity_pieces > 0', name='stock_inward_items_quantity_pieces_check'),
        CheckConstraint('unit_cost >= 0::numeric', name='stock_inward_items_unit_cost_check'),
        ForeignKeyConstraint(['product_id'], ['products.id'], name='stock_inward_items_product_id_fkey'),
        ForeignKeyConstraint(['stock_inward_id'], ['stock_inwards.id'], name='stock_inward_items_stock_inward_id_fkey'),
        PrimaryKeyConstraint('id', name='stock_inward_items_pkey'),
        UniqueConstraint('stock_inward_id', 'product_id', name='stock_inward_items_stock_inward_id_product_id_key')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    stock_inward_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    product_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    quantity_pieces: Mapped[int] = mapped_column(BigInteger, nullable=False)
    unit_cost: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 4), nullable=False, server_default=text('0'))

    product: Mapped['Products'] = relationship('Products', back_populates='stock_inward_items')
    stock_inward: Mapped['StockInwards'] = relationship('StockInwards', back_populates='stock_inward_items')


class StockMovements(Base):
    __tablename__ = 'stock_movements'
    __table_args__ = (
        CheckConstraint("movement_type::text ~ '^[A-Z_]+$'::text", name='stock_movements_movement_type_check'),
        CheckConstraint('quantity_delta_pieces <> 0', name='stock_movements_quantity_delta_pieces_check'),
        ForeignKeyConstraint(['created_by'], ['users.id'], name='stock_movements_created_by_fkey'),
        ForeignKeyConstraint(['product_id'], ['products.id'], name='stock_movements_product_id_fkey'),
        ForeignKeyConstraint(['stock_location_id'], ['stock_locations.id'], name='stock_movements_stock_location_id_fkey'),
        PrimaryKeyConstraint('id', name='stock_movements_pkey'),
        Index('ix_sm_product_location', 'product_id', 'stock_location_id', 'created_at'),
        Index('ix_sm_reference', 'reference_type', 'reference_id'),
        Index('uq_sm_inward_once', 'reference_type', 'reference_id', 'product_id', 'stock_location_id', postgresql_where="((movement_type)::text = 'INWARD_APPROVED'::text)", unique=True)
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    product_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    stock_location_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    movement_type: Mapped[str] = mapped_column(String(40), nullable=False)
    quantity_delta_pieces: Mapped[int] = mapped_column(BigInteger, nullable=False)
    reference_type: Mapped[str] = mapped_column(String(40), nullable=False)
    created_by: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    reference_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    unit_cost: Mapped[Optional[decimal.Decimal]] = mapped_column(Numeric(14, 4))
    notes: Mapped[Optional[str]] = mapped_column(Text)

    users: Mapped['Users'] = relationship('Users', back_populates='stock_movements')
    product: Mapped['Products'] = relationship('Products', back_populates='stock_movements')
    stock_location: Mapped['StockLocations'] = relationship('StockLocations', back_populates='stock_movements')


class VehicleLoadItems(Base):
    __tablename__ = 'vehicle_load_items'
    __table_args__ = (
        CheckConstraint('quantity_pieces > 0', name='vehicle_load_items_quantity_pieces_check'),
        ForeignKeyConstraint(['product_id'], ['products.id'], name='vehicle_load_items_product_id_fkey'),
        ForeignKeyConstraint(['vehicle_load_id'], ['vehicle_loads.id'], name='vehicle_load_items_vehicle_load_id_fkey'),
        PrimaryKeyConstraint('id', name='vehicle_load_items_pkey'),
        UniqueConstraint('vehicle_load_id', 'product_id', name='vehicle_load_items_vehicle_load_id_product_id_key')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    vehicle_load_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    product_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    quantity_pieces: Mapped[int] = mapped_column(BigInteger, nullable=False)

    product: Mapped['Products'] = relationship('Products', back_populates='vehicle_load_items')
    vehicle_load: Mapped['VehicleLoads'] = relationship('VehicleLoads', back_populates='vehicle_load_items')


class WalletPayoutRequests(Base):
    __tablename__ = 'wallet_payout_requests'
    __table_args__ = (
        CheckConstraint('amount > 0::numeric', name='wallet_payout_requests_amount_check'),
        CheckConstraint("status::text = ANY (ARRAY['REQUESTED'::character varying, 'APPROVED'::character varying, 'PAID'::character varying, 'REJECTED'::character varying]::text[])", name='wallet_payout_requests_status_check'),
        ForeignKeyConstraint(['processed_by'], ['users.id'], name='wallet_payout_requests_processed_by_fkey'),
        ForeignKeyConstraint(['wallet_account_id'], ['wallet_accounts.id'], name='wallet_payout_requests_wallet_account_id_fkey'),
        PrimaryKeyConstraint('id', name='wallet_payout_requests_pkey'),
        Index('ix_wpr_account', 'wallet_account_id', 'status')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    wallet_account_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    amount: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False)
    payout_method: Mapped[PayoutMethod] = mapped_column(Enum(PayoutMethod, values_callable=lambda cls: [member.value for member in cls], name='payout_method'), nullable=False)
    status: Mapped[str] = mapped_column(String(30), nullable=False, server_default=text("'REQUESTED'::character varying"))
    requested_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    payout_reference: Mapped[Optional[str]] = mapped_column(String(150))
    processed_by: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    processed_at: Mapped[Optional[datetime.datetime]] = mapped_column(DateTime(True))

    users: Mapped[Optional['Users']] = relationship('Users', back_populates='wallet_payout_requests')
    wallet_account: Mapped['WalletAccounts'] = relationship('WalletAccounts', back_populates='wallet_payout_requests')


class WalletTransactions(Base):
    __tablename__ = 'wallet_transactions'
    __table_args__ = (
        CheckConstraint('amount <> 0::numeric', name='wallet_transactions_amount_check'),
        CheckConstraint("transaction_type::text = ANY (ARRAY['RETURN_CREDIT'::character varying, 'INVOICE_ADJUSTMENT'::character varying, 'PAYOUT'::character varying, 'PAYOUT_REVERSAL'::character varying, 'MANUAL_CREDIT'::character varying, 'MANUAL_DEBIT'::character varying]::text[])", name='wallet_transactions_transaction_type_check'),
        ForeignKeyConstraint(['created_by'], ['users.id'], name='wallet_transactions_created_by_fkey'),
        ForeignKeyConstraint(['wallet_account_id'], ['wallet_accounts.id'], name='wallet_transactions_wallet_account_id_fkey'),
        PrimaryKeyConstraint('id', name='wallet_transactions_pkey'),
        UniqueConstraint('idempotency_key', name='wallet_transactions_idempotency_key_key'),
        Index('ix_wt_account', 'wallet_account_id', 'created_at')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    wallet_account_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    transaction_type: Mapped[str] = mapped_column(String(30), nullable=False)
    amount: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False)
    reference_type: Mapped[str] = mapped_column(String(40), nullable=False)
    idempotency_key: Mapped[str] = mapped_column(String(100), nullable=False)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False, server_default=text('now()'))
    reference_id: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    created_by: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    notes: Mapped[Optional[str]] = mapped_column(Text)

    users: Mapped[Optional['Users']] = relationship('Users', back_populates='wallet_transactions')
    wallet_account: Mapped['WalletAccounts'] = relationship('WalletAccounts', back_populates='wallet_transactions')


class DeliveryItems(Base):
    __tablename__ = 'delivery_items'
    __table_args__ = (
        CheckConstraint('(delivered_quantity_pieces + returned_quantity_pieces) <= quantity_pieces', name='delivery_items_check'),
        CheckConstraint('delivered_quantity_pieces >= 0', name='delivery_items_delivered_quantity_pieces_check'),
        CheckConstraint('quantity_pieces > 0', name='delivery_items_quantity_pieces_check'),
        CheckConstraint('returned_quantity_pieces >= 0', name='delivery_items_returned_quantity_pieces_check'),
        ForeignKeyConstraint(['delivery_id'], ['deliveries.id'], name='delivery_items_delivery_id_fkey'),
        ForeignKeyConstraint(['product_id'], ['products.id'], name='delivery_items_product_id_fkey'),
        PrimaryKeyConstraint('id', name='delivery_items_pkey'),
        Index('ix_di_delivery', 'delivery_id')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    delivery_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    product_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    quantity_pieces: Mapped[int] = mapped_column(BigInteger, nullable=False)
    delivered_quantity_pieces: Mapped[int] = mapped_column(BigInteger, nullable=False, server_default=text('0'))
    returned_quantity_pieces: Mapped[int] = mapped_column(BigInteger, nullable=False, server_default=text('0'))

    delivery: Mapped['Deliveries'] = relationship('Deliveries', back_populates='delivery_items')
    product: Mapped['Products'] = relationship('Products', back_populates='delivery_items')


class DeliveryReminders(Base):
    __tablename__ = 'delivery_reminders'
    __table_args__ = (
        CheckConstraint("reminder_type::text = ANY (ARRAY['FIRST_DAY'::character varying, 'REPEAT_3H'::character varying]::text[])", name='delivery_reminders_reminder_type_check'),
        CheckConstraint("status::text = ANY (ARRAY['SCHEDULED'::character varying, 'SENT'::character varying, 'ACKNOWLEDGED'::character varying, 'STOPPED'::character varying]::text[])", name='delivery_reminders_status_check'),
        ForeignKeyConstraint(['acknowledged_by'], ['users.id'], name='delivery_reminders_acknowledged_by_fkey'),
        ForeignKeyConstraint(['delivery_id'], ['deliveries.id'], name='delivery_reminders_delivery_id_fkey'),
        PrimaryKeyConstraint('id', name='delivery_reminders_pkey'),
        Index('ix_dr_due', 'status', 'scheduled_at')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    delivery_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    reminder_type: Mapped[str] = mapped_column(String(30), nullable=False)
    scheduled_at: Mapped[datetime.datetime] = mapped_column(DateTime(True), nullable=False)
    status: Mapped[str] = mapped_column(String(30), nullable=False, server_default=text("'SCHEDULED'::character varying"))
    sent_at: Mapped[Optional[datetime.datetime]] = mapped_column(DateTime(True))
    acknowledged_by: Mapped[Optional[uuid.UUID]] = mapped_column(Uuid)
    acknowledged_at: Mapped[Optional[datetime.datetime]] = mapped_column(DateTime(True))

    users: Mapped[Optional['Users']] = relationship('Users', back_populates='delivery_reminders')
    delivery: Mapped['Deliveries'] = relationship('Deliveries', back_populates='delivery_reminders')


class OrderItems(Base):
    __tablename__ = 'order_items'
    __table_args__ = (
        CheckConstraint('line_total >= 0::numeric', name='order_items_line_total_check'),
        CheckConstraint('ordered_quantity > 0', name='order_items_ordered_quantity_check'),
        CheckConstraint('quantity_pieces > 0', name='order_items_quantity_pieces_check'),
        CheckConstraint('unit_price >= 0::numeric', name='order_items_unit_price_check'),
        ForeignKeyConstraint(['order_id'], ['orders.id'], name='order_items_order_id_fkey'),
        ForeignKeyConstraint(['packaging_option_id', 'product_id'], ['product_packaging_options.id', 'product_packaging_options.product_id'], name='order_items_packaging_option_id_product_id_fkey'),
        ForeignKeyConstraint(['product_id'], ['products.id'], name='order_items_product_id_fkey'),
        PrimaryKeyConstraint('id', name='order_items_pkey'),
        Index('ix_oi_order', 'order_id'),
        Index('ix_oi_product', 'product_id')
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, server_default=text('gen_random_uuid()'))
    order_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    product_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    packaging_option_id: Mapped[uuid.UUID] = mapped_column(Uuid, nullable=False)
    ordered_quantity: Mapped[int] = mapped_column(BigInteger, nullable=False)
    quantity_pieces: Mapped[int] = mapped_column(BigInteger, nullable=False)
    unit_price: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 4), nullable=False)
    line_total: Mapped[decimal.Decimal] = mapped_column(Numeric(14, 2), nullable=False)
    product_name_snapshot: Mapped[str] = mapped_column(String(200), nullable=False)
    product_code_snapshot: Mapped[str] = mapped_column(String(60), nullable=False)

    order: Mapped['Orders'] = relationship('Orders', back_populates='order_items')
    product_packaging_options: Mapped['ProductPackagingOptions'] = relationship('ProductPackagingOptions', back_populates='order_items')
    product: Mapped['Products'] = relationship('Products', back_populates='order_items')
