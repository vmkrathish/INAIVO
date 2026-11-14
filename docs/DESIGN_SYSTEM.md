# INAIVO

Trade Smarter. Grow Together.

INAIVO is distribution, billing and stock software for an agency, its office, its salesmen and the shops it supplies. This system gives all of those screens one visual language. It was established on 12 November 2026 for the SRS Agency pilot; no application screen has been built with it yet.

## Two identities, kept apart

- **INAIVO** is the product. Its name, tagline and logo come from one global setting and appear on sign-in, in navigation and in the footer of documents.
- **The agency** is the business. Its legal name, logo, GSTIN, address and invoice settings are data entered at onboarding and loaded from the agency profile. No component contains an agency name or an agency logo. An agency that has not uploaded a logo is shown by its name in type; there is no stand-in image.

## Colour

The palette is taken from the logo's deep green, set on warm paper with charcoal ink.

- `paper` is the page; `surface` holds tables, forms and dialogs; `sunk` holds table headers and the sidebar.
- `ink` for text, `ink-muted` for secondary text.
- `forest` is the single action colour: primary buttons, links, selected navigation.
- `leaf`, the logo's bright green, stays inside the logo.
- No gradients, no purple, pink or neon.

Status is never colour alone. Every state has a word and a shape:

| Meaning | Text | Ground | Shape |
|---|---|---|---|
| Done: approved, delivered, paid, acknowledged | `forest` | `forest-tint` | filled disc |
| Waiting: pending approval, awaiting acknowledgement | `amber` | `amber-tint` | ring |
| Problem: rejected, failed, overdue, shortage | `brick` | `brick-tint` | filled square |
| Information: in transit, pre-booked, revised | `slate` | `slate-tint` | half disc |

Because the brand colour and "done" are the same green, a primary button never sits inside a status chip, and chips are never clickable.

## Type

One family: **Anek Latin**, with **Anek Tamil** for Tamil text. Both are by Ek Type, under the SIL Open Font License 1.1 (free for commercial use; the licence text is in `fonts/OFL.txt`). They were chosen because they are drawn as one family across Latin and Tamil, include the rupee sign and tabular figures (both checked in the font files), and have a width axis.

- Weights used: 400, 500, 600. Nothing lighter, nothing heavier.
- Headings use `text-display`, `text-title`, `text-heading`. One `text-title` per screen.
- The web console uses `text-dense` in tables; mobile uses `text-body`.
- Money and quantities use `text-figure` with tabular figures, right-aligned in tables.
- Labels are sentence case. No all-caps.

## Space, shape, depth

- Spacing steps: `space-1` to `space-12`. Web page margin `space-6`; mobile margin `space-4`; touch targets at least `space-12` high.
- Corners are small: `radius-sm` for chips, `radius-md` for controls, `radius-lg` for dialogs and sheets.
- Structure comes from `line` rules and the `sunk` ground, not from boxes around everything. Only overlays use `shadow-overlay`.

## Quantity and money

- A quantity is always whole pieces, shown as cases and loose pieces by the product's own case capacity: "2 cases 1 piece".
- Entry offers only the units the product has configured: case, half case, quarter case, piece.
- An amount is the full-case price × pieces ÷ pieces per case, rounded half up to the paisa. Format: ₹1,84,500.00.

## Words

- Name things as the shop and the office do: bill, godown, route, collection.
- Buttons say what happens: "Approve stock", "Send revised bill", "Record payment". The confirmation uses the same verb: "Stock approved".
- Errors say what happened and what to do: "Only 14 pieces available. Reduce the quantity or pre-book."
- Sample data is always marked "Sample data".

## Icons

Lucide (ISC licence), 20px, 1.5px stroke, in `ink-muted` or the colour of the text beside them. Not yet bundled.

## Layout

| Width | Web console | Mobile app |
|---|---|---|
| Under 600px | Drawer navigation, stacked rows | One column, bottom bar |
| 600–1023px | Icon sidebar, tables scroll in their own container | Two-column catalogue |
| 1024px and up | Full sidebar, list beside detail | — |

## Not yet in this system

A dark theme, a vector logo, the icon files, and components for dialogs, toasts, tabs, date pickers and the invoice body.
