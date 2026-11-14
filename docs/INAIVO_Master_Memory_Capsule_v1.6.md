# Distribution Management SaaS — Master Project Memory Capsule

**Version:** 1.6  
**Prepared:** 12 November 2026  
**Purpose:** Portable project handoff for future ChatGPT / Claude conversations. Treat this file as the authoritative consolidated requirements snapshot unless the project owner supplies a newer approved update. Revision 1.1 added the confirmed INAIVO brand name, tagline, descriptor and logo. Revision 1.2 (12 November 2026) applies the owner's final context correction: SRS Agency is the sole pilot customer, the unit-conversion rule is corrected, and unrelated agency-specific sample context is removed. See Section 0. Revision 1.3 (12 November 2026) records the owner's final requirement update and implementation authorisation: whole-piece packaging with proportional pricing, dynamic agency onboarding, mock-data rules, the status of the legacy eBill software and the four-phase scope. See Section 0.6, which supersedes anything in conflict below it.

---

## 0. Corrections and decisions (v1.2 and v1.3) — read first

### 0.1 Pilot customer (owner-confirmed)
- **SRS Agency (Sri Amma Agency) is the sole and exclusive pilot customer.** It is the reference business for the pilot implementation.
- Build to SRS Agency's real operations: its product catalogue, packaging and pricing structures, office and admin workflows, retail customers and shop-stock management, salesman operations, orders and deliveries, purchasing, inventory, billing, collections, returns, agency branding and invoice requirements.
- Do not treat any other agency as the pilot. Do not reuse another agency's sample data, branding, workflows or assumptions.
- Keep the architecture multi-tenant-ready, but do not let hypothetical future agencies complicate or delay the SRS Agency pilot.

### 0.2 Unit conversion (owner-confirmed, replaces the earlier example)
All quantities are normalised using the product's own case capacity. Worked example for a product with **9 pieces per case**:

| Entered | Displayed / meaning |
|---|---|
| 18 pieces | 2 cases 0 pieces |
| 19 pieces | 2 cases 1 piece |
| 18 cases | 162 pieces |

Implementation rule (proposed, follows directly from the above):
- Store every quantity as a whole number of **pieces**; this is the single canonical unit in the stock ledger, orders, invoices, returns and settlements.
- Display as `cases = pieces ÷ case capacity` (whole part) and `loose pieces = remainder`, wherever a quantity appears: entry forms, tables, vehicle loads, invoices, reports, PDFs.
- Entry accepts cases, pieces or both; the input is converted to pieces, then re-displayed in normalised form.
- Case capacity is read from the product's pack configuration. Order and invoice lines snapshot the capacity used, so a later change to the product does not alter historical documents.

### 0.3 How this document classifies requirements
- **Confirmed SRS Agency requirements** — Section 0, and the business workflows and functional requirements in Sections 4, 5 and 7, which the owner specified for the pilot. Real SRS data (catalogue, prices, identity) is still to be supplied; see Section 9A.
- **Generic INAIVO platform architecture** — Section 6 and the tenant, permission, ledger, audit and security rules in Sections 4, 6.5 and 11. Valid for any agency.
- **Future features outside the pilot scope** — Section 9B.

### 0.4 Clean-up log (what was removed or flagged in v1.2)
| Item found | Where | Action |
|---|---|---|
| "The old two-agency setup" as a former assumption | Section 1 of v1.1 | Kept only as a statement that it is not the business assumption |
| Case-to-piece example using 24 and 12 pieces per case | Section 5.2 of v1.1 | Replaced by the 9-pieces-per-case rule in 0.2 |
| Bill-revision example naming "Soda" and "Lime" | Section 5.6 of v1.1 | Product names neutralised until the SRS catalogue is supplied. Restore them if they are genuine SRS products |
| "Sample Beverages Agency", a Salem address, GSTIN `33AAAAA0000A1Z5`, phone and email placeholders | Figma frames 03–09, 18, 20–27 | Not to be reused anywhere. The Figma file itself was not edited |
| Beverage SKUs (Cola Classic, Lime Soda, Orange Fizz, Tropical Mango) with pack sizes and prices | Figma frames 07, 11, 12, 14, 15, 18, 29 | Not to be reused as SRS data |
| Fictitious tenants (North Star Distributors, City Wholesale, Greenline Traders) and subscription plans | Figma frame 28 | Not to be reused; plans are outside the pilot |
| Open decision "final product name and logo" | Section 9 of v1.1 | Closed: INAIVO and the supplied logo are confirmed |
| "Temporary placeholder until final branding is approved" | Section 5.1 of v1.1 | Removed: branding is confirmed |

No implementation, sample dataset or generated documentation existed at the time of this revision, so there was nothing further to clean. No historical file was deleted.

### 0.5 Sample-data rule
- Until real SRS data is supplied, sample data must be neutral placeholders (for example "Product A · 9 pcs/case") and visibly labelled as sample. Do not invent SRS products, prices, customers, GSTIN or addresses.
- Tenant-isolation tests use a synthetic fixture with no business identity (for example "Test Tenant B"). It exists only in automated tests and never appears as a second agency in the product.

### 0.6 Version 1.3 decisions (owner-confirmed, supersede conflicting text)

**A. Whole-piece packaging**
- No fractional pieces anywhere. The individual piece is the only unit stored; stock, cart, orders, invoices, vehicle stock and delivery all hold whole pieces.
- Each product configures: pieces per full case (the authoritative conversion basis), and optionally the whole pieces in a half case and in a quarter case. Half and quarter are whatever the agency sets; they are not assumed to be 50% or 25%.
- Owner's example: full case 9 pieces, half case 5, quarter case 3, piece 1. The rule must also work for other capacities, such as 24.
- A product that has no half or quarter case configured does not offer those units.
- Case and loose-piece breakdowns are displayed automatically. Because units are stored as pieces, two half cases of 5 are 10 pieces and display as 1 case 1 piece.
- Quantities on a confirmed order or bill may not exceed available stock.
- Order and invoice lines keep a snapshot of product identity, packaging and price.

**B. Proportional pricing**
- Unit piece rate = full-case price ÷ pieces per case. Line amount = that rate × whole pieces.
- Owner's example at ₹300 per 9-piece case: full case ₹300.00, half case (5) ₹166.67, quarter case (3) ₹100.00, one piece ₹33.33.
- Decimal-safe arithmetic only; no floating point.
- Rounding policy (assistant's implementation of the owner's rule): money is held in whole paise; a line amount is `case price × pieces ÷ pieces per case`, divided once on the line's total pieces and rounded half up to the paisa. A rounded per-piece rate is shown for information but never multiplied, because 9 × ₹33.33 would give ₹299.97. Invoice totals are the sum of line amounts. Whether the invoice total is also rounded to the rupee is an agency invoice setting, undecided.

**C. Agency onboarding and dynamic agency information**
- SRS Agency (Sri Amma Agency) remains the sole pilot agency.
- Nothing agency-specific is hardcoded in screens, business logic or invoice templates.
- First registration collects: legal business name, display name, logo, GSTIN and tax details, registered address, contact information, invoice configuration and other agency settings.
- These live in separate agency-profile and configuration tables. The Admin portal has a dedicated agency profile and settings area, subject to permissions.
- The owner uploads the logo in the running application. The upload interface must work, with storage and API integration prepared, and the logo fetched from the backend. No placeholder or static agency logo is embedded; an agency without a logo shows its name in type.

**D. Mock and dynamic data**
- Neutral placeholder data is allowed for development and tests, clearly labelled, kept in separate fixtures and repositories, never mixed with real records.
- No SRS product names, customers, prices, GSTIN, addresses or logo are hardcoded. No static value stands where a database value is expected.
- Connecting the backend later must not require redesigning screens.
- The logo, GSTIN, catalogue and real prices are not prerequisites for design or development; they are entered at onboarding.

**E. Legacy eBill software**
- Reference only, for understanding current operations and invoice conventions.
- INAIVO does not depend on it. Its agency data, branding, credentials and assumptions are not copied. Its database is not modified or connected to.

**F. Implementation scope (replaces the roadmap in Section 10 for sequencing)**
1. Information architecture and design: all five roles, screen inventory, design system, navigation and workflows, responsive web and mobile.
2. Frontend: complete mobile and web, working navigation and interactions, all states, labelled mock repositories.
3. Backend foundation: modular architecture, schema and migrations, agency onboarding and profile tables, API contracts, authorisation and tenant isolation, packaging, pricing, stock and invoice models. No live database and no deployment without the owner's explicit authorisation.
4. Verification: unit conversions, proportional pricing, agency onboarding, role permissions, data isolation and all major workflows.

**G. Technical choices adopted** (assistant's recommendations, taken as the working basis because implementation was authorised without objection; the owner may still change them): one TypeScript codebase; React web console for Platform Admin, Agency Admin and Office; Expo React Native app for Salesman and Customer; NestJS modular monolith on PostgreSQL; shared domain package for business rules.

**H. Implementation state at v1.3**
- Implemented and tested: the shared domain rules for packaging, proportional pricing, money handling, stock limit, line snapshots and agency onboarding completeness (`packages/domain`, 19 automated tests, all passing on 12 November 2026).
- Written: the information architecture and screen inventory (`docs/INFORMATION_ARCHITECTURE.md`, 101 screens) and the INAIVO design system.
- Mocked: three neutral sample products in `packages/mock-data`.
- Not started: every application screen, the backend, migrations, API contracts.

---

## 1. Project identity and vision

### Working project identity
- **Business / pilot agency:** SRS Agency (Sri Amma Agency) — sole and exclusive pilot customer. Exact legal name for invoices to be confirmed (Section 9A).
- **Product category:** Distribution Management System (DMS) + e-billing + inventory + order/delivery + customer portal.
- **Application / product brand:** **INAIVO** (confirmed spelling; do not use the mistaken spelling “INEVO”).
- **Brand tagline / promo motto:** **Trade Smarter. Grow Together.**
- **Brand descriptor:** **Distribution • Retail • Billing • Business**.
- **Application icon/logo:** use the owner-provided green storefront/shopping-bag symbol with a leaf motif, supplied as `INAIVO_Application_Logo.png` alongside this capsule. Treat it as the current selected logo artwork/reference; do not replace it with a generic AI-generated logo without approval.
- **Wordmark:** display the name `INAIVO` as the text wordmark beside/below the symbol where a full brand lockup is needed. The standalone app icon can use the symbol without text.
- **Pilot scope:** Build for SRS Agency only.
- **Future direction:** Architecture and tenant boundaries should allow the product to be offered to other distributors/agencies later as a multi-tenant SaaS. Only SRS Agency operates in the pilot. An earlier two-agency setup is not the business assumption and must not be revived.

### Confirmed brand identity

![INAIVO application logo](INAIVO_Application_Logo.png)

- **Correct brand spelling:** `INAIVO` — exact uppercase spelling.
- **Tagline:** “Trade Smarter. Grow Together.”
- **Descriptor / product category line:** “DISTRIBUTION • RETAIL • BILLING • BUSINESS”.
- **Industry:** Business Technology / B2B SaaS.
- **Initial market:** Tamil Nadu, India.
- **Target customers:** FMCG distributors and retailers.
- **Long-term vision:** A connected business ecosystem.
- **Primary logo direction:** green retail storefront / shopping-bag silhouette combined with a leaf motif, on a clean light background. Preserve the recognizable supplied symbol and its green identity.
- **Brand usage:** The INAIVO master brand is global across the product. Each agency's own logo and legal business identity remain separately configurable and must be used on that agency's invoices/e-bills.
- **Trademark status:** The name is selected as the brand direction, but trademark clearance has not been confirmed. Do not describe it as legally registered or trademark-cleared.

For future UI, website, app icon, splash screen, login screen, pitch deck and marketing collateral, use INAIVO consistently. Do not revive the temporary `APP NAME` placeholder or the incorrect spelling `INEVO`.

### Product objective
Create one connected application that manages the distribution business from product and stock receipt through customer ordering, agency verification, billing, delivery, collections, returns, wallet/refunds, reporting, and customer communication.

This is not merely an invoice generator. It is intended to be the operational system of record for the agency.

### Project-owner working preferences
- Requirements and workflows must be captured comprehensively; do not silently omit modules.
- The owner wants a professional, high-value enterprise UI—not a generic AI-looking dashboard.
- Avoid pink/purple themes, gradients, decorative excess, oversized rounded cards, and overly minimal layouts.
- Preferred visual direction: deep navy / charcoal / white / slate grey, with restrained blue or teal accents; strong typography; disciplined spacing; readable, information-dense tables; meaningful charts; consistent icons.
- Use the Figma design as a future implementation reference.
- The owner wants to review designs visually, but has now asked for a portable project capsule so work can continue in another AI coding/design assistant.
- Implementation was authorised by the owner on 12 November 2026 (Section 0.6). Do not alter production data. Obtain explicit approval for implementation/deployment and production-impacting changes.

---

## 2. Current project state — important distinction

### Existing legacy application and files inspected
The uploaded `E-bill_software.zip` contains:
1. `eBill Software DB.py`
2. `ebill_software_db_CORE_database.sql`

The Python source is a Windows desktop application built with:
- Python
- Tkinter / ttk GUI
- MySQL Connector
- MySQL database
- ReportLab PDF generation
- PyMuPDF / fitz and PyPDF2 for PDF handling/merging/preview
- Pillow for image handling
- qrcode
- Windows printing modules (`win32print`, `win32ui`, `win32api`)
- Other utility packages including `psutil` and `pyautogui`

The SQL dump identifies a MySQL 8.0.40 database and contains legacy tables such as:
`agency_info`, `company_info`, `user_info`, `customer_info`, `route_info`, `manufacture_info`, `scroll_folder_category_info`, `category_info`, `product_info`, `free_supply_info`, `stock_info`, `purchase_info`, `purchase_item_info`, `invoice_info`, `invoice_items_info`, `product_price_history_info`, `softwareimages`, and `changing_imgs`.

**Security note:** The supplied SQL dump is large and contains database content and binary image data. Do not paste its data, passwords, user records, or other potentially sensitive values into prompts or public repositories. Review credentials and personal data before sharing any source bundle.

### Legacy e-bill / PDF visual reference
The Python source includes ReportLab PDF-generation routines using A4 portrait pages and A4 landscape output. The inspected code includes:
- Outer page border and boxed header area.
- Date and time.
- Company/agency branding image placement.
- Structured tabular content.
- Portrait PDF generation and a landscape arrangement that places portrait pages side-by-side.
- PDF preview/printing support.

The earlier inspection noted that some PDF sections are labelled as stock/purchase reports. Do not assume every legacy PDF routine is a complete statutory sales tax-invoice implementation. Use the source as a **visual/layout reference**, then design a proper invoice with the correct invoice fields and have tax/accounting requirements validated.

### New application implementation status
- This is a new product direction / planned rebuild, not a verified migration of the legacy desktop program.
- No new backend or production database implementation is confirmed as completed.
- The architecture below is a target proposal and must not be described as already deployed.
- Requirements and UI/UX planning have been developed; implementation remains a separately approved phase.

---

## 3. Figma design status

**Existing Figma file:**  
https://www.figma.com/design/FdbmAhc8IbXNtWDGol10vU

A first-pass editable Figma blueprint was reported as created with **31 screens**. It included:
- Platform login and company registration.
- Global branding and agency branding.
- Platform / company administration and office dashboards.
- Products, pricing, purchases, stock, vehicle loading and salesman billing.
- Customer catalogue, pre-booking and order acknowledgement.
- Returns, wallet, payouts and collections.
- Delivery reminders, notifications and announcements.
- Reports, complaints, permissions and audit history.
- A4 e-bill concept.

### Branding model in the design
- Global application name `INAIVO`, tagline and logo are intended to be controlled from one reusable global brand component / central brand setting.
- Replacing the global brand assets in that central location should update them consistently across all app screens.
- Each agency must separately maintain its own legal/business identity: agency name, logo, GSTIN, address, contact details and invoice preferences.
- Agency identity must appear on that agency's e-bills; one agency's branding must not leak into another tenant's bills.

### Design quality revision requested
The owner said the first pass looked too minimal and generic / AI-generated. A reconstruction was requested with a premium enterprise SaaS visual system:
- Deep navy, charcoal, white, slate grey, restrained teal/blue.
- Professional typography (Inter / Manrope-like hierarchy).
- Realistic data density and compact, legible tables.
- Strong alignment, consistent spacing, refined navigation and restrained cards.
- No pink/purple color theme or decorative gradients.

**Important limitation from the previous session:** Figma MCP integration reported that its Starter-plan tool-call usage limit had been reached. The redesign was NOT confirmed as applied. The previous 31-screen design remains the last reported first-pass state. Do not claim the premium redesign is complete. The exact reset date was unknown; it cannot be calculated from the time the limit was reached alone.


### Review of the exported Figma frames (12 November 2026)
The owner exported all 31 frames to PDF and they were reviewed in full. Findings:
- All 20 desktop frames share one template (four number tiles above one short table). No forms, detail views, filters, dialogs or empty states are designed, so no workflow is designed.
- Coverage is 31 frames against the 83 screens in Section 8. Salesman has 3 of 14; Customer has 5 of 19.
- The visual language is navy/blue with Inter, which the owner has since rejected in favour of a warm ivory, charcoal and deep-green direction derived from the logo.
- Errors not to carry forward: the stock ledger and the Admin/Office notification centre are drawn inside the platform operator's navigation; salesman frames reuse the customer's bottom navigation; sample figures are unlabelled; the invoice is titled "Tax Invoice" with zero tax and no HSN or CGST/SGST split.
- Worth keeping: the reference numbering scheme (ORD, INV, GRN, PUR, RET, PAY, COL, CMP, TRIP), the customer's "you asked / agency" bill comparison, and the settlement screen that flags a stock shortage with its value.
- All agency-specific content in the frames is placeholder material for a different, fictitious agency. See the clean-up log in Section 0.4.

Use the Figma file only as a module list and vocabulary reference.

---

## 4. Users, roles and access control

Design role-based navigation and permissions for:

1. **Platform Admin** — SaaS operator; manages platform-level configuration, tenant onboarding and platform-wide controls.
2. **Company / Agency Admin** — manages the agency workspace, staff, products, pricing rules, stock approvals, financial controls, reports and permissions.
3. **Office Staff** — handles customer/order operations, stock inward entries, invoice verification/editing, delivery coordination, collections, returns and wallet processing within assigned permissions.
4. **Salesman / Sales Staff** — manages assigned routes/customers, creates orders and bills, handles vehicle stock, deliveries and collections; can edit only bills/orders they created or sent, subject to acknowledgement locks.
5. **Customer / Retail Shop** — views catalogue and own account, places orders/pre-bookings, reviews and acknowledges revised bills, tracks delivery, requests returns and wallet payout/redemption, and receives agency communications.

### Tenant isolation
- Every company/agency-owned record must be tenant-scoped.
- A customer belonging to Agency A must never receive Agency B's orders, announcements, stock alerts, invoices, notifications or data.
- Enforce tenant isolation in backend authorization and database policies—not merely by hiding UI elements.
- Platform Admin cross-tenant access must be explicit, audited and permission-controlled.

---

## 5. Functional requirements — complete master scope

### 5.1 Authentication, onboarding and global settings
- Login flows for platform, agency staff and customers.
- Company/agency registration and workspace setup.
- Role-based access and permissions.
- Central global app name/logo setting, holding the confirmed INAIVO name, tagline and logo.
- Separate agency branding and invoice identity settings.
- Agency profile fields: legal name, logo, GSTIN, address, contact numbers, email and invoice preferences.
- Agency can edit its own branding and e-bill details.
- Changes to global brand assets should propagate through the shared app component; agency assets should affect only that agency's workspace and bills.

### 5.2 Master data and catalogue
- Products, product codes/SKUs, product names, brands/categories, manufacturer, unit and pack configuration.
- Product-specific case-to-piece conversion. Every quantity is normalised by the product's own case capacity, as defined in Section 0.2 (9 pieces per case: 18 pieces = 2 cases 0 pieces; 19 pieces = 2 cases 1 piece; 18 cases = 162 pieces).
- Product pricing and price history.
- Routes, shops/customers, customer contacts, addresses and assigned salesman.
- Customer-specific / shop-level product preferences and sales history where appropriate.
- Free-supply / promotional case rules and tracking.

### 5.3 Purchases and godown stock inward
- Record stock received from manufacturer/company.
- Staff can enter product, quantity, cases, loose pieces, purchase reference and received date.
- Staff-created inward entries remain **Pending Approval** and must not increase available stock until approved.
- Admin verifies actual received quantity and approves or rejects.
- Approval/rejection, actor, timestamp and reason must be auditable.
- Once approved, post stock to the godown inventory ledger.
- Handle loose pieces, partial cases and product-specific conversion according to Section 0.2.

### 5.4 Inventory and stock locations
Maintain distinct inventory locations:
- Godown / warehouse.
- Salesman vehicle.
- Customer/shop stock visibility where the business process requires it.

Rules:
- Transfers between godown and vehicle must be recorded as stock movements, not duplicated stock.
- Vehicle loading, unloading, returns and salesman settlement must reconcile.
- Customer/shop-level stock or sell-through visibility should be supported where data is legitimately captured.
- Maintain a stock ledger with opening, inward, transfer, sale, return, adjustment and closing movements.
- Prevent negative stock and concurrent overselling.
- Revalidate stock transactionally at invoice/order confirmation time.
- Zero available stock must block confirmed billing/order allocation.
- Pre-booking may remain available when stock is zero.
- Do not show stock as available merely because a salesman or customer requested it.

### 5.5 Orders, pre-booking and order lifecycle
- Customer can browse catalogue and place an order with products and quantities.
- Salesman can create orders for assigned shops.
- Office can review and coordinate orders.
- Order status must distinguish at least: Draft, Submitted, Under Review, Awaiting Customer Acknowledgement (where revised), Confirmed, Allocated, Partially Delivered, Delivered, Cancelled, and Rejected / On Hold as appropriate.
- A pre-booking request is **not a confirmed sale** and must not be treated as an invoice or stock allocation.
- When out of stock, show Out of Stock and a Notify Me / Pre-Book action.
- Record requested items, quantities, date and request status.
- When approved inward stock becomes available, notify relevant pre-booking customers belonging to that agency.
- Customer then confirms the order subject to current stock availability.
- Keep requested order date, promised delivery date and actual delivery date separately.

### 5.6 Bill / invoice editing, verification and acknowledgement
Business case: a shop may request three cases of one product and three cases of another, but the agency may know that a different product mix is more suitable for that shop. Agency staff may propose a change, and the customer must see and accept the revised bill.

Permissions:
- Customer: may edit their own submitted order/bill before acknowledging the agency's revised version, subject to order state.
- Salesman: may edit only bills/orders that the salesman created or sent.
- Office Staff: may edit any relevant customer/salesman bill within agency scope.
- Admin: can view all bills and audit history; editing authority should be controlled by explicit permission.
- All edit actions must be authorized server-side.

Workflow:
1. Customer or salesman submits an order/bill.
2. Office / authorized salesman reviews items, quantity, stock, price and shop needs.
3. Authorized person edits permitted fields.
4. Customer receives a clear notice: “Your bill/order has been updated by the agency.”
5. Customer sees original vs revised line items, quantities, rates and totals, plus editor role/name as appropriate and edit time.
6. Customer accepts/acknowledges or raises a query.
7. Acknowledgement locks that bill version against ordinary edits.

Audit:
- Preserve every version; never silently overwrite the original.
- Store actor user ID, role, timestamp, changed fields, before/after values, reason and version number.
- Customer-facing view must clearly identify that the agency updated the bill and show when.
- Admin and Office can see the exact staff member who edited it.
- Salesman can see edit history for their own submitted bills.
- If a change is needed after customer acknowledgement, issue a new revised bill/version or an adjustment/credit/debit document; preserve the acknowledged version and its audit trail.
- Define whether a post-acknowledgement revision requires renewed customer acknowledgement before final fulfilment.

### 5.7 E-bill / invoice design
- Agency-specific logo, legal name, GSTIN, address and contact details.
- Customer/shop name, address and relevant tax identifiers if applicable.
- Invoice number, invoice date/time, order reference, salesman/route where relevant.
- Product code/name, pack size, cases, pieces, quantity, rate, discount/free quantity, tax breakdown where applicable, line amount and grand total.
- Payment received, wallet adjustment, balance/outstanding and payment mode.
- Clear original/revised version and acknowledgement status where relevant.
- Print-ready A4 portrait format; consider landscape/compact output where useful.
- Follow the legacy PDF's bordered A4 structure and boxed header as a visual reference, but produce a clean modern and legally reviewed invoice.
- Do not assume the legacy report layout is automatically GST-compliant. Validate tax fields and invoice rules with the agency's accountant / applicable regulations before production.

### 5.8 Delivery management and recurring pending-delivery reminders
- Track assignment, route, salesman, promised date, delivery attempts, partial delivery, actual delivery and reason for delay.
- If an order remains undelivered, start a pending-delivery reminder from the day after the order is placed (as specified by the owner; exact business-day/weekend/holiday handling remains to be finalized).
- Initial pending reminder goes to Admin and Office.
- Admin/Office can acknowledge the reminder. Acknowledgement means “seen / taken responsibility”, **not delivered**.
- After acknowledgement, while the order is still pending, send reminders at three-hour intervals to the mobile app and web app.
- Stop reminders when the order is delivered or cancelled.
- Dedicated notification centre with history, read/unread state and deep link to the relevant order.
- The dashboard should surface overdue orders and responsible staff.
- Clarify operational edge cases during detailed specification: overnight quiet hours, weekends/holidays, partial delivery, reassignment and escalation.

### 5.9 Notification centre and announcements
Notification types include:
- New order.
- Bill revised / acknowledgement required.
- Stock available for pre-booking.
- Pending delivery and repeat reminders.
- Delivery status.
- Payment / collection / outstanding updates.
- Return and wallet events.
- Company announcements and agency holiday notices.
- Important price / operational updates.

Requirements:
- Separate notification tab in mobile and web experiences.
- Role- and tenant-scoped audience.
- Read/unread state and unread count.
- Unread notifications remain visually highlighted until opened/read; do not clear simply because a push was delivered.
- Show date/time and related record link.
- Push notifications for supported mobile devices and web notifications where configured.
- Maintain notification history.
- Admin can send immediate or scheduled announcements to all customers of that agency only.
- Include holiday/closure notices and important operational messages.
- Avoid cross-company notification leakage.

### 5.10 Returns, claims, wallet and refunds
- Customer can submit return/claim request against an invoice/order with product, quantity, reason and evidence where needed.
- Office reviews the return; approval authority and thresholds are configurable.
- The intended business option may be wallet credit instead of replacement goods.
- When an eligible return is approved, credit the approved monetary value to the customer's wallet.
- Wallet balance is visible in the customer's profile/app; Office and Admin can view balances for their authorized customers.
- Provide wallet transaction history and references to original return/invoice.

Customer wallet choices:
1. Apply all or part of wallet balance to a future bill, at the customer's choice.
2. Request full or partial cash payout.
3. Request full or partial UPI payout.
4. Submit a request asking the agency to deduct a chosen wallet amount and pay the remainder / specified amount through the selected process, subject to policy and verification.

Office/Admin:
- Office can process cash or UPI payout, record payment details and reference.
- Admin approval / verification can be required by configured policy.
- Office may initiate a payout on behalf of a customer, with a traceable record.
- Customer must see request, approval and completion status.

Accounting controls:
- Use an append-only wallet ledger; do not directly overwrite the balance.
- Wallet request must not debit balance merely on request submission.
- Debit only after the payout is actually completed, or reserve the amount with a clearly modelled pending hold to prevent double spending.
- Wallet use on invoice must be recorded as a ledger debit linked to that invoice.
- Prevent duplicate return credits and duplicate payout completion.
- Record who requested, approved, paid and verified each transaction, with timestamps and payment references.
- Reconcile cash/UPI payouts with agency accounts.

### 5.11 Billing, collections and customer account
- Support full and partial payments.
- Track invoice-level and customer-level outstanding balances.
- Record payment mode, receipt/reference, date/time and staff member.
- Customer profile should show invoices, payment history, outstanding, returns, wallet and order history.
- Support salesman collection and office collection workflows with reconciliation.
- Track free cases / promotional supplies distinctly from paid quantity and amount.
- Price snapshots should preserve the price used at the time of invoice, even if the product master price changes later.

### 5.12 Daily dashboard, reports and business analytics
Admin and Office dashboard should include real database-backed metrics:
- Today's orders and order count.
- Today's invoiced sales.
- Godown stock and low/out-of-stock products.
- Pending stock inward approvals.
- Pending and overdue deliveries.
- Complaints / open issues.
- Collections and outstanding.
- Returns and claims awaiting action.
- Wallet payout requests.
- Salesman activity and settlement.

Comparison views:
- Today vs yesterday.
- Same weekday last week.
- Last 7 days vs previous 7 days.
- Weekly and monthly sales.
- Salesman-wise and route-wise sales.
- Product / brand / customer performance.
- Stock movement and return trends.

Do not display invented sample numbers as actual business data. Mark prototypes clearly as sample data.

### 5.13 Complaints and customer service
- Customer can submit a complaint/enquiry.
- Route customer enquiries to Office for a call-back / follow-up, as required by the business.
- Track category, status, assigned staff, response, resolution and timestamps.
- Keep complaint history visible to authorized roles.

### 5.14 Day-end and operational controls
- Day-end sales, collections, returns, free supplies and salesman settlement.
- Reconcile vehicle opening stock, loaded stock, sales, returns and closing stock.
- Capture cash/UPI collections and outstanding.
- Exceptions and mismatches require explanation and audit trail.
- Reports should be exportable/printable where required.

---

## 6. Target technical architecture — proposed, not yet verified as implemented

The following is a recommended target architecture based on prior planning. Treat it as a proposal until the owner explicitly approves the technology choices and a technical design is completed.

### 6.1 High-level architecture
**Client applications**
- Mobile app for Salesman and Customer; mobile-friendly Admin/Office access as needed.
- Web application for Platform Admin, Company Admin and Office operations.
- Shared design system and API contracts across clients.

**Backend**
- API service with modular business domains.
- Authentication and role/tenant authorization.
- Transactional order, invoice, stock, wallet and payment services.
- Background job / scheduler for delivery reminders and scheduled announcements.
- Notification dispatch service for push and web notifications.
- PDF/e-bill generation service.
- Audit/event logging.

**Data**
- PostgreSQL relational database as the proposed system of record.
- Object storage for agency logos, product images, return evidence and generated invoice PDFs.
- Realtime/event delivery for relevant status updates.
- Backups, migrations and observability.

### 6.2 Previously discussed technology direction
- **Database:** Supabase PostgreSQL was proposed.
- **Auth / storage / realtime:** Supabase services were proposed as candidates.
- **Backend API:** Not finally locked. A dedicated API service (for example FastAPI) is a viable proposal, but do not state it is already implemented for this distribution project.
- **Frontend:** Mobile + web are required; exact framework choice for this new distribution project has not been conclusively recorded. Do not assume the separate GMS Flutter project is the same codebase.
- **Notifications:** Push and web notifications are required; provider and implementation design remain to be finalized.
- **PDF:** Legacy reference uses ReportLab / PyMuPDF; new service may reuse a server-side PDF generation approach after review.
- **Hosting:** Not finally selected for this project.
- **Payments:** Cash and UPI are required as recorded methods; direct payment-gateway integration has not been specified or approved.

### 6.3 Suggested backend modules
A modular monolith is a sensible first release (simpler to operate than premature microservices), with clear domain boundaries:
1. Identity & tenant management.
2. Company/agency settings and branding.
3. Users, roles and permissions.
4. Customers, shops and routes.
5. Products, brands, packs and pricing.
6. Purchases and stock inward.
7. Inventory ledger and transfers.
8. Orders and pre-bookings.
9. Invoices, revisions and acknowledgement.
10. Delivery and route operations.
11. Collections and customer accounts.
12. Returns and claims.
13. Wallet and payouts.
14. Notifications and announcements.
15. Complaints / support.
16. Reports and analytics.
17. Audit and day-end settlement.

### 6.4 Proposed database architecture / entity groups
Use UUID or otherwise robust primary keys, explicit tenant ownership, foreign keys, indexes, timestamps and audit columns. Avoid relying on names as keys.

**Tenant / identity**
- `tenants` / `agencies`
- `tenant_branding`
- `users`
- `roles`
- `permissions`
- `user_role_assignments`
- `user_devices` / `push_tokens`
- `customer_users` or customer account links

**Master data**
- `customers` / `shops`
- `routes`
- `salesman_route_assignments`
- `manufacturers`
- `brands`
- `categories`
- `products`
- `product_pack_units` (piece-per-case conversion)
- `product_price_history`
- `customer_product_preferences` (if approved)

**Purchasing and inventory**
- `purchase_orders`
- `purchase_order_items`
- `stock_inward`
- `stock_inward_items`
- `stock_approvals`
- `inventory_locations` (godown, vehicle, etc.)
- `inventory_balances` (derived/cache only; ledger remains authoritative)
- `inventory_transactions` / `stock_ledger`
- `stock_transfers`
- `vehicle_loads`
- `vehicle_load_items`
- `stock_adjustments`
- `free_supply_rules` and `free_supply_transactions`

**Orders, invoices and delivery**
- `orders`
- `order_items`
- `prebooking_requests`
- `invoices`
- `invoice_versions`
- `invoice_items`
- `invoice_acknowledgements`
- `invoice_edit_audit`
- `deliveries`
- `delivery_items`
- `delivery_attempts`
- `delivery_reminders`
- `order_status_history`

**Finance, returns and wallet**
- `payments`
- `payment_allocations`
- `customer_ledger`
- `returns`
- `return_items`
- `return_approvals`
- `wallet_accounts`
- `wallet_transactions` (append-only ledger)
- `payout_requests`
- `payout_transactions`
- `salesman_settlements`
- `day_end_closings`

**Communication and support**
- `notifications`
- `notification_deliveries`
- `announcements`
- `announcement_audiences`
- `complaints`
- `complaint_updates`

**Platform operations**
- `audit_logs`
- `idempotency_keys`
- `file_assets`
- `system_settings`

These are logical design entities, not a claim that these tables already exist. Normalize transactional data; snapshot product descriptions, pack size, price and tax values on order/invoice lines so historical records remain stable.

### 6.5 Critical database and transaction rules
- Tenant ID on every tenant-owned row; enforce Row Level Security (RLS) if using Supabase and validate authorization in the API too.
- Never trust a client-supplied tenant ID or role without server-side verification.
- Stock movements and invoice confirmation must be atomic/transactional.
- Prevent concurrent overselling with row locking or equivalent safe inventory allocation.
- Use an immutable stock ledger; balance is derived or maintained transactionally.
- Use an immutable wallet ledger; balance must reconcile to entries.
- Invoice revisions preserve prior versions and acknowledgement records.
- Use idempotency keys for order submission, payment callbacks, return credits, wallet payout and notification-triggering events.
- Commit business transactions before dispatching notifications; notification failure must not roll back a committed order or payment.
- Use an outbox/background worker pattern for reliable asynchronous notification delivery.
- Record timestamps in UTC in storage and render in the agency/customer's local timezone.
- Maintain audit logs for sensitive edits, approvals, stock adjustments, payouts and permission changes.
- Never expose database service-role keys or privileged secrets in mobile/web clients.
- Back up production data and test migrations/rollback before release.

---

## 7. Key business workflows (compact reference)

### Stock inward
Supplier/manufacturer delivery → staff inward entry → pending approval → Admin verifies → approve/reject → approved stock posts to godown ledger → stock availability recalculated → matching pre-booking customers notified.

### Out-of-stock pre-booking
Customer requests unavailable item → pre-booking request stored (not a sale) → stock approved and available → customer notified → customer confirms → stock revalidated and allocated → order proceeds.

### Agency-edited bill
Customer/salesman order → authorized review/edit → new invoice/order version + audit trail → customer sees agency-updated notice and differences → customer acknowledges → version locked. After acknowledgement, use a new revision/adjustment, never silent overwrite.

### Delivery reminder
Order submitted → next day if still undelivered, notify Admin/Office → staff acknowledges responsibility → repeat every 3 hours while still pending → stop on delivered/cancelled. Acknowledgement is not delivery completion.

### Return-to-wallet
Customer return request → office review → authorized approval → approved credit posted once to wallet ledger → customer chooses bill adjustment or cash/UPI payout → approval/processing → payout completed and ledger debited → receipt/reference retained.

### Company announcement
Admin creates immediate/scheduled message → audience restricted to own agency → notification appears in app/web notification centre → unread until opened → delivery/read history retained.

---

## 8. UI/UX screen inventory — do not omit modules

### Platform Admin
- Platform login.
- Platform overview dashboard.
- Tenant/agency directory.
- Create / onboard agency.
- Tenant status and plan/configuration.
- Platform users and access.
- Global app branding settings.
- Platform audit / activity.

### Company Admin
- Agency login / workspace selection.
- Agency dashboard.
- Agency profile and branding.
- Staff / roles / permissions.
- Customer/shop directory and profile.
- Routes and salesman assignment.
- Manufacturer / supplier directory.
- Product / brand / category catalogue.
- Pack conversion configuration.
- Price management and price history.
- Purchase orders and purchase history.
- Stock inward queue and approval.
- Godown stock ledger.
- Vehicle stock and transfers.
- Orders and pre-bookings.
- Invoice review, revisions and acknowledgement history.
- Delivery board and overdue orders.
- Collections, outstanding and settlements.
- Returns / claims approvals.
- Wallet ledger and payout approvals.
- Notifications and announcements scheduler.
- Complaints.
- Day-end closing.
- Sales, stock, customer and financial reports.
- Audit history.
- Agency e-bill configuration / preview.

### Office Staff
- Office dashboard.
- Order queue and order details.
- Customer search / profile.
- Stock inward entry.
- Pending inward approval view (approval only if permission granted).
- Godown inventory.
- Invoice verification and edit.
- Customer acknowledgement tracking.
- Delivery assignment / follow-up.
- Pending delivery reminder queue.
- Collections / receipts.
- Returns and claims processing.
- Wallet payout processing.
- Complaints / call-back queue.
- Reports and day-end support.
- Notification centre.

### Salesman
- Salesman login.
- Daily route / assigned shops.
- Customer/shop profile and order history.
- Customer catalogue and order entry.
- Own submitted bills / bill editing.
- Customer order/bill acknowledgement status.
- Vehicle stock and load sheet.
- Sales and delivery entry.
- Partial delivery / failed delivery reason.
- Collection and receipt entry.
- Returns / damaged goods reporting.
- Free supply tracking.
- Day-end stock and cash settlement.
- Notifications.

### Customer
- Customer login / registration.
- Home / announcements.
- Product catalogue and search.
- Product details / pack sizes / availability.
- Cart and order placement.
- Out-of-stock pre-book / notify me.
- Order history and tracking.
- Revised bill review with original-vs-updated comparison.
- Accept / acknowledge / raise query.
- Invoice / e-bill history and PDF view.
- Delivery status.
- Payment history and outstanding balance.
- Return / claim request and status.
- Wallet balance and ledger.
- Wallet-to-bill adjustment choice.
- Cash / UPI payout request.
- Complaints / enquiry / call-back request.
- Notification centre and read/unread state.
- Profile and shop details.

### Shared responsive design requirements
- Web-first dense operational tables for Admin/Office.
- Mobile-first quick actions for Salesman and Customer.
- Responsive layouts, not simply scaled desktop screens.
- Empty, loading, error, permission-denied and offline states.
- Search, filters, pagination, sorting and export where appropriate.
- Confirmation dialogs for irreversible actions.
- Clear status chips and timestamps.
- Accessible contrast and readable type.
- Use realistic sample data only when clearly labelled as sample.

---

## 9. Open decisions / unresolved specifications

Do not silently invent answers. Raise these when implementation planning reaches the relevant module:
1. ~~Final product/application name and final global logo.~~ Closed in v1.1/v1.2: INAIVO and the supplied logo are confirmed.
2. Final frontend framework(s) for mobile and web.
3. Whether backend is FastAPI, Supabase Edge Functions, or a combination; define exact ownership of business logic.
4. Hosting, environments, domain and deployment approach.
5. Authentication method and customer onboarding rules.
6. Exact role permission matrix, including Admin bill-edit permission.
7. GST/tax calculation, invoice numbering, credit/debit notes and statutory invoice compliance.
8. Whether customer-facing order is converted to invoice before or after agency review/stock allocation.
9. Stock reservation policy and expiry for unacknowledged orders.
10. Return eligibility, approval thresholds, refund valuation and payout policy.
11. Wallet hold/reservation handling for pending payout requests.
12. Delivery reminder quiet hours, holidays, weekends and escalation policy.
13. Exact meaning and source of customer/shop stock visibility.
14. Whether UPI payout is manual bank/UPI transfer recording or integrated payout provider.
15. Notification providers, retry rules, delivery receipts and web push setup.
16. Data migration scope from legacy MySQL; no migration has been approved.
17. Multi-tenant commercial plans / subscription billing for future SaaS expansion.
18. Data retention, backups, privacy policy and compliance requirements.


### 9A. SRS Agency data (v1.3)
None of the items below has been supplied, and none is needed before design or development: per Section 0.6 they are entered during agency onboarding or in the running application. Do not invent them and do not wait for them.
1. Exact legal name for invoices (SRS Agency / Sri Amma Agency), GSTIN, registered address, contact numbers, email and agency logo.
2. Product catalogue: product names, codes, manufacturer/brand, pack sizes and **pieces per case** for each product.
3. Pricing structure: how prices are set (per piece, per case, per customer type or route), and whether price groups exist.
4. Routes, number of salesmen and vehicles, and approximate number of retail customers.
5. How shop stock is captured today (reported by the shop, counted by the salesman, or not tracked).
6. A sample of a current SRS invoice, for layout and tax fields.
7. The legacy eBill software is a reference only (Section 0.6 E).

Questions raised by the Figma frames, awaiting the owner's answer:
- ~~Half-case and quarter-case ordering.~~ Resolved in v1.3: configurable whole-piece quantities per product (Section 0.6 A).
- Whether new products created by Office need Admin approval.
- Whether price groups exist.
- Whether shop stock is customer-reported.

Technical choices: adopted as a working basis in Section 0.6 G. Still open: a Tamil-language interface, offline order capture for salesmen, a vector version of the INAIVO logo, whether tax is included in the case price, and versioning orders before a tax invoice is issued.

### 9B. Future features outside the pilot scope (v1.2)
The architecture must not block these, but they are not built for the SRS Agency pilot:
- Onboarding and operating additional agencies; self-service company registration.
- Subscription plans, seats and SaaS billing.
- Platform-level announcements and a platform support desk.
- Payment-gateway or automated UPI payout integration (the pilot records cash and UPI manually).
- Migration of data from the legacy MySQL database (not approved).
- Live push and web-push delivery (interfaces only in the current phase).

Platform Administration screens stay in the pilot in a minimal form, because the tenant model has to exist. This split is the assistant's proposal and is open to the owner's correction.

---

## 10. Implementation roadmap (earlier recommendation; sequencing is now set by Section 0.6 F)

**Phase 0 — Discovery and sign-off**
- Confirm workflows, role permissions, tax/accounting rules and edge cases.
- Inspect legacy Python and SQL more thoroughly.
- Map legacy fields to new domain model; identify gaps and data quality issues.
- Approve architecture and threat model.

**Phase 1 — Foundation**
- Tenant model, auth, role permissions, agency branding.
- Product/customer/route masters.
- Audit logging and secure environments.
- Responsive design system.

**Phase 2 — Inventory and purchasing**
- Purchase/inward, approvals, stock ledger, locations, transfers, vehicle loads.
- Case/piece conversion and concurrency-safe stock checks.

**Phase 3 — Orders and invoicing**
- Customer and salesman order entry.
- Pre-booking and stock availability.
- Invoice generation, versions, agency editing and customer acknowledgement.
- E-bill PDF and print validation.

**Phase 4 — Delivery and collections**
- Delivery assignment, partial delivery, pending reminders.
- Payments, receipts, outstanding and salesman settlement.

**Phase 5 — Returns and wallet**
- Return claims, approval, wallet ledger, invoice adjustment and cash/UPI payout.

**Phase 6 — Notifications and support**
- Notification centre, push/web delivery, announcements, complaints and scheduled reminders.

**Phase 7 — Reporting and launch hardening**
- Dashboard and reconciliations.
- Security/RLS tests, concurrency tests, audit tests, backup/restore, migration rehearsal.
- Pilot acceptance testing with SRS Agency before production launch.

---

## 11. Non-negotiable safeguards

- Do not claim a feature is implemented merely because it appears in a Figma frame or this capsule.
- Do not modify production database records, apply migrations, rotate credentials, deploy or send real customer notifications without explicit authorization.
- Never commit `.env`, passwords, API keys, database dumps containing private data, service-role keys, JWT secrets or signing credentials.
- Never allow one tenant to see another tenant's customers, bills, stock, wallet, announcements or notifications.
- Never permit negative stock or duplicate wallet credit/payout.
- Never overwrite acknowledged invoices or erase audit history.
- Never mark a pre-booking request as a confirmed sale.
- Never interpret reminder acknowledgement as delivery completion.
- Never fabricate dashboard figures or operational status.
- Test role permissions at API/database level, not only in UI.
- Keep financial, stock and audit records traceable and reconcilable.

---

## 12. Instructions for the next AI assistant (Claude / ChatGPT)

You are continuing an existing distribution SaaS product-planning project. Read this entire capsule before proposing changes.

1. Start by summarizing your understanding of the product, current state and unresolved decisions.
2. Preserve the distinction between **legacy desktop system**, **proposed new SaaS architecture**, **Figma first-pass blueprint**, and **implemented production software**.
3. Treat all requirements in Sections 4–8 as the current master requirements baseline.
4. Do not omit any module when creating screen maps, user journeys, database schemas or API plans.
5. SRS Agency (Sri Amma Agency) is the sole pilot customer and the reference business; apply Section 0 before anything else, and never reuse another agency's data, branding or assumptions. Use the confirmed brand identity `INAIVO` and tagline `Trade Smarter. Grow Together.` consistently. The supplied logo asset is bundled beside this capsule. Do not use the mistaken spelling `INEVO`. Do not assume the premium Figma redesign has been applied. The known Figma file is the link in Section 3; first-pass blueprint was reported as 31 screens.
6. Do not claim Supabase/FastAPI/Flutter or any other stack is implemented for this distribution project unless verified from the actual repository. Keep proposed technology decisions labelled as proposed.
7. When the owner asks for UI/UX only, do not change backend, database, source code or production data.
8. When asked to implement, first inspect the actual repository and report its real structure and stack. Then produce a scoped plan and wait for approval before destructive or production-impacting actions.
9. Make changes in small, reviewable increments. Provide verification evidence and list remaining issues.
10. Use the legacy eBill Python/SQL files as reference material, not as a complete specification or a source of credentials.
11. Keep the UI enterprise-grade, restrained and professional; avoid the rejected pink/purple and generic AI-dashboard look.
12. At the end of each approved project update, maintain a new dated project capsule containing changes, verification, current state and unresolved issues.

**End of capsule.**

## 0.7 Version 1.4 decisions (owner-confirmed, supersede conflicting text)

**Mandatory technology stack** (owner-confirmed, overrides Section 0.6 G):
- Mobile: Flutter + Dart, Material 3 themed with the INAIVO design tokens, Riverpod, GoRouter, Dio, Flutter Secure Storage, Firebase Cloud Messaging.
- Web: React 18 + TypeScript, Vite, React Router, TanStack Query, Zustand, React Hook Form + Zod.
- Backend: NestJS modular monolith on Node 22, Prisma on PostgreSQL 16, Argon2id, JWT access + rotating refresh, Socket.IO for in-app realtime.
- Push: Firebase Cloud Messaging for Android, iOS and supported browsers. Expo Push and EAS are explicitly out.
- Storage: S3-compatible interface, local adapter in development, Cloudflare R2 proposed for production (not committed).
- Caching and background jobs: Redis.
- Dev infra: pnpm workspaces, Docker Compose for Postgres and Redis, GitHub Actions for CI.
- Flutter, React and NestJS are not to be replaced without the owner's explicit permission.

**Shared design system** — tokens live in `packages/ui-tokens/tokens.json`. The web app loads them as CSS variables; the Flutter app loads them as generated Dart (`apps/mobile/lib/design/tokens.g.dart`, regenerated by `pnpm tokens:dart`). Both apps use the same palette, typography (Anek Latin, Anek Tamil), spacing and radius scales.

**Notification architecture** — transactional outbox in PostgreSQL. The business transaction writes to `NotificationOutbox` with a stable `dedupeKey`; a dispatcher picks up due rows, writes per-recipient `Notification` records, sends FCM pushes and marks the outbox row dispatched. Retries with exponential backoff, unique dedupe key prevents duplicate records, and the in-app history is authoritative. FCM is best-effort delivery; the in-app history is the record.

**Cost note (as a working assumption, not yet verified for the pilot)** — Firebase Cloud Messaging has no usage charge. Postgres and Redis run locally in development. A production host, object storage and a CDN are still to be chosen. An Apple Developer Program membership ($99/year) is required to publish the iOS app. The architecture is written against a generic Postgres and an S3-compatible object store so any of these can change later.

## 0.8 Implementation state at v1.4

Implemented and tested:
- `packages/domain` with 19 passing tests (unchanged since v1.3).
- `packages/ui-tokens` with CSS and Dart generators.
- `packages/contracts` with Zod schemas for auth, agency, product and order.
- NestJS backend skeleton: auth (sign-in, refresh), agency (register, profile, update), storage (logo upload, local disk), notifications outbox, Prisma service with tenant middleware, Prisma schema covering 16 models.
- React web: sign-in, three-step agency onboarding wizard, protected shell with sidebar, agency profile and logo pages, dashboard with sample data banner.
- Flutter mobile: Material 3 theme from INAIVO tokens, GoRouter with auth redirect, sign-in screen, four-tab home with sample-data placeholders.

Not yet implemented, in planned order:
- Backend: product and price approval, orders and invoice versions, stock and wallet ledgers, delivery reminders, Socket.IO gateway, FCM admin SDK integration.
- Web: orders, bills, deliveries, products, notifications screens; salesman workspace; customer workspace; invoice PDF rendering.
- Mobile: full salesman and customer screens; FCM registration and deep links.
- Shared: contract tests, tenant-isolation security tests, Playwright and Flutter integration tests.
- Ops: Docker Compose for the whole app, GitHub Actions workflow, production host.


## 0.9 Version 1.5 decisions (owner-confirmed; supersede the backend parts of 0.6 G and 0.7)

- **Backend is FastAPI + Python.** NestJS, Prisma and Express are not used. Stack: FastAPI, SQLAlchemy 2.x, Alembic, Pydantic v2, PostgreSQL, JWT access + rotating refresh tokens, Argon2id, REST + OpenAPI, pytest + HTTPX.
- **Frontends:** Flutter (mobile, Riverpod, GoRouter, Dio, Flutter Secure Storage, FCM) and React + TypeScript + Vite (web, TanStack Query, Zustand, React Hook Form, Zod). Expo is not used.
- **Notifications:** transactional outbox, in-app history authoritative, FCM best effort, authenticated WebSocket for live updates.
- **Background jobs:** outbox polling worker (`FOR UPDATE SKIP LOCKED`) instead of Celery for the pilot; Celery may be added for scheduled reminders.
- **Tenant isolation:** API scoping plus PostgreSQL row-level security with a restricted runtime role.
- **Onboarding:** no default accounts. First-run registration is open only while no agency exists; a Platform Admin adds later agencies.
- **Money and quantity:** unchanged (v1.3 section 0.6 A and B); implemented in Python and TypeScript against shared vectors in `packages/domain/vectors.json`.
- **Deployment:** Render is the preferred first host; its pricing and limits are not yet verified. Nothing is deployed.
- **OpenAI API:** optional future reporting aid only; never in billing, stock or pricing paths.

### Implementation state at v1.5
See `docs/IMPLEMENTATION_STATUS.md`. Backend foundation and core workflows (auth, tenancy, onboarding, products and approval, stock inward, orders, returns and wallet, shop stock, notifications, audit) are implemented and tested. Invoices, delivery, collections, settlement, payouts, pre-booking, reports and most screens are not.


## 0.10 Version 1.6 decisions (owner-confirmed; supersede every earlier statement about tenants, agencies and roles)

- **Single agency.** The application belongs exclusively to SRS Agency (Sri Amma Agency). Removed from core: Platform Admin, Agency Admin as a role, agency registration, multiple agencies, tenant ids and switching, tenant isolation, subscriptions. The agency profile is one configurable row (`agency_profile.id = 1`), edited by the Admin; the logo is uploaded through the app.
- **Exactly four roles:** `ADMIN`, `OFFICE_STAFF`, `SALESMAN`, `CUSTOMER`.
- **Database:** Supabase PostgreSQL. 63 tables (60 specified + `device_tokens`, `notification_deliveries`, `status_transitions`), UUID keys, `timestamptz`, `numeric` money, `bigint` piece quantities, append-only stock and wallet ledgers with transactionally maintained, reconcilable projections, immutable acknowledged invoice versions, effective-dated approved prices, approval workflows as database functions, row-level security for a restricted runtime role. See `docs/DATABASE.md`.
- **Storage:** Supabase Storage, six private buckets (`agency-assets`, `product-images`, `invoice-pdfs`, `return-evidence`, `user-avatars`, `announcement-assets`), signed URLs issued by FastAPI only, metadata in `file_assets`.
- **Authentication:** FastAPI (Argon2id, short-lived JWT, rotating refresh tokens with reuse detection); not Supabase Auth. Login by phone or email.
- **Secrets:** the Supabase service-role key and database passwords live only in the backend environment.
- **Packaging, pricing and money rules** unchanged (v1.3 section 0.6 A and B), now with `Decimal`/`numeric`.
- **Supabase state (13 Nov 2026):** the owner confirmed project `kkelgkxcabujmqmqhxta` (INAIVO organization, Seoul). Migrations 0001-0005 are applied and verified live (63 tables, 159 RLS policies, six private buckets, no business data). Not yet verified: FastAPI connectivity (needs the owner's local credentials). 0005 was added to close a function-privilege gap found by the live security check.
- **Open decisions** are listed in `docs/DATABASE.md`.
- **Hardening in progress (13 Nov 2026):** migration 0006 (fixed `search_path` on the 21 table-reading functions; five inlinable RLS helpers deliberately unpinned for performance) is prepared and dry-run on the live schema but **awaits the owner's approval**; an optional revoke of Supabase's `rls_auto_enable()` execute grant is provided. The runtime and owner database connections are strictly separated in code. The extended `check-connection --full` command is the owner's proof of FastAPI-to-Supabase connectivity (not yet run).
