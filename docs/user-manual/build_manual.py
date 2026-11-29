#!/usr/bin/env python3
"""Generates INAIVO_User_Manual.html (the editable source) from the text below. Render to PDF with:  node render_pdf.mjs
Screenshots in img/ were captured from the real INAIVO web and Flutter apps running against a scratch database with fictional demo data."""
import html

GREEN, DEEP, IVORY, INK = "#0f6b14", "#0d3b17", "#f4f2ec", "#1d2a20"


def fig(img, box, marks=(), cap="", w=None, src=(1000, 593)):
    """A cropped screenshot with numbered markers. box = (x0, x1, y0, y1) in source pixels of a src-size preview; marks = [(x, y, n)]."""
    x0, x1, y0, y1 = box
    W, H = x1 - x0, y1 - y0
    st = f"width:{W and src[0] / W * 100:.3f}%;left:{-x0 / W * 100:.3f}%;top:{-y0 / H * 100:.3f}%"
    ms = "".join(f'<i class="m" style="left:{(x - x0) / W * 100:.2f}%;top:{(y - y0) / H * 100:.2f}%">{n}</i>' for x, y, n in marks)
    style = f' style="width:{w}"' if w else ""
    return (f'<figure{style}><div class="shot" style="padding-bottom:{H / W * 100:.2f}%"><img src="img/{img}" style="position:absolute;{st}">{ms}</div>'
            f'<figcaption>{cap}</figcaption></figure>')


def steps(items):
    return "<ol>" + "".join(f"<li>{i}</li>" for i in items) + "</ol>"


def flow(boxes, cls=""):
    out = []
    for i, b in enumerate(boxes):
        out.append(f'<div class="fb {b[1] if len(b) > 1 else ""}">{b[0]}</div>')
        if i < len(boxes) - 1:
            out.append('<div class="ar">&#10140;</div>')
    return f'<div class="flow {cls}">' + "".join(out) + "</div>"


CSS = f"""
@page {{ size: A4; margin: 0 }}
* {{ box-sizing: border-box }}
html {{ -webkit-print-color-adjust: exact; print-color-adjust: exact }}
body {{ margin: 0; font: 8.3pt/1.36 "Helvetica Neue", Arial, sans-serif; color: {INK}; background: #fff }}
.page {{ width: 210mm; height: 297mm; padding: 9mm 11mm 13mm; position: relative; overflow: hidden; page-break-after: always; background: #fff }}
.page:last-child {{ page-break-after: auto }}
.band {{ background: linear-gradient(90deg,{DEEP},{GREEN}); color: #fff; border-radius: 6px; padding: 8px 12px; display: flex; align-items: center; gap: 10px; margin-bottom: 7px }}
.band img {{ width: 34px; height: 34px; border-radius: 7px; background: #fff }}
.band h1 {{ margin: 0; font-size: 16pt; letter-spacing: .02em }} .band p {{ margin: 1px 0 0; font-size: 8pt; opacity: .9 }}
.band .pg {{ margin-left: auto; text-align: right; font-size: 8pt; opacity: .95 }}
h2 {{ font-size: 10.6pt; margin: 7px 0 3px; color: {DEEP}; border-bottom: 1.5px solid {GREEN}; padding-bottom: 1.5px }}
h3 {{ font-size: 8.8pt; margin: 5px 0 2px; color: {GREEN} }}
p {{ margin: 2px 0 3px }}
ol, ul {{ margin: 2px 0 3px; padding-left: 15px }} li {{ margin: 0 0 1.5px }}
ol {{ list-style: none; counter-reset: s; padding-left: 0 }}
ol li {{ counter-increment: s; position: relative; padding-left: 17px }}
ol li::before {{ content: counter(s); position: absolute; left: 0; top: 1px; width: 12px; height: 12px; border-radius: 50%; background: {GREEN}; color: #fff; font-size: 7pt; font-weight: 700; text-align: center; line-height: 12px }}
.cols {{ display: flex; gap: 9px }} .cols > * {{ flex: 1; min-width: 0 }}
figure {{ margin: 0 0 4px }} figcaption {{ font-size: 6.8pt; color: #5b665e; margin-top: 1px; line-height: 1.25 }}
.shot {{ position: relative; width: 100%; overflow: hidden; border: 1px solid #c8cfc9; border-radius: 4px; background: {IVORY} }}
.m {{ position: absolute; transform: translate(-50%,-50%); width: 13px; height: 13px; border-radius: 50%; background: #d4380d; color: #fff; font: 700 7pt/13px Arial; text-align: center; font-style: normal; box-shadow: 0 0 0 1.5px #fff }}
table {{ border-collapse: collapse; width: 100%; font-size: 7.4pt; margin: 3px 0 4px }}
th {{ background: {DEEP}; color: #fff; text-align: left; padding: 2.5px 4px; font-weight: 600 }}
td {{ border: 1px solid #d4dad5; padding: 2.5px 4px; vertical-align: top }} tr:nth-child(even) td {{ background: #f7f8f5 }}
td.r {{ font-weight: 700; color: {DEEP}; white-space: nowrap; background: #eef4ec !important }}
.note {{ background: #fff6e0; border-left: 3px solid #d9a008; padding: 3px 6px; border-radius: 3px; margin: 3px 0; font-size: 7.8pt }}
.rule {{ background: #fdecea; border-left: 3px solid #c0392b; padding: 3px 6px; border-radius: 3px; margin: 3px 0; font-size: 7.8pt }}
.tip {{ background: #e9f3ea; border-left: 3px solid {GREEN}; padding: 3px 6px; border-radius: 3px; margin: 3px 0; font-size: 7.8pt }}
.flow {{ display: flex; align-items: stretch; gap: 3px; margin: 4px 0 5px }}
.fb {{ flex: 1; background: #e9f3ea; border: 1px solid #9cc79f; border-radius: 5px; padding: 3px 4px; text-align: center; font-size: 7.2pt; line-height: 1.25 }}
.fb.w {{ background: #fff6e0; border-color: #e3c36a }} .fb.x {{ background: #fdecea; border-color: #e1a39b }} .fb.d {{ background: {DEEP}; color: #fff; border-color: {DEEP} }}
.ar {{ align-self: center; color: {GREEN}; font-size: 9pt }}
.foot {{ position: absolute; left: 11mm; right: 11mm; bottom: 5mm; border-top: 1px solid #c8cfc9; padding-top: 2px; display: flex; justify-content: space-between; font-size: 6.8pt; color: #5b665e }}
b.k {{ color: {DEEP} }} code {{ background: #eef0ec; padding: 0 3px; border-radius: 2px; font-size: 7.6pt }}
"""


def page(n, title, sub, body):
    return (f'<section class="page"><div class="band"><img src="img/logo.png"><div><h1>{title}</h1><p>{sub}</p></div><div class="pg">INAIVO User Manual<br>Page {n} of 5</div></div>{body}'
            f'<div class="foot"><span>INAIVO &middot; Trade Smarter. Grow Together. &middot; User Manual v1.0 &middot; 16 Nov 2026</span>'
            f'<span>Screenshots use fictional demo data &middot; Page {n} of 5</span></div></section>')


# ----------------------------------------------------------------------------------------------------------------------------- PAGE 1
p1 = f"""
<div class="cols">
<div style="flex:1.9">
<h2>1. What INAIVO is</h2>
<p>INAIVO is the single system SRS Agency uses to run its distribution business: the approved product catalogue and prices, shop (customer) orders, godown stock, vehicle loading, salesman bill requests, invoices (PDF) and returns. It works on the <b>web</b> and in the <b>Android mobile app</b>, both using the same data. Every stock change is written to a ledger and follows an approval step &mdash; nothing is edited by hand.</p>
<h2>2. Opening INAIVO</h2>
<ul><li><b>Web:</b> open the web address your Admin gives you in Chrome, Edge or Safari. On a phone it adapts to the screen.</li>
<li><b>Mobile:</b> install the INAIVO Android app supplied by your Admin and open it. The login and all records are the same as on the web.</li>
</ul>
<h2>3. Signing in</h2>
{steps(["Type the <b>phone number or email</b> your Admin registered for you.", "Type your <b>password</b> (the eye icon shows or hides it).", "Press <b>Sign in</b>. You land on the dashboard made for your role.",
        "<b>Forgot password?</b> self-service reset is not switched on yet, so the screen tells you to ask your Admin. <b>Continue with Google</b> works only if your Admin has linked your account and Google sign-in is enabled."])}
<div class="note"><b>First sign-in:</b> a new account has a <b>temporary password</b>. INAIVO makes you choose your own new password (at least 6 characters &mdash; longer is better) before anything else. Change it any time from the user menu (top right) &rarr; Change password. Never share your password; the Admin will never ask for it.</div>
</div>
<div style="flex:1">
{fig("signin.jpg", (555, 865, 105, 440), [(835, 229, 1), (835, 292, 2), (835, 361, 3), (755, 323, 4)], "Web sign-in: 1 phone or email, 2 password, 3 Sign in, 4 Forgot password.", "100%")}
{fig("f-login.jpg", (0, 323, 190, 420), [(280, 283, 1), (280, 336, 2), (280, 398, 3), (180, 369, 4)], "Mobile sign-in: the same four steps.", "88%", (323, 700))}
</div></div>

<h2>4. Creating accounts and roles (Admin)</h2>
<div class="cols"><div>
<h3>Staff and salesmen &mdash; Admin only</h3>
{steps(["Open <b>Users</b> (or <b>Office Staff</b> / <b>Salesmen</b>) &rarr; <b>Create user</b>.", "Choose the <b>role</b>, enter name and phone (email optional). A strong <b>temporary password</b> is generated for you.", "For a salesman choose a specific route or <i>All routes</i>.", "<b>Save.</b> The temporary password is shown <b>once</b> &mdash; give it to the person privately (in person or by phone). It is never stored in readable form."])}
</div><div>
<h3>Customers (shops)</h3>
<ul><li><b>Admin or Office Staff:</b> <i>Customers &rarr; add</i>, with shop details and a temporary password, exactly as above.</li>
<li><b>Salesman:</b> cannot create accounts. He raises a <b>Customer request</b>; Office or Admin <b>approves</b> it (choosing the route) and INAIVO creates the account and shows the temporary password once, or <b>rejects</b> it with a reason.</li></ul>
<h3>Password reset, deactivation</h3>
<ul><li><b>Admin only:</b> open the user &rarr; <b>Reset password</b> &rarr; a new temporary password (must be changed at next sign-in).</li>
<li>Users are <b>deactivated, not deleted</b>, so history stays intact.</li></ul>
</div></div>

<h2>5. The four roles &mdash; what each can do</h2>
<table><tr><th style="width:11%">Role</th><th style="width:20%">View</th><th style="width:22%">Create</th><th style="width:17%">Edit</th><th style="width:20%">Approve</th><th style="width:10%">Delete</th></tr>
<tr><td class="r">Admin</td><td>Everything</td><td>Staff and customer accounts, vehicles, products, inwards, loads, adjustments, invoices, payments</td><td>Agency Profile (incl. logo, UPI), users, prices, orders</td><td><b>Stock inward, vehicle loads, adjustments, products, prices</b>; reviews requests; cancels issued invoices; resets passwords</td><td rowspan="4">No permanent deletion of business records. Things are <b>deactivated, cancelled or rejected</b>; history is kept.</td></tr>
<tr><td class="r">Office Staff</td><td>Catalogue, customers, stock, orders, invoices</td><td>Customers, product and price <i>proposals</i>, inwards, load requests, adjustments, invoices, payments</td><td>Orders (confirm, deliver), returns, own profile</td><td><b>Customer requests, bill requests, returns, daily-closing counts.</b> Cannot approve stock or prices &mdash; asks Admin</td></tr>
<tr><td class="r">Salesman</td><td>Products (no prices), his customers, <b>only his own vehicle's stock</b>, own requests</td><td>Customer requests, bill requests, daily-closing count</td><td>His own draft bill requests</td><td>Nothing. He can cancel his own request</td></tr>
<tr><td class="r">Customer</td><td>Approved prices, own orders, invoices, returns</td><td>Orders, return requests</td><td>&mdash;</td><td>Nothing. May cancel an order still &ldquo;Waiting for the agency&rdquo;</td></tr></table>
"""

# ----------------------------------------------------------------------------------------------------------------------------- PAGE 2
p2 = f"""
<div class="cols">
<div style="flex:1.45">
<h2>1. Customer: view products and place an order</h2>
{steps(["Sign in and open <b>Shop</b>. Prices shown are the agency's approved prices.", "Use <b>Search</b> to find a product.", "Pick the <b>unit</b> (case or a smaller pack, each with its price).", "Enter the <b>quantity</b>.", "Press <b>Add</b> for each product. Optionally write a note.", "Press <b>Place order</b>."])}
<p><b>Result:</b> the order appears under <i>Orders</i> as <b>Waiting for the agency</b>. No stock is kept yet, and you pay only after delivery, as agreed with the agency. Cancel only while it is waiting; after confirmation contact the agency. For a delivered order use <b>Request a return</b>. Invoices are under <i>Invoices</i>.</p>
</div>
<div style="flex:1">{fig("shop.jpg", (230, 985, 60, 480), [(262, 232, 2), (440, 296, 3), (544, 296, 4), (610, 298, 5), (710, 438, 6)], "Customer Shop (web). Numbers match the steps.", "100%")}</div>
</div>

<h2>2. Salesman: customers and bill requests</h2>
<div class="cols"><div style="flex:1.2">
{steps(["Open <b>Customers</b> to see the shops on your route (view only).", "Dashboard &rarr; <b>New bill request</b>: choose the shop, then add products and quantities <b>from your own vehicle stock</b>.", "<b>Save draft</b> (private to you) or <b>Save and send</b> to the office. Status becomes <b>Waiting for review</b>.", "The office approves or rejects (with a reason). If rejected, correct it and send again.", "When the office presses <b>Bill and deduct stock</b>, the status becomes <b>Billed</b> and the stock leaves your vehicle.", "New shop or a shop's location? Use <b>Customer Requests &rarr; New</b>."])}
<div class="rule"><b>No stock moves</b> while a bill request is a draft, waiting or approved &mdash; only when the office bills it, once.</div>
</div><div>{fig("sales-dashboard.jpg", (230, 985, 60, 365), [(690, 104, 2), (418, 330, 3)], "Salesman dashboard (web): 2 New bill request, 3 status of each request.", "100%")}</div></div>

<h2>3. Office Staff and Admin: review and process</h2>
<div class="cols"><div style="flex:1.2">
{steps(["The <b>dashboard</b> shows what is waiting: bill requests, customer requests, stock inwards.", "<b>Orders:</b> open a <i>Waiting for the agency</i> order &rarr; <b>Confirm and keep stock</b>. This <b>reserves</b> goods in the godown (it fails if stock is not enough) &mdash; the goods are still in the godown.", "Deliver: <b>Record delivery</b> &mdash; choose the godown or a vehicle as source and the quantities delivered. Stock leaves <b>only now</b>. Then <b>Create invoice</b>.", "<b>Bill requests:</b> open &rarr; <b>Approve</b> or <b>Reject</b> &rarr; for approved ones press <b>Bill and deduct stock</b>.", "<b>Customer requests:</b> approve (new shop account created, temporary password shown once) or reject with a reason."])}
</div><div>{fig("office-dashboard.jpg", (230, 985, 60, 365), [(240, 190, 1), (700, 104, 2)], "Office dashboard (web): 1 queues to review, 2 shortcuts.", "100%")}</div></div>

<h3>How an order progresses (customer orders)</h3>
{flow([("Waiting for the agency<br>customer placed it", "w"), ("Confirmed<br>stock reserved", ""), ("Invoiced<br>(optional order)", ""), ("Partly delivered<br>some lines sent", ""), ("Delivered<br>stock left godown", "d")])}
<p style="font-size:7.4pt;margin-top:-2px">An order can end as <b>Cancelled</b> (customer while waiting; office with a reason before delivery) or <b>Rejected</b>. <b>Never assume delivery</b> until the status says <i>Delivered</i> or <i>Partly delivered</i>.</p>
<h3>Salesman bill request</h3>
{flow([("Draft<br>only you see it", "w"), ("Waiting for review", "w"), ("Approved<br>ready to bill", ""), ("Billed<br>stock deducted", "d")])}

<h2>4. Order, reservation, bill request, invoice &mdash; the difference</h2>
<table><tr><th style="width:15%">Term</th><th style="width:45%">What it is</th><th>Moves stock?</th></tr>
<tr><td class="r">Order</td><td>A customer's request to buy (&ldquo;ORD-&hellip;&rdquo;). Billing a salesman request also records a delivered sale order (&ldquo;SAL-&hellip;&rdquo;).</td><td>Only when delivery is recorded</td></tr>
<tr><td class="r">Reservation</td><td>Godown stock kept aside for a <i>confirmed</i> order so nobody else can promise it.</td><td>No &mdash; goods stay in the godown until delivery</td></tr>
<tr><td class="r">Bill request</td><td>A salesman's request, from his vehicle stock, to sell to one of his shops. The office checks it.</td><td>No &mdash; only when the office bills it</td></tr>
<tr><td class="r">Invoice</td><td>The numbered bill document (PDF) for an order or a manual sale. Issuing it freezes it.</td><td>No &mdash; invoices never change stock</td></tr></table>
"""

# ----------------------------------------------------------------------------------------------------------------------------- PAGE 3
p3 = f"""
{flow([("Company / supplier", ""), ("Stock Inward<br>Office or Admin enters", "w"), ("Admin approves", "w"), ("Godown stock<br>increases", "d")])}
<div class="cols"><div style="flex:1.25">
<h2>1. Entering goods from a supplier (Office or Admin)</h2>
{steps(["Open <b>Stock Inward</b> &rarr; <b>New stock inward</b>.", "Pick the <b>Supplier</b> (optional list) and type the <b>Supplier invoice number</b> shown on the supplier's bill.", "<b>Web only:</b> press <b>Attach document</b> to add the supplier's invoice as a PDF (optional).", "Choose each <b>Product</b>, then enter <b>Cases</b>, <b>Loose pieces</b> and the <b>Cost per piece (&#8377;)</b>. Use <b>Add another product</b> for more lines.", "Add optional <b>Notes</b> and press <b>Submit</b>. INAIVO creates the reference (GRN-&hellip;) itself. Status: <b>Pending approval</b>."])}
<div class="rule"><b>Stock does not increase yet.</b> A pending inward is not available stock: it cannot be reserved, loaded or sold. Goods count only after the approval below, so the books never promise goods nobody has verified.</div>
</div><div>{fig("new-inward.jpg", (308, 901, 90, 520), [(602, 222, 2), (450, 293, 3), (866, 362, 4), (462, 488, 4)], "New stock inward form (Office). Numbers match the steps.", "100%")}</div></div>

<div class="cols"><div>
<h2>2. Approval (Admin)</h2>
{steps(["Open <b>Stock Inward</b> &rarr; tab <b>Waiting</b> and open the GRN.", "Check supplier, invoice number, products and <b>quantities against the goods and the paper bill</b>.", "Press <b>Approve and add to stock</b> &mdash; the godown increases once, and a record is written to the stock ledger. Or press <b>Reject</b> and give a reason; nothing is added.", "An inward can be decided <b>only once</b>. A wrong approved inward is fixed with a <i>Correction</i> adjustment (page 4), never by editing."])}
<p>Office Staff can enter and watch an inward but <b>cannot approve it</b>; ask the Admin.</p>
</div><div>{fig("inward-detail.jpg", (308, 901, 88, 412), [(742, 367, 3), (870, 307, 2)], "Inward detail (Admin): 2 check quantities, 3 Approve and add to stock (or Reject).", "100%")}</div></div>

<h2>3. Viewing stock &mdash; category-wise, product-wise, movements and reports</h2>
<div class="cols"><div style="flex:1.3">
{steps(["<b>Godown Stock:</b> every product with cases, loose pieces and total pieces. Use the <b>category tabs</b> (All categories, Soft Drinks, &hellip;) to see one category, the <b>status tabs</b> (All, In stock, Low, Out of stock), or <b>Search</b> by name, code or brand. Open a product for its detail.", "<b>Stock Movements:</b> the ledger &mdash; every addition and removal with type, date and who did it; filter by type or date.", "<b>Stock Reports:</b> totals by product and by salesman/vehicle for a date range; Admin also sees a ledger check.", "On mobile the same screens are under the menu (&#9776;): Godown Stock, Stock Inward, Vehicles &amp; Loading, Stock Movements, Damage &amp; Adjustments, Stock Reports."])}
<h3>Units matter</h3>
<p>Quantities are always <b>cases + loose pieces</b>. The pieces in one case are set per product: for a product with 24 pieces per case, <b>60 cases = 1,440 pieces</b>. Entering 6 when you meant 60, or pieces in the cases box, changes the books for everyone. <b>Check the unit and quantity on screen before you submit.</b> On invoices a quantity prints as cases.pieces, for example <code>02.06</code> = 2 cases and 6 pieces.</p>
</div><div>{fig("godown.jpg", (240, 985, 170, 500), [(262, 316, 1), (262, 360, 2), (262, 272, 3)], "Godown Stock (web): 1 category tabs, 2 status tabs, 3 search. Same filters on mobile.", "100%")}
{fig("f-godown.jpg", (0, 323, 150, 300), [(20, 207, 1), (20, 207, 2), (20, 165, 3)], "Godown Stock on mobile.", "52%", (323, 700))}</div></div>
"""

# ----------------------------------------------------------------------------------------------------------------------------- PAGE 4
p4 = f"""
{flow([("Godown", "d"), ("Load request<br>Office or Admin", "w"), ("Admin approves", "w"), ("Vehicle<br>(salesman's stock)", "d"), ("Bill request &rarr; Office bills", "w"), ("Customer", "")])}
<div class="cols"><div style="flex:1.25">
<h2>1. Vehicles and salesmen (Admin)</h2>
{steps(["Open <b>Vehicles &amp; Loading</b> &rarr; <b>Add vehicle</b>: vehicle name and registration number.", "On the vehicle row press <b>Change salesman</b>, pick the salesman and <b>Assign</b> (or <b>Remove salesman</b>). A vehicle is a mobile godown with its own stock. A load button appears only when a salesman is assigned."])}
<h2>2. Loading stock onto a vehicle</h2>
{steps(["Office or Admin: on the vehicle press <b>Load</b>, choose products and quantities (cases/loose) from the godown and submit. This creates a <b>loading request</b> (VL-&hellip;) with status <b>Pending approval</b>.", "<b>Admin approves</b> it under <i>Loading requests &rarr; Waiting</i>: stock moves from the godown to the vehicle in the ledger. If rejected, nothing moves.", "<b>Unload</b> works the same way in reverse, returning stock from the vehicle to the godown."])}
</div><div>{fig("assign.jpg", (400, 810, 150, 320), [(790, 215, 1), (792, 266, 2), (556, 266, 3)], "Assigning a salesman to a vehicle (Admin): 1 choose, 2 Assign, 3 Remove.", "88%")}
{fig("loads.jpg", (230, 985, 225, 350), [(328, 306, 1), (868, 322, 2)], "Loading requests (Admin): 1 open the request, 2 pending approval.", "100%")}</div></div>

<div class="cols"><div style="flex:1.25">
<h2>3. What the salesman sees and does</h2>
<ul><li><b>My Stock</b> shows only his own vehicle: quantity, reserved and available for each product (mobile: <i>My stock</i>).</li>
<li>He does <b>not</b> post sales, returns or adjustments himself. To sell he raises a <b>bill request</b> (page 2); the office checks and bills it, and <b>only then</b> the stock balance of his vehicle goes down, once.</li>
<li>Damage, shortage, a customer's return or any stock difference: <b>tell the office</b>; they record it through the approved workflow below.</li></ul>
<h2>4. Damage, shortage, corrections and returns</h2>
{steps(["Office or Admin: <b>Damage &amp; Adjustments &rarr; New</b>. Choose the <b>location</b> (godown or a vehicle), the <b>product</b>, the <b>type</b> (Damage, Shortage, Correction add, Correction remove), the quantity and a required <b>reason</b>. It becomes <b>Pending</b>.", "<b>Admin approves or rejects.</b> Only approval changes the stock, and it is written to the ledger.", "<b>Returns:</b> a customer requests a return for a delivered order (<i>Returns</i>). Office reviews each item: put it back in stock at a chosen location, mark it damaged (Admin only), or reject. Stock changes only when the return is resolved."])}
</div><div>{fig("f-mystock.jpg", (0, 323, 150, 560), [(26, 178, 1), (294, 441, 2)], "My stock on the salesman's phone: 1 own vehicle, 2 quantity per product.", "68%", (323, 700))}</div></div>

<h2>5. Reconciling the vehicle at the end of the day (Daily Closing)</h2>
<div class="cols"><div>
{steps(["<b>Salesman:</b> <i>Daily Closing &rarr; Count your vehicle</i>. Physically count <b>every product</b> on the vehicle and type the real quantity. You do not see the expected figure. Press <b>Submit count</b> (one count per vehicle per day).", "<b>Office or Admin:</b> open the closing and compare <i>Books say</i> with <i>Counted</i>. Press <b>Accept count</b>, or send it back with a reason.", "Accepting does <b>not</b> change stock by itself. Each difference becomes a <b>pending adjustment</b>; only the <b>Admin</b> can approve it, and that approval alone writes to the ledger."])}
</div><div>
<div class="rule"><b>Stock rules.</b> (1) Every stock movement goes through its approved workflow: inward &rarr; Admin approval, load/unload &rarr; Admin approval, sale &rarr; Office billing, difference &rarr; adjustment &rarr; Admin approval. (2) <b>Never</b> try to change a balance by any other route. (3) Mistakes are corrected with a new, approved adjustment &mdash; the old record is never erased.</div>

</div></div>
<h2>6. Who enters, who approves &mdash; stock effect at a glance</h2>
<table><tr><th style="width:24%">Movement</th><th style="width:19%">Entered by</th><th style="width:19%">Decided by</th><th>When stock changes</th></tr>
<tr><td class="r">Supplier &rarr; Godown</td><td>Office / Admin (Stock Inward)</td><td>Admin</td><td>On approval: godown increases</td></tr>
<tr><td class="r">Godown &rarr; Vehicle</td><td>Office / Admin (Load)</td><td>Admin</td><td>On approval: godown decreases, vehicle increases (Unload = reverse)</td></tr>
<tr><td class="r">Vehicle &rarr; Customer</td><td>Salesman (Bill request)</td><td>Office / Admin approve, then bill</td><td>On &ldquo;Bill and deduct stock&rdquo;: vehicle decreases, once. (A customer order leaves the godown on &ldquo;Record delivery&rdquo;.)</td></tr>
<tr><td class="r">Damage, shortage, correction</td><td>Office / Admin</td><td>Admin</td><td>On approval only (closing differences become adjustments)</td></tr></table>
"""

# ----------------------------------------------------------------------------------------------------------------------------- PAGE 5
p5 = f"""
<div class="cols"><div style="flex:1.35">
<h2>1. Agency Profile and invoices</h2>
<ul><li><b>Agency Profile</b> (menu &rarr; Administration): <b>Admin</b> edits the agency name, proprietor, GSTIN, phone, email, address, <b>logo</b> (PNG, JPEG or WebP, up to 2 MB), invoice prefix and the <b>UPI ID and payee name</b> used for the QR code. Office, Salesman and Customer see it <b>read-only</b>.</li>
<li>Every invoice takes its agency details only from this saved profile. <b>No logo saved = the logo area is left blank.</b> Details you have not filled in are left out; nothing is invented.</li></ul>
<h3>Invoice workflow (Office or Admin)</h3>
{steps(["Create a <b>draft</b>: from an order (<i>Create invoice</i>) or <i>Invoices &rarr; New invoice</i> (manual). A draft is only a preview: <b>no number, not a tax invoice</b>. Drafts can be edited or discarded.", "Check the lines and press <b>Issue invoice</b>. It gets its number (prefix + date + running count, e.g. <code>SRS-16-11-2026-001</code>) and is <b>frozen</b>; issuing never changes stock.", "<b>Print</b>, <b>Download PDF</b> or <b>Open PDF</b>: the PDF is generated on request and all three give the same A4 page (logo, UPI QR, buyer, items, totals, signatures, declaration). PDFs are not stored anywhere.", "<b>Record payment</b> (cash, UPI, bank transfer or other, part or full). Status: Issued &rarr; Partly paid &rarr; Paid. <b>Share</b> creates a link you can copy or send by WhatsApp.", "<b>Cancel</b> an issued invoice: Admin only, with a reason, and not if payments exist. It stays on record and can be re-issued as a new draft."])}
</div>
<div>{fig("invoice-detail.jpg", (230, 985, 60, 262), [(413, 148, 3), (510, 148, 3), (618, 148, 3), (705, 148, 4), (793, 148, 5)], "Issued invoice (web): 3 Print, Download PDF, Open PDF, 4 Share, 5 Cancel (Admin only).", "100%")}
{fig("invoice-pdf.jpg", (0, 745, 0, 560), [], "The generated invoice PDF (A4). Longer invoices continue on further pages.", "64%", (745, 1053))}
{fig("agency.jpg", (230, 720, 60, 330), [(462, 250, 1), (697, 314, 2)], "Agency Profile (Admin edits, others read-only): 1 agency name, 2 GSTIN. Logo and UPI are on the same page.", "100%")}</div></div>

<div class="cols"><div>
<h2>2. Other approvals and requests</h2>
<ul><li><b>Products and prices:</b> Office proposes or edits; <b>Admin</b> approves under <i>Approvals</i>. Customers see only approved prices.</li>
<li><b>Customer requests</b> (new shop / shop location) and <b>bill requests</b>: Office or Admin review (page 2).</li>
<li><b>Returns</b> and <b>Daily Closing</b>: Office or Admin review (page 4).</li>
<li><b>Restricted action?</b> If a button is missing or the app says &ldquo;not available for your role&rdquo;, you do not have that permission. Ask the Admin to do it or approve it.</li>
<li><b>Salesmen cannot:</b> see the product price list, create users or products, post stock, approve anything. <b>Customers cannot:</b> see other shops, stock levels or any staff screen.</li>
<li><i>Deliveries, Payments</i> and <i>Settings</i> are marked <b>Soon</b>: not available yet. Payments are recorded on each invoice.</li></ul>
<h2>3. Troubleshooting</h2>
<table><tr><th style="width:24%">Problem</th><th>What to do</th></tr>
<tr><td>Login fails</td><td>Check phone/email and password; passwords are case-sensitive. After several wrong tries wait a little. Forgot it? Ask the Admin for a reset.</td></tr>
<tr><td>Stock looks missing</td><td>Check the inward is <b>approved</b> (not pending), the load was approved, and the unit (cases vs pieces). Look in Stock Movements.</td></tr>
<tr><td>Still &ldquo;pending&rdquo;</td><td>It is waiting for an Admin or Office decision. Do not enter it again &mdash; ask the approver.</td></tr>
<tr><td>Product not shown</td><td>Only <b>approved</b> products with an approved price are sold; ask Office to propose it and Admin to approve.</td></tr>
<tr><td>Connection error</td><td>Check internet; the server may need up to a minute to wake up. Use <b>Try again</b>. Do not press submit repeatedly &mdash; check the list first.</td></tr></table>
</div><div>
<h2>4. Important rules</h2>
<div class="rule"><ul style="margin:0">
<li><b>Never share passwords</b>; sign out on shared devices.</li>
<li><b>Never create duplicate transactions.</b> If a screen is slow, check the list before submitting again.</li>
<li><b>Always verify quantities and units</b> before submitting.</li>
<li><b>Never bypass approvals</b> or ask someone to change stock another way.</li>
<li><b>A draft invoice is not an issued invoice.</b> Only a numbered, issued invoice counts.</li>
<li><b>Do not assume delivery</b> until the order status confirms it.</li>
<li>Every stock movement must follow the approved workflow.</li></ul></div>
<h2>5. Data accuracy, security and support</h2>
<ul><li>Enter data once, correctly, and in the right place; INAIVO keeps a record of who did what and when.</li>
<li>Use only your own account. Report a lost phone or a suspected password leak to the Admin at once so the account can be reset.</li>
<li>Customer details are for agency work only.</li>
<li><b>Support:</b> contact your agency's <b>Admin</b> for passwords, permissions, approvals and any problem you cannot solve with this guide.</li></ul>
</div></div>
"""

pages = [
    page(1, "INAIVO User Manual", "Distribution &middot; Retail &middot; Billing &mdash; Web and Mobile &middot; Admin, Office Staff, Salesman, Customer", p1),
    page(2, "Customers, Orders and Sales", "Orders &middot; reservations &middot; bill requests &middot; invoices &mdash; who does what", p2),
    page(3, "Godown Stock and Stock Inward", "Company / Supplier &rarr; Godown", p3),
    page(4, "Vehicles, Salesmen and Delivery", "Godown &rarr; Vehicle &rarr; Salesman &rarr; Customer", p4),
    page(5, "Administration, Invoices, Rules and Help", "Agency Profile &middot; invoices &middot; approvals &middot; troubleshooting", p5),
]
doc = f'<!doctype html><html lang="en"><head><meta charset="utf-8"><title>INAIVO User Manual</title><style>{CSS}</style></head><body>{"".join(pages)}</body></html>'
open("INAIVO_User_Manual.html", "w", encoding="utf-8").write(doc)
print("written", len(doc))
