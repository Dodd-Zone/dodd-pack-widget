<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/banner-dark.svg">
  <img src="docs/assets/banner-light.svg" width="100%" alt="Dōdd Health Widget pack: what needs you, in a small always-on-top Windows bar. Install with dodd packs install widget.">
</picture>

<p>
  <a href="https://github.com/Dodd-Zone/dodd"><b>Dōdd core</b></a> ·
  <a href="#install"><b>Install</b></a> ·
  <a href="https://github.com/Dodd-Zone/dodd/blob/main/docs/widget.md"><b>Docs</b></a> ·
  <a href="https://github.com/Dodd-Zone/dodd-pack-widget/tags"><b>Releases</b></a> ·
  <a href="CHANGELOG.md"><b>Changelog</b></a> ·
  <a href="https://dodd.zone"><b>Website</b></a>
</p>

<a href="https://github.com/Dodd-Zone/dodd-pack-widget/actions/workflows/ci.yml"><img alt="CI status" src="https://img.shields.io/github/actions/workflow/status/Dodd-Zone/dodd-pack-widget/ci.yml?branch=main&style=flat-square&label=ci"></a>
<a href="https://github.com/Dodd-Zone/dodd-pack-widget/tags"><img alt="Latest release tag" src="https://img.shields.io/github/v/tag/Dodd-Zone/dodd-pack-widget?sort=semver&style=flat-square&label=release"></a>
<a href="dodd.pack.yaml"><img alt="Supports Dōdd core 0.60 and 0.61" src="https://img.shields.io/badge/core-%3E%3D0.60%20%3C0.62-5f6b69?style=flat-square"></a><!-- core range = host.core in dodd.pack.yaml: update this badge with the range -->
<a href="#support"><img alt="Windows only" src="https://img.shields.io/badge/platform-Windows-5f6b69?style=flat-square"></a>
<a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/github/license/Dodd-Zone/dodd-pack-widget?style=flat-square"></a>

<br><br>

<img src="docs/assets/screens/bar.png" width="396" alt="The widget's bar with sample data: 4 need you, a Late tag with 2 tasks overdue, and 2 due today.">

<br>

<img src="docs/assets/screens/card.png" width="396" alt="The widget's card with sample data: Needs you 2, with rows for 2 overdue tasks and 2 tasks due today, then the Quick capture field and the Open dashboard link.">

<sub>The bar at rest and the card it opens into, rendered from a test workspace with sample tasks.</sub>

</div>

An optional pack for [Dōdd](https://github.com/Dodd-Zone/dodd): a small always-on-top Windows widget
that shows how healthy a Dōdd workspace is, without opening the dashboard. Dōdd works without it.

**Contents:** [What you get](#what-you-get) · [Install](#install) · [How it plugs in](#how-it-plugs-in) ·
[What it shows](#what-it-shows) · [Support](#support) · [Reference](#reference) · [Contributing](#contributing-and-security)

## What you get

<table>
<tr>
<td width="50%" valign="top">
<img src="docs/assets/icons/pulse.svg" width="40" alt=""><br>
<b>What needs you, at a glance</b><br>
<sub>The bar leads with the total, then names the most urgent item: a failed job, questions, overdue tasks, lessons to review.</sub>
</td>
<td width="50%" valign="top">
<img src="docs/assets/icons/eye.svg" width="40" alt=""><br>
<b>One click to the right page</b><br>
<sub>Hover to open the card; each row opens its job, task list, Today or Review.</sub>
</td>
</tr>
<tr>
<td width="50%" valign="top">
<img src="docs/assets/icons/inbox.svg" width="40" alt=""><br>
<b>Quick capture</b><br>
<sub>Adds one note to the inbox. It is the widget's only write: it never starts a job, answers a decision or begins an update.</sub>
</td>
<td width="50%" valign="top">
<img src="docs/assets/icons/monitor.svg" width="40" alt=""><br>
<b>Starts with the dashboard</b><br>
<sub>One widget per workspace and port, sharp at 125% and 150% display scaling. Set <code>DODD_WIDGET=0</code> to keep it off.</sub>
</td>
</tr>
</table>

## Install

> [!IMPORTANT]
> Windows only: PowerShell 5.1 and WinForms. You need a Dōdd core in `>=0.60.0 <0.62.0`
> (`host.core` in [`dodd.pack.yaml`](dodd.pack.yaml)). On Linux and macOS, and on a core outside the
> range, the gate holds the pack and the widget does not start.

Pick it when `setup` offers the catalog packs (`--packs widget`), or add it later. With the dashboard
stopped:

```bash
dodd packs install widget         # shows what it would install; changes nothing
dodd packs install widget --yes   # installs its newest release that fits the core
```

Add the line it prints to `moduleRoots` in the workspace's `dodd.config.yaml`
(`- ../packages/dodd-pack-widget/modules`) and run `dodd start`: the widget starts with the dashboard,
at whatever port it listens on (see [Ports and workspaces](#ports-and-workspaces)).

<details>
<summary><b>Install from a clone, start or stop it by hand</b></summary>

<br>

Clone this repository beside the workspace (`git clone https://github.com/Dodd-Zone/dodd-pack-widget.git`)
and check out the release tag `v0.4.2`, next to a compatible Dōdd core. Add this pack's `modules`
directory to `moduleRoots` in the workspace configuration, and restart the dashboard.

Set `DODD_WIDGET=0` to suppress automatic startup. For a manual launch, set `DODD_CORE_ROOT` to the
installed core and run `modules\health-widget\start.cmd` with the workspace path. The widget retains
its existing workspace settings.

`modules\health-widget\stop.ps1 -Workspace <path>` stops only that workspace's widget (`DODD_HOME`
when `-Workspace` is not given). `-All`, or neither `-Workspace` nor `DODD_HOME`, stops every widget
on the machine; an explicit but empty `-Workspace` stops nothing. A widget started without
`-Workspace`, or with a relative one, is left running, because its workspace cannot be read back.
`restart.cmd <path>` stops and starts the widget of that workspace. A core that passes the workspace
when an update stops dashboard extensions (Dōdd core 0.50.1 and newer) scopes that stop; an older
core runs `stop.ps1` without it, so the `DODD_HOME` of the update decides.

</details>

## How it plugs in

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/pack-dark.png">
  <img src="docs/assets/pack-light.png" width="100%" alt="Health Widget pack: dodd packs install widget --yes, the core's gate, then its one contribution: health-widget, a Windows-only startup → the always-on-top bar and card, which read the local dashboard.">
</picture>

The pack's one contribution is a `startup`: the dashboard runs `start.cjs` when it starts, and the
module manifest's `stopEntry` (`stop.ps1`) is run by the core's update with the workspace's path,
while the pack loads and declares the startup. The manifest lists the `.ps1`, `.cmd` and module
manifest files as the contribution's `files`, so the installed identity covers the code the core
runs. The core files and routes the widget reads are named under `x-core-internals`. A core older
than 0.50.1 does not pass the workspace to the stop script (it would stop every widget on the
machine); the gate keeps this pack off such a core.

## What it shows

It follows the dashboard's Carbon look: dark and flat, square tinted status tags with a glyph and a
word, emerald only for the one committing action. It uses Space Grotesk, Inter and JetBrains Mono
when they are installed, else Bahnschrift, Segoe UI and Cascadia Mono. It is DPI-aware: at 125% or
150% display scaling it draws at that scale, sharp, instead of being stretched by Windows. It follows
the system scale (the primary display's at sign-in); on a second display with another scale Windows
still stretches it.

At rest it is a slim bar. It leads with the total, then names the most urgent item and counts the
rest, for example
`Dodd | 55 need you · [Failed] Lessons Intake · 2 failed runs · 23 overdue · 1 today · 30 to review`,
or `[All clear]` when nothing waits. The total is the sum of the things the bar counts (here 1 failed
job, 23 overdue tasks, 1 due today and 30 lessons), so it is never smaller than a count beside it.
When the counts do not fit, the bar ends with `+N more items`: the things in the groups it does not
name. With the pointer on it, the bar opens into a card:

| Part | What it shows | A click opens |
| --- | --- | --- |
| Header | the dashboard's state (Up, Down, Updating, Other workspace, Unconfirmed, Checking), its address and when it was read | |
| Needs you | up to six rows, most urgent first: a failed or rolled-back update, the scheduler off or a config error, failing or stuck jobs by name, questions waiting, overdue tasks, the scheduler paused, late jobs, releases newer than what is installed (blue: information, not a problem), tasks due today, lessons to review. Rows left out of the card are counted by row, not by thing: the card ends with `Show N remaining items in Today`, and its "Needs you" count is of rows too (23 overdue tasks are one row), so it can differ from the bar's total. A question takes the row's full width, up to two lines; its id is on the opened record. | the job (`/system?job=<id>`), Dōdd status, Today, the overdue or due-today task list, Review |
| Facts | inbox notes, unread job reports, muted jobs | the inbox, the reading list, System |
| Quick capture | a field that adds one note to the inbox; it keeps line breaks (<kbd>Ctrl</kbd>+<kbd>Enter</kbd> saves, <kbd>Esc</kbd> cancels). Only a widget bound to a workspace offers it. | |
| Open dashboard | | Today |

<details>
<summary><b>Failures, releases and what it reads and writes</b></summary>

<br>

A source the widget could not read is named ("Could not read: tasks"), never shown as zero. The bar
says so whenever one failed, even when something else leads (`· could not read tasks`), and says
"Partial", not "All clear", when nothing else waits. With the dashboard down, or serving another
workspace, the card wraps its explanation instead of cutting it to one line. With the dashboard down
the card says where it was expected and, when the workspace has a `start.bat`, offers to copy the
command that starts it; "Check again" reads at once.

A release counts only while it is newer than the installed version. The release check runs once a
day, so after an update its list still names releases that are now installed; the widget compares it
with the installed versions that the core's `ops/scripts/update-status.mjs` reports, and marks a
release it cannot compare as unverified.

It reads GET requests to the local dashboard (`http://127.0.0.1:38472` by default) and a few files
under the workspace's `.dodd` folder. Its one write is Quick capture, the dashboard's own
`POST /api/inbox`, sent only after the dashboard confirms it serves this workspace; a widget started
without a workspace has no Quick capture. The send runs in the background, and text typed but not
sent stays in the field. While you are typing in the field (it has keyboard focus and holds text), or
a send is in flight, the card stays open when the pointer leaves. Otherwise it closes a second after
the pointer is away: an empty capture ends, and typed text is shown again the next time the card
opens. It never starts a job, answers a decision or begins an update. Drag it anywhere; it remembers
its spot. Right-click offers Refresh, muting the failing jobs shown, and Exit.

</details>

## Support

| System | Support |
| --- | --- |
| Windows | Supported: PowerShell 5.1 and WinForms, covered by the self-test |
| Linux, WSL | Not supported |
| macOS | Not supported |

The widget reads the dashboard, not the agent, so Claude Code, Codex and Antigravity make no
difference to it: it works the same whichever harness you use. It does not run on Linux or macOS,
and the dashboard skips it there. `dodd.pack.yaml` declares `host.core: ">=0.60.0 <0.62.0"` and
`platforms: [win32]`; the pack is tested on core 0.60.0 and on a 0.61 build before the 0.61.0 release.

## Reference

### Ports and workspaces

The dashboard starts the widget with its own workspace and the port it listens on (`-Workspace`,
`-ApiUrl`, and at a port other than 38472 also `-OpenUrl`, all on `127.0.0.1:<port>`). A widget is
started only when it can be bound to exactly that workspace and port: an invalid port or a workspace
that is not an absolute path is skipped, with a line in the dashboard log naming the reason. There is
one widget per workspace and address, so two workspaces on two ports each get their own.

<details>
<summary><b>Moving ports, staging dashboards and the workspace check</b></summary>

<br>

When the dashboard of a workspace moves to another port, the widget of that workspace bound to the
old port is stopped and replaced, but only once that address no longer serves this workspace (a
second dashboard of the same workspace keeps its widget). The dashboard's start under an older pack
(`-Workspace`, `-CoreRoot` and `-Node`, no `-ApiUrl`, holding the machine-wide lock) is replaced by
the first explicit start of its workspace. A widget started by hand without `-Workspace` keeps the
machine-wide single-instance lock and is never replaced. One started by hand with only `-Workspace`
(`start.cmd <workspace>`) watches the default address (`DODD_DASHBOARD_URL`, else 38472), replaces no
other widget, and is not replaced unless it was started with an explicit `-ApiUrl`.
`dodd-health.ps1 -Bind -Workspace <path> -ApiUrl <url>` prints the binding and stops such a stale
widget without opening a window; the self-test uses it.

A staging dashboard on its own port gets a widget too (earlier releases started the widget only at
38472). Set `DODD_WIDGET=0` in the launcher's environment to keep the widget off at every port,
staging included.

The widget also checks that the dashboard on its port belongs to its workspace: the dashboard's
`/api/workspace-config` names the `dodd.config.yaml` inside its workspace folder, and the widget
compares that folder with `-Workspace` (links resolved, so a junction to the workspace matches). When
another workspace's dashboard now answers on the port, the widget shows "other workspace" (red) with
no data and no links. When the dashboard does not answer `/api/workspace-config` (an error, a
timeout, no path) the widget shows "workspace unconfirmed" (amber), also with no data and no links,
until it can confirm. A widget started without `-Workspace` has nothing to compare and shows
whatever answers.

</details>

<details>
<summary><b>Development</b></summary>

<br>

`node modules/health-widget/selftest.mjs` drives the widget's `-Probe`, `-Capture`, `-CheckHold` and
`-Render` modes against a stub dashboard on a free port. `dodd-health.ps1 -Render <folder>` draws the
bar and the card of one snapshot to PNG files at their real pixel size, without a window;
`-RenderScale 1.25` draws them as a 125% display shows them. It needs Windows and PowerShell 5.1 and
skips elsewhere. Set `DODD_CORE_ROOT` to an installed core first: the self-test also runs the core's
`ops/scripts/update-status.mjs`. The pack has no dependencies. CI runs it on Windows, and on Ubuntu to
check that it skips.

`DODD_CORE_ROOT=<core> node scripts/contract.selftest.mjs` runs on every platform: it parses the
manifest with the core's pack host, checks the gate on both sides of the core range and the platform,
and (on Windows) checks that the core's update runs `stop.ps1` for the pack's own workspace only.

The screenshots above were drawn with `-Render` at `-RenderScale 2`; the other images in this README
are built from [docs/assets/src](docs/assets/src/README.md).

</details>

## Contributing and security

Contributions are welcome. Read the [contributing guide](https://github.com/Dodd-Zone/.github/blob/main/CONTRIBUTING.md)
first: pull requests go to `stage`, small and with one purpose. Report security problems
privately, as described in the [security policy](https://github.com/Dodd-Zone/.github/blob/main/SECURITY.md),
not in a public issue. Everyone taking part follows the
[code of conduct](https://github.com/Dodd-Zone/.github/blob/main/CODE_OF_CONDUCT.md).
Questions and bugs go to [issues](https://github.com/Dodd-Zone/dodd-pack-widget/issues).

## License

MIT. See [LICENSE](LICENSE). Copyright (c) 2026 Dodd contributors.

<div align="center">
<br>
<sub><a href="https://dodd.zone">dodd.zone</a> · A pack for the <a href="https://github.com/Dodd-Zone/dodd">Dōdd core</a> · MIT licensed</sub>
</div>
