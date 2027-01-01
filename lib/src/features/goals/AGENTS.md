# `lib/src/features/goals/` — Savings Goals

## Role
- `goals_screen.dart`: `/goals` list (in progress first, nearest target date first; then achieved).
- `goal_editor_screen.dart`: `/goals/new` and `/goals/:id` — name, target and currency, optional target date, linked account or manual contributions (add / take out), mark achieved, delete.

## Rules
- Maths lives in `lib/src/ledger/goal_selectors.dart` (`goalProgress`, `goalMonthsLeft`, `requiredPerMonthMinor` rounds up to a whole minor unit).
- Linked goals use the account balance converted to the goal currency; manual goals sum `contributions` (negative = withdrawal). All amounts are integer minor units.
- Contributions and the achieved toggle save immediately; the other fields save with the header Save action.
- Creating a manual goal and its initial contribution is one controller mutation and one persisted wallet save; never save the two separately.
