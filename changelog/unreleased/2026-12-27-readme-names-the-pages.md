---
type: Fixed
summary: "The README names the pages of Dodd 0.66 and says when the widget closes."
---

## What changed

- A click opens Overview, Review, the Library or System › Versions and updates, where the README still had the old names.
- The widget closes when you stop the dashboard, not only for an update. After a crash it stays and shows the dashboard as down.
- Install: `dodd packs install <id> --yes` adds the pack to `moduleRoots` itself since Dodd 0.66.1.
