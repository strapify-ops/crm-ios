# Checking the app without the live CRM

A copy of the app (bundle `test.crmshell.new`, never signed for release) against a test CRM with an empty database.

1. On the PC, the test CRM: `python serve.py <CRM checkout without .env> 5098` with the Python of `custom-support-stack/.venv`.
2. On the PC, let the Mac reach it: `ssh -N -R 127.0.0.1:5098:127.0.0.1:5098 macbook-air`
3. Copy `App`, `StoreLogo` and `tools` to a folder on the Mac, then in `tools/local-check` there:
   `bash check.sh build <simulator id>` and `bash check.sh run <simulator id> 5098 InboxChecks/test1Swipe ...`

Pictures land in `/tmp/crm-check/<simulator id>` on the Mac. Two simulators at the same time need two test CRMs (5098 and 5099).
The pictures are half of the result: a check can pass with something under the clock.
A CRM release also reaches phones that still have the app version before: with that version installed as another test app,
`CRM_APP=<its bundle id> bash check.sh run ...` runs the same checks against it.

| Checks | What they go through |
| --- | --- |
| `InboxChecks` | Swipes, pull to refresh, a ticket with its files, Settings, icon shortcuts, one tap is enough, a message's buttons |
| `KeyboardChecks` | What is typed stays in view (reply, search, Stock, New email, a long form), scrolling, templates, closing it with a tap |
| `WindowChecks` | Every kind of window, menu and side panel, clear of the clock (`/?__show=<id>` opens a window by its id) |
| `PageChecks` | The other pages: orders, returns, quotes, stock, suppliers, settings |
| `ShellChecks` | Files, sheets, questions, printing, the CRM being updated, no server, a page thrown away by iOS |
| `NoticeChecks` | A notification's buttons with the app closed, in the background and signed out |
| `LockChecks` | The Face ID or Touch ID lock |
| `FoldChecks` | Opening and closing the Duo. Not run yet: `hinge.angle` needs an iOS 27.3 Duo simulator, 27.2 refuses it |

- Never shut a simulator down on that Mac, and look at `uptime` first: other work builds there too.
- `iPhone Duo Folded` works. The opened Duo takes no taps and gives a black picture; a normal iPhone (18 Pro) does.
- A film of a Duo needs its second display: `xcrun simctl io <id> recordVideo --display=1 --codec=h264 film.mp4`.
- Only real taps count: a web page also lists text that is scrolled out of sight (`Checks.spot` scrolls to it first).
- `DEBUG` settings the app reads: `CRM_ORIGIN`, `CRM_START`, `CRM_FILES`, `CRM_KILL_AFTER` (seconds until the page is killed).
