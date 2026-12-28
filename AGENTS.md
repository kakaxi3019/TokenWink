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

## Compliance and trust

1. Never initiate model inference or spend a user's model quota, including for diagnostics and tests.
2. Respect account boundaries, access controls, rate limits and subscription restrictions. Never work around a denial.
3. Never read, store or transmit authentication credentials directly. Leave authentication to the official client.
4. Prefer documented, supported interfaces. Before replacing a local reader, compare accuracy, resource use and compatibility on the same workload. Treat local formats as unstable.
5. Process user data locally by default. Read only what each feature needs. Keep conversation content, identifiers and private paths out of diagnostics and public fixtures.
6. Leave resets, purchases, authorizations and similar decisions to the user. Opening an official page must never perform the action.
7. Keep TokenWink's identity independent. Use third-party names only for factual context and avoid implying affiliation, sponsorship or endorsement in the app, docs and demos.
8. Review applicable terms, privacy and backward compatibility before adding features. Document unresolved permissions and seek clarification before expanding access. A working interface alone does not establish permission.
