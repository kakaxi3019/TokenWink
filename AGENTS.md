# TokenWink

Before adding a feature, answer these questions in the proposal or review.

1. Will people actually use it repeatedly? Name a recurring task and how often it comes up.
2. Does Codex already do it well enough? Check the current workflow and identify the specific gap.
3. What will people who never use it pay in download size, startup time, CPU, memory, disk or network activity, permissions and menu clutter?
4. Will the feature make TokenWink harder to understand or use?
5. If we removed it, what would people actually miss?

Prefer a smaller change when the benefit is unclear. Keep optional work off the startup and monitoring paths. Compare before and after on the same hardware and workload, including the feature-disabled case. Report what was measured and what remains unverified.

## Backward compatibility

Treat upgrades from public releases as a required test path for every change. Preserve existing preferences (including explicit opt-outs), custom layouts, pinned chats, login items, bundle identifiers, Homebrew upgrades and legacy download links. Keep older Codex logs readable and never guess missing usage. Apply new defaults only to unset preferences. When a format must change, provide an idempotent migration, regression coverage for old and fresh installs, and a documented recovery path. Flag any unavoidable break before shipping. Verify against the last public version and disclose untested upgrade paths.
