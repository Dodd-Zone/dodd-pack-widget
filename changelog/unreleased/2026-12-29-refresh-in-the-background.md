---
type: Fixed
summary: "The widget stays quick when the dashboard is slow, and needs far less processor time at rest."
---

## What changed

- The widget refreshes in the background. Before, its window could stand still while the dashboard was slow to answer. Now you can move, open and use it all the time.
- What it showed stays until the new answers are in. An answer that takes too long is named ("could not read decisions"), now also for the scheduler and for the installed versions. "Check again" says "Checking" while it works.
- At rest the bar looks for the pointer ten times a second instead of sixty. The card still opens as soon as the pointer arrives.
- A dashboard without any jobs is shown as up.
