> **Superseded in part (v1.6):** the application is single-agency with four roles (ADMIN, OFFICE_STAFF, SALESMAN, CUSTOMER). Sections on Platform Admin, agency registration and multi-agency onboarding no longer apply; the screen inventory for the other roles remains the build plan.

# INAIVO information architecture

Phase 1 deliverable, 12 November 2026. Source: memory capsule v1.3. Pilot agency: SRS Agency (Sri Amma Agency).

Every screen below reads its data through a repository interface. Nothing agency-specific is written into a screen: agency name, logo, GSTIN, address, products, prices and customers all come from the agency profile, configuration and catalogue APIs. In this phase those interfaces are served by labelled mock repositories.

## 1. Surfaces

| Surface | Roles | Form |
|---|---|---|
| Web console | Platform Admin, Agency Admin, Office Staff | Desktop-first, dense tables; usable on a tablet and, for approvals and reminders, on a phone |
| Mobile app | Salesman, Customer | Phone-first, one-handed, large touch targets |

One sign-in screen routes each user to the workspace for their role. A user sees only the navigation entries their permissions allow; the same rule is enforced by the API.

## 2. Navigation

**Platform Admin (web, sidebar):** Overview, Agencies, Platform users, Brand, Audit.

**Agency Admin (web, sidebar, grouped):**
- Today: Dashboard, Notifications
- Sales: Orders, Pre-bookings, Bills, Deliveries
- Stock: Purchases, Stock inward, Godown, Vehicles, Transfers, Shop stock
- Money: Collections, Returns, Wallets, Payouts, Day-end
- Catalogue: Products, Categories and brands, Manufacturers, Prices
- People: Customers, Routes, Staff, Roles
- Agency: Announcements, Complaints, Reports, Audit, Settings

**Office Staff (web):** the same sidebar, reduced to permitted entries. By default: Dashboard, Notifications, Orders, Pre-bookings, Bills, Deliveries, Stock inward, Godown, Collections, Returns, Wallets, Payouts, Customers, Complaints, Reports.

**Salesman (mobile, bottom bar):** Route, Orders, Vehicle, Collect, More (Returns, Free supply, Day-end, Notifications, Profile).

**Customer (mobile, bottom bar):** Home, Catalogue, Orders, Wallet, Account (Bills, Payments, Returns, Shop stock, Complaints, Notifications, Profile).

## 3. Screen inventory

Route prefixes: `/platform`, `/agency`, `/sales` (salesman), `/shop` (customer). Office Staff use `/agency` routes under their permissions; the Office column in section 3.3 marks which.

### 3.1 Shared (all roles)

| ID | Screen | Route | Purpose |
|---|---|---|---|
| SH-01 | Sign in | `/sign-in` | Identify the user and route by role |
| SH-02 | Request password reset / set a new password with an Admin's code | `/request-password-reset`, `/reset-password` | Recover access through an administrator |
| SH-03 | Notification centre | `…/notifications` | History, unread state and count, link to the related record |
| SH-04 | My profile and sessions | `…/me` | Own details, password, signed-in devices, sign out |
| SH-05 | Permission denied, not found, offline, session expired | — | Standard states |

### 3.2 Platform Admin

| ID | Screen | Route | Purpose |
|---|---|---|---|
| PA-01 | Platform overview | `/platform` | Agencies and their status |
| PA-02 | Agency directory | `/platform/agencies` | Search, filter, open an agency |
| PA-03 | Register agency | `/platform/agencies/new` | Create the agency and its first Admin; starts onboarding |
| PA-04 | Agency detail | `/platform/agencies/:id` | Status, onboarding progress, suspend or reactivate |
| PA-05 | Platform users | `/platform/users` | Platform-level users and permissions |
| PA-06 | Global brand | `/platform/brand` | INAIVO name, tagline and logo, managed in one place |
| PA-07 | Platform audit | `/platform/audit` | Platform actions, including any cross-agency access |

### 3.3 Agency Admin and Office Staff (web)

"Office" shows the default Office access: ✓ full, V view only, P only if permission granted, — none.

| ID | Screen | Route | Office | Purpose |
|---|---|---|---|---|
| AG-01 | Agency onboarding | `/agency/onboarding` | — | First-run steps: business names, GSTIN and tax details, address, contacts, invoice settings, logo upload, review |
| AG-02 | Dashboard | `/agency` | ✓ | Today's orders, billed sales, stock alerts, pending approvals, overdue deliveries, collections, returns, payouts; comparison views |
| AG-03 | Orders list | `/agency/orders` | ✓ | Queue with status, search, filters |
| AG-04 | Order detail | `/agency/orders/:id` | ✓ | Lines, stock check, status history, assign delivery |
| AG-05 | Edit order (new version) | `/agency/orders/:id/edit` | ✓ | Change lines with a reason; creates a version and notifies the customer |
| AG-06 | Version comparison and history | `/agency/orders/:id/versions` | ✓ | Original against each revision, who and when |
| AG-07 | Acknowledgement tracking | `/agency/acknowledgements` | ✓ | Revised bills awaiting the customer |
| AG-08 | Pre-bookings | `/agency/prebookings` | ✓ | Requests by product; notify when stock arrives |
| AG-09 | Bills list | `/agency/bills` | ✓ | Issued invoices, payment state |
| AG-10 | Bill detail and print | `/agency/bills/:id` | ✓ | A4 e-bill view, PDF, versions, acknowledgement |
| AG-11 | Delivery board | `/agency/deliveries` | ✓ | By route and salesman; promised and actual dates |
| AG-12 | Overdue and reminders | `/agency/deliveries/overdue` | ✓ | Pending-delivery reminders, acknowledge responsibility |
| AG-13 | Purchases list | `/agency/purchases` | V | Purchase bills and history |
| AG-14 | Purchase entry | `/agency/purchases/new` | P | Record a purchase from a manufacturer |
| AG-15 | Stock inward entry | `/agency/inward/new` | ✓ | Cases and pieces received, reference, date; saved as pending |
| AG-16 | Stock inward approval queue | `/agency/inward` | P | Verify counts, approve or reject with reason |
| AG-17 | Godown stock | `/agency/godown` | ✓ | Available stock per product, low and out of stock |
| AG-18 | Stock ledger | `/agency/godown/ledger` | V | Every movement per product and location |
| AG-19 | Stock adjustment | `/agency/godown/adjust` | P | Correction with reason; audited |
| AG-20 | Vehicles and loads | `/agency/vehicles` | ✓ | Vehicle stock, load sheets |
| AG-21 | Transfer | `/agency/transfers/new` | ✓ | Godown to vehicle and back, as one movement |
| AG-22 | Shop stock | `/agency/shop-stock` | V | Stock recorded at customers' shops |
| AG-23 | Collections | `/agency/collections` | ✓ | Receipts, by mode and staff |
| AG-24 | Record payment | `/agency/collections/new` | ✓ | Full or part payment against bills |
| AG-25 | Outstanding | `/agency/outstanding` | ✓ | By customer and by bill |
| AG-26 | Returns queue | `/agency/returns` | ✓ | Claims awaiting review |
| AG-27 | Return detail | `/agency/returns/:id` | ✓ | Evidence, approve or reject, credit to wallet |
| AG-28 | Wallets | `/agency/wallets` | V | Balances and ledger per customer |
| AG-29 | Payout requests | `/agency/payouts` | ✓ | Approve, pay by cash or UPI, record reference |
| AG-30 | Day-end closing | `/agency/day-end` | V | Sales, collections, returns, free supply, salesman settlement, mismatches |
| AG-31 | Products | `/agency/products` | V | Catalogue list |
| AG-32 | Product editor | `/agency/products/:id` | P | Identity, image, **packaging** (pieces per case; half-case and quarter-case pieces), full-case price |
| AG-33 | Categories and brands | `/agency/categories` | V | Grouping |
| AG-34 | Manufacturers | `/agency/manufacturers` | V | Supplier directory |
| AG-35 | Prices and price history | `/agency/prices` | V | Change a case price with effective date; history |
| AG-36 | Free-supply rules | `/agency/free-supply` | V | Promotional rules and their use |
| AG-37 | Customers | `/agency/customers` | ✓ | Directory, search |
| AG-38 | Customer profile | `/agency/customers/:id` | ✓ | Shop details, orders, bills, payments, outstanding, returns, wallet, shop stock |
| AG-39 | Routes and assignments | `/agency/routes` | V | Routes, shops on each, salesman |
| AG-40 | Staff | `/agency/staff` | — | Invite, activate, deactivate |
| AG-41 | Roles and permissions | `/agency/roles` | — | Permission matrix, including bill-edit rights |
| AG-42 | Announcements | `/agency/announcements` | V | Send now or schedule; holidays; own customers only |
| AG-43 | Complaints queue | `/agency/complaints` | ✓ | Category, assignee, status, call-back requests |
| AG-44 | Complaint detail | `/agency/complaints/:id` | ✓ | Updates and resolution |
| AG-45 | Reports | `/agency/reports` | ✓ | Sales, stock, customer, salesman, route, finance; export and print |
| AG-46 | Audit history | `/agency/audit` | — | Sensitive edits, approvals, payouts, permission changes |
| AG-47 | Agency profile | `/agency/settings/profile` | — | Legal and display names, GSTIN, tax details, address, contacts |
| AG-48 | Agency logo | `/agency/settings/logo` | — | Upload, preview, replace, remove |
| AG-49 | Invoice settings and preview | `/agency/settings/invoice` | — | Numbering, terms, what the e-bill shows; live preview from the profile |
| AG-50 | Reminder and wallet policy | `/agency/settings/policies` | — | Delivery-reminder hours, return and payout approval rules |

### 3.4 Salesman (mobile)

| ID | Screen | Route | Purpose |
|---|---|---|---|
| SM-01 | Today's route | `/sales` | Assigned shops in order, visit state |
| SM-02 | Shop profile | `/sales/shops/:id` | Contact, outstanding, recent orders, shop stock |
| SM-03 | Catalogue for a shop | `/sales/shops/:id/catalogue` | Products, vehicle and godown availability |
| SM-04 | Order entry | `/sales/shops/:id/order` | Quantity by case, half case, quarter case or piece; live case and piece breakdown and amount |
| SM-05 | My orders and bills | `/sales/orders` | Own submitted bills with status |
| SM-06 | Edit my bill | `/sales/orders/:id/edit` | Own bills only, until acknowledged |
| SM-07 | Acknowledgement status | `/sales/orders/:id` | What the customer has accepted |
| SM-08 | Vehicle stock | `/sales/vehicle` | Current stock in cases and pieces |
| SM-09 | Load sheet | `/sales/vehicle/load` | Confirm loaded quantities |
| SM-10 | Deliveries | `/sales/deliveries` | Today's drops |
| SM-11 | Confirm delivery | `/sales/deliveries/:id` | Delivered, part delivered, or failed with reason |
| SM-12 | Collect payment | `/sales/collect` | Cash or UPI, receipt reference |
| SM-13 | Return or damaged goods | `/sales/returns/new` | Report against a bill |
| SM-14 | Free supply | `/sales/free-supply` | Promotional quantity given |
| SM-15 | Record shop stock | `/sales/shops/:id/stock` | Count at the shop |
| SM-16 | Day-end settlement | `/sales/day-end` | Stock and cash reconciliation, shortage explanation |

### 3.5 Customer (mobile)

| ID | Screen | Route | Purpose |
|---|---|---|---|
| CU-01 | Register shop | `/shop/register` | Request an account with the agency |
| CU-02 | Home | `/shop` | Announcements, outstanding, orders needing action |
| CU-03 | Catalogue and search | `/shop/catalogue` | Browse and find products |
| CU-04 | Product detail | `/shop/catalogue/:id` | Pack units offered, price per unit, availability |
| CU-05 | Cart | `/shop/cart` | Quantities, case and piece breakdown, total |
| CU-06 | Place order | `/shop/checkout` | Confirm; stock is checked again |
| CU-07 | Pre-book or notify me | `/shop/prebook/:id` | Request an out-of-stock product |
| CU-08 | My pre-bookings | `/shop/prebookings` | Status; confirm when stock arrives |
| CU-09 | Orders | `/shop/orders` | History and status |
| CU-10 | Order tracking | `/shop/orders/:id` | Status steps, promised and actual delivery |
| CU-11 | Review revised bill | `/shop/orders/:id/review` | What you asked against what the agency proposes |
| CU-12 | Accept or raise a query | `/shop/orders/:id/respond` | Acknowledge the version or ask a question |
| CU-13 | Bills | `/shop/bills` | Invoice history |
| CU-14 | Bill view | `/shop/bills/:id` | E-bill and PDF |
| CU-15 | Payments and outstanding | `/shop/payments` | History and balance |
| CU-16 | Return request | `/shop/returns/new` | Product, quantity, reason, photo |
| CU-17 | Return status | `/shop/returns` | Review and credit progress |
| CU-18 | Wallet | `/shop/wallet` | Balance, holds and ledger |
| CU-19 | Use wallet on a bill | `/shop/wallet/apply` | Choose amount and bill |
| CU-20 | Payout request | `/shop/wallet/payout` | Cash or UPI, amount |
| CU-21 | My shop stock | `/shop/stock` | Record what is on the shelf |
| CU-22 | Complaint or call-back | `/shop/help` | Raise and follow up |
| CU-23 | Shop profile | `/shop/profile` | Shop and contact details |

**Totals:** 5 shared, 7 platform, 50 agency, 16 salesman, 23 customer: 101 screens.

## 4. Workflows

Each is a state machine implemented once in the domain layer and used by every surface.

| Workflow | States | Rules |
|---|---|---|
| Stock inward | Draft → Pending approval → Approved or Rejected | Only Approved posts to the stock ledger. Approval triggers pre-booking notices |
| Order | Draft → Submitted → Under review → Awaiting acknowledgement → Confirmed → Allocated → Part delivered → Delivered; or Cancelled, Rejected, On hold | Stock is re-checked at Confirmed. Quantities are whole pieces |
| Order revision | Version n → edited with reason → version n+1 → customer notified → Acknowledged (locked) or Query raised | Never overwrite a version. Salesman edits own bills only |
| Pre-booking | Requested → Stock available (notified) → Confirmed by customer → becomes an Order; or Expired, Cancelled | Not a sale; allocates no stock |
| Delivery reminder | Not due → Due (day after order) → Acknowledged by staff → repeats every 3 hours → Stopped on delivery or cancellation | Acknowledged means seen, not delivered |
| Return to wallet | Requested → Under review → Approved or Rejected → Credited once | One credit per return, guarded by an idempotency key |
| Wallet payout | Requested (amount held) → Approved → Paid (ledger debit) or Rejected (hold released) | Append-only ledger; no debit on request alone |
| Agency onboarding | Registered → Profile in progress → Ready | Logo is optional and can be added later |
| Day-end | Open → Submitted by salesman → Reviewed → Closed | Mismatches need an explanation |

## 5. Quantity and price on every screen

- Entry: steppers for each unit the product offers (case, half case, quarter case, piece). Units the product does not offer are not shown.
- Display: "2 cases 1 piece", with the piece total beneath where space allows.
- Amount: full-case price × pieces ÷ pieces per case, rounded half up to the paisa, computed on the line's total pieces.
- A confirmed order or bill cannot exceed available stock; the field shows what is available.

## 6. Responsive rules

| Width | Web console | Mobile app |
|---|---|---|
| Under 600px | Sidebar becomes a drawer; tables become stacked rows showing the key columns | Single column, bottom bar |
| 600–1023px | Collapsed icon sidebar; tables scroll within their own container | Two-column catalogue |
| 1024px and above | Full sidebar; list and detail side by side where useful | — |

## 7. States every list and form must have

Loading, empty (with the action that fills it), error with retry, permission denied, offline, validation errors beside the field, confirmation before irreversible actions, and a visible "Sample data" marker whenever a mock repository is the source.
