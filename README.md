# Strapify CRM for iPhone

A native shell around https://crm.strapify.com.au. Everything on screen is the live web CRM, so
**a CRM deploy updates the app instantly with no new build**.

What the shell adds:
- Apple push notifications for CRM alerts (new chats, emails, claims), one stack per conversation.
  The page's `native-bridge.js` (CRM 2.0.35+) registers the device as `apns:au.com.strapify.crm:<token>`;
  `app/apns.py` sends it. Server needs APNS_KEY_P8 / APNS_KEY_ID in /opt/crm/.env.
- Tapping a notification opens that page in the app.
- Full-screen layout like the PWA on every screen, iPhone Duo folded and open (built with Xcode 27).

A new build (Actions > testflight > Run workflow) is only needed for native changes.
