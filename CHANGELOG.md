# Changelog

Health Widget pack (`Dodd-Zone/dodd-pack-widget`).

## Unreleased

## 0.5.0 (2027-01-04)

- **Changed:** The README has new pictures of the widget and writes the name Dodd in plain letters.
- **Changed:** `stop.ps1` stops only what you name: a workspace, or every widget with `-All`. New: `-List` shows what it would stop.
- **Changed:** Works with Dodd core 0.67.
- **Fixed:** The widget stays quick when the dashboard is slow, and at rest it looks for the pointer 10 times a second instead of 60.

### Upgrade notes

See `changelog/0.5.0.md` for the steps (Before, Automatic, After, Optional, Verify).

## 0.4.8 (2026-12-27)

- **Fixed:** A question opens itself in Review, and the card says Overview, the start page's name since Dodd 0.66
- **Fixed:** The README names the pages of Dodd 0.66 and says when the widget closes

### Upgrade notes

None.

## 0.4.7 (2026-12-25)

- **Fixed:** Quick capture keeps a long note whole, and due dates are right under every regional setting

### Upgrade notes

None.

## 0.4.6 (2026-12-24)

- **Changed:** Support Dodd 0.66.x — host.core is >=0.60.0 <0.67.0. The minimum core version is unchanged.
- **Changed:** The README shows its pictures in dark only, like the app.

### Upgrade notes

None.

## 0.4.5 (2026-12-22)

- **Changed:** Support Dodd 0.65.x — host.core is >=0.60.0 <0.66.0. The minimum core version is unchanged.
- **Changed:** The README has a new banner with the green and platinum logo, and a version of it for phones.
- **Fixed:** The "lessons to review" row opens those lessons, not the Review page.
- **Fixed:** The logo in the bar and the card has its green macron, like the Dodd logo everywhere else.
- **Security:** A manual CI run tests only a released core: core-ref must be a vX.Y.Z tag.
- **Security:** Pin CI actions to reviewed commits so moving a version tag cannot change what runs.

### Upgrade notes

None.

## 0.4.4 (2026-12-19)

- **Changed:** Support Dodd 0.64.x — host.core is >=0.60.0 <0.65.0. The minimum core version is unchanged.

### Upgrade notes

None.

## 0.4.3 (2026-12-18)

- **Changed:** The pack now supports core 0.62.x and 0.63.x. The supported range is `>=0.60.0 <0.64.0`. The contract test checks both new minor versions and verifies that core 0.64.0 holds the pack.

### Upgrade notes

- **After:** If the workspace uses `dodd.packs.lock.json`, refresh the widget entry to 0.4.3 (`dodd packs lock --preview`, then `--write`). Restart the dashboard to load the new version.
- **Verify:** On Windows, Dodd status shows the widget as active and the bar opens with the dashboard.

## 0.4.2 (2026-12-16)

- **Changed:** Supports core 0.61: `host.core` is now `>=0.60.0 <0.62.0` (was `>=0.60.0 <0.61.0`), so the widget stays active on core 0.60.x and 0.61.x. No change to the widget: the update-status script and the dashboard routes it reads did not change between core 0.60.0 and 0.61. The contract self-test now expects core 0.60.0, 0.60.99, 0.61.0 and 0.61.99 to activate the pack and core 0.53.0, 0.59.99 and 0.62.0 to hold it.
- **Changed:** The bar leads with the total ("10 need you", the sum of the things it counts) and says "could not read tasks" whenever a source failed, even when something else is the most urgent item. Its overflow reads "+4 more items" and the card's link "Show 4 remaining items in Today", so each says what it counts. A failing job reads "3 failed runs", not "×3".
- **Changed:** The card wraps the explanation for "Other workspace", "Unconfirmed" and "Down" instead of cutting it to one line, and a question uses the row's full width on up to two lines. The question id is no longer shown on the row: the opened record has it.

### Upgrade notes

- **After:** refresh the widget entry in `dodd.packs.lock.json` to version 0.4.2 (`dodd packs lock --preview`, then `--write`), and restart the dashboard so the widget restarts on the new version.
- **Verify:** the bar leads with a total (`N need you`), and the pack is active on Dodd status on core 0.60 and 0.61.

## 0.4.1 (2026-12-15)

- **Fixed:** Quick capture left the card open and never closed it. The capture state shared its name with the `-Capture` parameter (PowerShell names ignore case), so it was turned into text and the card was always held open. The card now stays open only while you are typing in the capture box or a note is being sent; an empty capture ends when the card closes, and typed text stays and shows again when the card next opens.
- **Changed:** CI scans every change for leaks with the core's scanner (generic rules plus the org denylist secret).

### Upgrade notes

- **After:** refresh the widget entry in `dodd.packs.lock.json` to version 0.4.1 (`dodd packs lock --preview`, then `--write`), and restart the dashboard so the widget restarts on the new version.
- **Verify:** open Quick capture, move the pointer away without typing: the card closes about a second later.

## 0.4.0 (2026-12-15)

First public release, from the Dodd-Zone organization.

- **Changed:** `host.core` is now `>=0.60.0 <0.61.0` (was `>=0.51.0 <0.54.0`), tested on core 0.60.0. No change to the widget itself; the contract self-test now expects core 0.60.x to activate the pack and core 0.53.0, 0.59.99 and 0.61.0 to hold it.
- **Changed:** CI uses GitHub-hosted runners and an anonymous checkout of the core at tag `v0.60.0`; the repository starts from one snapshot commit.

### Upgrade notes

- **Before:** install this release before or together with core 0.60.0: a core outside `>=0.60.0 <0.61.0` holds the pack (`core-out-of-range`) and the widget does not start.
- **Before:** if the workspace has a `dodd.packs.lock.json`, back it up, then refresh the widget entry to version 0.4.0, source `dodd-zone`, and the new installed artifact identity.
- **Verify:** the widget starts with the dashboard on Windows and shows the bar.

## 0.3.1 (2026-12-15)

- Supports core 0.53: `host.core` is now `>=0.51.0 <0.54.0`. No change to the widget itself; the contract self-test now expects core 0.53.x to activate the pack and core 0.54.0 to hold it. Tested on core 0.51.0 and 0.53.0.

## 0.3.0 (2026-12-14)

The widget's first write: Quick capture adds a note to the workspace inbox (below). Until now
the widget only read. It still writes nothing else, and only a widget bound to a workspace
offers it.

- **Fixed:** the widget was blurry on a display scaled to 125% or 150%: Windows stretched it, because the window was not DPI-aware. It now is (system DPI): it draws at the display's scale, and its text box, corners and borders follow. A saved position from before is converted. `-RenderScale` renders at a given scale.
- **Changed:** the widget follows the dashboard's Carbon v0.53 look: dark flat surfaces, 5px corners, square tinted status tags with a glyph and a word, no pulsing dots. The bar names the most urgent item (for example the failing job) and counts the rest; the card lists "Needs you" with one row per item, each opening its page: the job (`/system?job=<id>`), the overdue or due-today task list, Today for questions, Review for lessons, Dodd status for a release or a failed update.
- **Fixed:** "Release waiting" named releases that were already installed. The release check runs once a day, so after an update its list is stale; the widget now compares it with the installed versions from the core's `ops/scripts/update-status.mjs` (and the core's `package.json` without node). A release it cannot compare is marked unverified (also when the check is old). Versions compare by semver, pre-releases included. Release rows are blue: information, not a problem.
- **Fixed:** long lines were cut off at the card's edge; text now ends with an ellipsis, and paths are shortened in the middle.
- **Fixed:** a source that could not be read showed as zero ("0 waiting" for decisions). It is now named ("Could not read: decisions"), and the bar says "Partial" instead of "All clear".
- **Added:** Quick capture in the card: one note to the inbox through the dashboard's own `POST /api/inbox`, only after the dashboard confirms it serves this workspace; a widget without a workspace offers no capture. The field keeps line breaks (Ctrl+Enter saves), the send does not freeze the window, and unsent text survives a refresh. `dodd-health.ps1 -Capture <text>` does the same from a shell.
- **Added:** a dashboard-down card with the address it expected, a "Copy start command" button when the workspace has `start.bat`, and "Check again".
- **Added:** `dodd-health.ps1 -Render <folder>` draws the bar and the card of one snapshot to PNG files, for reviews and the self-test.

### Upgrade notes

- **Before:** stop nothing by hand; the core's update stops the widget through `stop.ps1`.
- **Automatic:** `host.core` is unchanged (`>=0.51.0 <0.53.0`); the dashboard restarts the widget. A window position saved by 0.2.0 is converted for the DPI-aware window.
- **Verify:** the widget shows the "Needs you" card; with the dashboard up and the widget bound to its workspace, Quick capture saves a note that appears in the inbox.

## 0.2.0 (2026-12-14)

- **Added:** `dodd.pack.yaml`, a `dodd.pack/1` manifest: `id: widget`, `platforms: [win32]`, `host.core: ">=0.51.0 <0.53.0"` (tested on core 0.51.0 and core stage), and one `startup` contribution whose `files` list the `.ps1`, `.cmd` and module manifest files.
- **Added:** `scripts/contract.selftest.mjs`, run by CI on every platform: the manifest parses with the core's pack host, the gate activates the pack on Windows inside the range and holds it elsewhere, and (on Windows) the core's update runs `stop.ps1` for the pack's own workspace only.
- **Added:** `.gitattributes`: LF endings, and `.cmd` files kept as CRLF bytes in the repository and in every checkout (`*.cmd -text`), so a checkout of the release tag is byte-identical to its blobs. The core refuses a release folder that differs (`tree-dirty`).
- **Added:** `scripts/checkout-exact.selftest.mjs`, run by CI on every platform: a fresh checkout under each `core.autocrlf` setting must match the committed blobs.
- **Changed:** `package.json` lists `dodd.pack.yaml` in `files`.
- No change to what the widget shows or does.

### Upgrade notes

- **Before:** stop nothing by hand; the core's update stops the widget through `stop.ps1` as before.
- **Automatic:** on core 0.51 or later the pack stays active on Windows. On core 0.50.x the gate holds the pack (outside `host.core`); stay on 0.1.0 there.
- **Verify:** after the dashboard restarts, the widget shows on Windows, and the dashboard log has no "health widget not started" line.
