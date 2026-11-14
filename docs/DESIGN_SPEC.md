# INAIVO design spec (React + Flutter)

Both apps follow the same values. React: `apps/web/src/styles.css`. Flutter: `apps/mobile/lib/design/tokens.g.dart`, `brand.dart`, `theme.dart`.

| Area | Value |
|---|---|
| Brand | INAIVO; tagline "Trade Smarter. Grow Together."; real logo only (`inaivo-logo-*.png`) |
| Forest | `#0B6812` primary; `#0A2A15` splash / brand panel; lime `#8CC63F` accent on dark only |
| Surfaces | page `#F6F4EE`, card white, 1px line border, radius 14 (auth card), 8-10 (controls) |
| Type | Anek Latin; auth title 24/650; wordmark 34 (panel) / 24 (phone), letter-spacing .16em; tagline 15.5 under the wordmark |
| Inputs | 42-48 px high, label above, error text under field, eye toggle inside the password field |
| Buttons | primary forest; Google button white, `#DADCE0` border, official four-colour G |
| Errors | brick text on brick tint; network errors show the exact message + Retry |
| Loader | logo with a 1.4 s travelling ring (track + arc), pop-in 400 ms; delayed 120 ms to avoid flashes; "taking longer" text after 12 s |
| Splash | dark forest, logo, wordmark, tagline, short message; minimum 450 ms; once per app start |
| Motion | fast 150 ms, base 240 ms, easing cubic-bezier(.2,.7,.2,1); route change = fade + 1.5% rise; all off under reduced motion |
| Network message | "Unable to connect to the INAIVO server. Please check your connection and try again." |

Rules: a temporary network failure never clears a saved session; only the server answering "invalid" does. Passwords are never logged or stored in state after submit.
