# React / Flutter parity checklist

"Tested" = automated test **and** looked at in a browser. Anything weaker is stated in Notes.

| Feature | React | Flutter | Notes |
|---|---|---|---|
| Branding (logo, name, tagline lockup) | Done, tested | Done, tested | |
| Branded splash | Done, tested | Done, tested | Flutter splash seen live; React splash is covered by the offline-session browser test |
| Loading animation (BrandLoader / PageLoader) | Done, tested | Done, tested | Reduced motion: React CSS, Flutter `disableAnimations`; unit-tested in Flutter only |
| Sign-in redesign (desktop / tablet / phone) | Done, tested | Done, tested | Flutter checked at one width in Chrome |
| Show/hide password | Done, tested | Done, tested | |
| Request Password Reset (public form, generic answer) + reset-code screen | Done, tested | Done, tested | Admin approves, then the person enters a one-time code and chooses their own password |
| Admin: Password Reset Requests (badge, list, approve / reject with confirmation) | Done, tested | Done, tested | Administrators only |
| Form validation | Done, tested | Done, tested | Same rules |
| Network error handling + Retry | Done, tested | Done, tested | Offline sign-in simulated in React; Flutter via unit test and live wrong-password/timeouts |
| Session check | Done, tested | Done, partly tested | Flutter: offline and signed-out paths unit-tested; restore of a real saved session + token refresh **not yet exercised live** (needs a real sign-in) |
| Navigation transitions | Done | Done | Implemented in both; not verified frame by frame |
| Dashboard / catalogue / users / agency use branded loader | Done | n/a | Flutter app is still the salesman placeholder; no matching APIs consumed there yet |
| Inventory, orders, invoices, deliveries, payments, returns | No backend | No backend | Not built; not faked |

Known gap: Flutter does not yet handle `PASSWORD_CHANGE_REQUIRED`; it signs the user out with a message to change the password in the web app.
