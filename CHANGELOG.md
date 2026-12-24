# Changelog

## Unreleased · 0.3.0

- Check saved resets once per launch on the first eligible menu open. Allow manual retry and opt-out. Show the nearest known expiry and leave redemption to the user. See [Privacy](PRIVACY.md).
- Show the available reset count and local expiry date. Opening Usage never redeems a reset. Ask for a retry when the balance and expiry details conflict.
- Reuse log readers when switching chats, skip unrelated events and reduce window tracking work.
- Mark old quota readings as historical and resolve toolbox paths off the main thread.
- Scope quota sharing to matching account, user and plan. Unknown identities use the current chat only.
- Add English and Simplified Chinese UI, actionable waiting states, a two-line strip with hover overflow, and three layouts.
- Pause tracking away from Codex, back off during idle periods and yield before deep log searches.
- Add a native app icon, bilingual guides, macOS checks and a tag-driven draft release workflow.

## Earlier development builds

- Added automatic chat tracking, usage breakdowns, API estimates, quota snapshots, handoff tools and local milestones.
