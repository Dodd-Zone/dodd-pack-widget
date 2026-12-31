---
type: Changed
summary: "`stop.ps1` stops only what you name: a workspace, or every widget with `-All`. New: `-List` shows what it would stop."
---

## What changed

- `stop.ps1` without a workspace (no `-Workspace` and no `DODD_HOME`) stops nothing and says so. Before, it stopped every widget on the computer.
- It counts only running widgets. A short run like `-Probe` or `-Render`, or another program that mentions the widget's file, is left alone.
- `stop.ps1 -List` names what the same call would stop, and stops nothing.
- `restart.cmd` needs a workspace too: its path, or `DODD_HOME`.
- A widget that `start.cmd` started with `DODD_HOME` can be stopped by its workspace, too.
- The widget always starts with the PowerShell that belongs to Windows, by its full path.

## Upgrade steps

- **After:** if you call `stop.ps1` without a workspace to stop every widget, add `-All`. Stopping the dashboard and updating Dodd work as before.
- **After:** if you call `restart.cmd` without a path, add the path of the workspace or set `DODD_HOME`. Without one it stops and starts nothing now.
