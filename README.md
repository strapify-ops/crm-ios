# Strapify CRM for iPhone

A native shell around https://crm.strapify.com.au. Everything on screen is the live web CRM, so
**a CRM deploy updates the app with no new build**. The app adds what a web page cannot do on iOS.

| File (App/) | What it does |
| --- | --- |
| `CRMApp.swift` | Start, notifications, links (`strapifycrm://open?c=<ticket>`), icon shortcuts, light or dark like the page |
| `WebController.swift` | The main screen: the page, coming back after no connection or an update, tickets opened in place |
| `Browser.swift` | Shared by the main screen and sheets: which links stay in the app, questions, camera, screen edges, the keyboard |
| `PageSheet.swift` | Our own pages that open "in a new tab" (packing slips, labels made in the page): a sheet with Done and Print |
| `Files.swift` | Photos, PDFs and other files in iOS's own viewer, printing, an email as PDF |
| `Bridge.swift` | What the page can ask of the phone (`window.crmApp`, vibrate, print, the number on the icon) |
| `TicketActions.swift` | Mark resolved / Snooze 1 hour / Open under a ticket's notification. Nothing here can write to a customer |
| `AppLock.swift` | Optional Face ID or Touch ID lock, switched on in the CRM's Settings, per phone |
| `Cover.swift` | Loading, no connection, "The CRM is being updated" |

`StoreLogo/` puts the store's logo on a notification. The server side is `app/apns.py`, `app/realtime/emit.py`,
`app/static/native-bridge.js` and `app/templates/settings.html` in the CRM.

Kept for good reasons:
- The CRM page has no file viewer of its own, on purpose (see `renderAttachment` in dashboard.js). The app has one.
- The inbox fills the whole screen (`viewport-fit=cover`) and keeps clear of the clock itself; `Browser.fit` does that for
  every other page. iOS adding its own margins gave double gaps (`contentInsetAdjustmentBehavior = .never`).
- A web page in the background is thrown away by iOS now and then, and `reload()` does nothing after that: `reloadFresh`.
- The page ends where the keyboard begins, with no bar of buttons on top of it (a seventh of what is left on a folded Duo).
  A tap next to the box closes it. That tap's own click can arrive after the page has grown and opened whatever slid under
  the finger, so a clear sheet catches it (`__crmTapped` in `Bridge.swift`).
- The web view must stay opaque. See-through, `underPageBackgroundColor` is empty: the strip beside the page on a folded Duo
  turns white and the clock no longer follows the page's colour.
- On a touch screen iOS spends the first tap on whatever `:hover` would reveal. Such rules in the CRM's CSS belong in
  `@media (hover: hover)`; `tests/js/native_app_gate.js` there checks it.

## Checking a change
`tools/local-check`: a copy of the app against a test CRM, driven in the simulator. See the README there.

## A new build
Only for native changes. On the MacBook, never on GitHub: `~/crm-sign-build.sh` (runs `scripts/testflight-local.sh`, which
counts the build number up in `~/.crm-build-number`). `~/crm-ios` there pulls from the GitHub mirror, so push to both remotes.
