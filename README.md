<div align="center">

<picture>
  <source media="(max-width: 640px)" srcset="docs/assets/banner-phone-dark.svg">
  <img src="docs/assets/banner-dark.svg" width="100%" alt="Dodd Health Widget pack. See what needs your attention from the Windows desktop.">
</picture>

<p>
  <a href="https://dodd.zone/"><b>Website</b></a> ·
  <a href="#install"><b>Setup</b></a> ·
  <a href="https://github.com/Dodd-Zone/dodd/blob/main/docs/widget.md"><b>Docs</b></a> ·
  <a href="https://github.com/Dodd-Zone/dodd-pack-widget/tags"><b>Releases</b></a> ·
  <a href="CHANGELOG.md"><b>Changelog</b></a>
</p>

</div>

An optional pack for [Dodd](https://github.com/Dodd-Zone/dodd): a small always-on-top Windows widget
that shows how healthy a Dodd workspace is, without opening the dashboard. Dodd works without it.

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
<sub>Hover to open the card; each row opens its job, question, task list or lessons.</sub>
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

<div align="center">

<img src="docs/assets/screens/bar.png" width="480" alt="The widget's bar with sample data: 9 need you, a Failed tag with Zoro walk tests and 2 failed runs, and 8 more items.">

<br>

<img src="docs/assets/screens/card.png" width="480" alt="The widget's card with sample data: the dashboard is up, and Needs you lists a failed job, a question about waking Zoro, 2 overdue tasks, 3 tasks due today and 2 lessons to review. Below are the inbox and unread counts and the buttons Quick capture and Open dashboard.">

<sub>The bar at rest and the card it opens into, rendered from sample data.</sub>

</div>

## Install

> [!IMPORTANT]
> You need Windows with PowerShell 5.1 and WinForms, Git for catalog installation,
> and a core compatible with `host.core` in [`dodd.pack.yaml`](dodd.pack.yaml).

Choose Health Widget during setup (or pass `--packs widget`). To add it later in a versions-layout
install, stop the dashboard and run:

```bash
dodd packs install widget         # shows what it would install; changes nothing
dodd packs install widget --yes   # installs its newest release that fits the core
```

The command adds the pack to `moduleRoots` in the workspace's `dodd.config.yaml` (on Dodd before
0.66.1, add the line it prints yourself). Run `dodd start`: the widget starts with the dashboard,
at whatever port it listens on (see [Ports and workspaces](#ports-and-workspaces)).

<details>
<summary><b>Install from a clone, start or stop it by hand</b></summary>

<br>

Clone this repository beside the workspace (`git clone https://github.com/Dodd-Zone/dodd-pack-widget.git`)
and check out a [release tag](https://github.com/Dodd-Zone/dodd-pack-widget/tags) compatible with your core. Add this pack's `modules`
directory to `moduleRoots` in the workspace configuration, and restart the dashboard.

Set `DODD_WIDGET=0` to suppress automatic startup. For a manual launch, set `DODD_CORE_ROOT` to the
installed core and run `modules\health-widget\start.cmd` with the workspace path. The widget retains
its existing workspace settings.

`modules\health-widget\stop.ps1 -Workspace <path>` stops only that workspace's widget (`DODD_HOME`
when `-Workspace` is not given). Without either it stops nothing and says so; `-All` stops every widget
on the machine. `-List` stops nothing and names what the same call would stop. A widget started without
`-Workspace`, or with a relative one, is left running unless you use `-All`, because its workspace cannot
be read back. Short runs like `-Probe` or `-Render` are never stopped. Only a widget started with
`-File`, as every start file here does, is found. `restart.cmd <path>` stops and
starts the widget of that workspace; it needs the path or `DODD_HOME`.

</details>

## How it plugs in

<img src="docs/assets/pack-dark.png" width="100%" alt="Health Widget pack: dodd packs install widget --yes, the core's gate, then its one contribution: health-widget, a Windows-only startup → the always-on-top bar and card, which read the local dashboard.">

The pack's one contribution is a `startup`: the dashboard runs `start.cjs` when it starts, and the
module manifest's `stopEntry` (`stop.ps1`) is run by the core with the workspace's path when it updates
and when you stop the dashboard, while the pack loads and declares the startup. After a crash the
widget stays and shows the dashboard as down. The manifest lists the `.ps1`, `.cmd` and module
manifest files as the contribution's `files`, so the installed identity covers the code the core
runs. The core files and routes the widget reads are named under `x-core-internals`.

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
| Needs you | up to six rows, most urgent first: a failed or rolled-back update, the scheduler off or a config error, failing or stuck jobs by name, questions waiting, overdue tasks, the scheduler paused, late jobs, releases newer than what is installed (blue: information, not a problem), tasks due today, lessons to review. Rows left out of the card are counted by row, not by thing: the card ends with `Show N remaining items in Overview`, and its "Needs you" count is of rows too (23 overdue tasks are one row), so it can differ from the bar's total. A question takes the row's full width, up to two lines; its id is on the opened record. | the job (`/system?job=<id>`), System › Versions and updates, the question in Review, the overdue or due-today task list, the lesson candidates in Review |
| Facts | inbox notes, unread job reports, muted jobs | the inbox, the unread reports in the Library, System |
| Quick capture | a field that adds one note to the inbox; it keeps line breaks (<kbd>Ctrl</kbd>+<kbd>Enter</kbd> saves, <kbd>Esc</kbd> cancels). Only a widget bound to a workspace offers it. | |
| Open dashboard | | Overview |

<details>
<summary><b>Failures, releases and what it reads and writes</b></summary>

<br>

A source the widget could not read is named ("Could not read: tasks"), never shown as zero. The bar
says so whenever one failed, even when something else leads (`· could not read tasks`), and says
"Partial", not "All clear", when nothing else waits. With the dashboard down, or serving another
workspace, the card wraps its explanation instead of cutting it to one line. With the dashboard down
the card says where it was expected and, when the workspace has a `start.bat`, offers to copy the
command that starts it; "Check again" reads at once.

It reads in the background once a minute. What is on screen stays until the new answers are in; one that
takes longer than five seconds (15 for the lists of tasks, inbox notes and lessons, which it reads every ten
minutes) counts as not read. The window itself never waits for the dashboard.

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
and the dashboard skips it there. `dodd.pack.yaml` names the supported core versions (`host.core`)
and `platforms: [win32]`. The self-tests run against the oldest supported core and the newest release.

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

A staging dashboard on its own port gets a widget too. Set `DODD_WIDGET=0` in the launcher's
environment to keep the widget off at every port, staging included.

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
`-Render` modes against a stub dashboard on a free port, and the window's own code without showing
it. `dodd-health.ps1 -Render <folder>` draws the bar and the card of one snapshot to PNG files at
their real pixel size, without a window; `-RenderScale 1.25` draws them as a 125% display shows
them. It needs Windows and PowerShell 5.1 and skips elsewhere. Set `DODD_CORE_ROOT` to an installed
core first: the self-test also runs the core's `ops/scripts/update-status.mjs`. The pack has no
dependencies. CI runs it on Windows, and on Ubuntu to check that it skips.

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
<sub><a href="https://dodd.zone">dodd.zone</a> · A pack for the <a href="https://github.com/Dodd-Zone/dodd">Dodd core</a> · MIT licensed</sub>
</div>
