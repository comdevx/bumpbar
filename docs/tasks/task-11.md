# Task 11: Bug: tests that synchronised with fixed sleeps

## Description
`runProgressEventsDriveTheRunState` failed now and then in a loaded full `swift test`: the stub run ended after a
fixed 50 ms and the test had to observe the "updating" state inside that window. Same shape (a fixed sleep assumed
another task had reached a point) in the broker F4/F8 regression tests and `groupMembersAreActuallyDead`.

## Acceptance Criteria
- [x] Reproduced: with the window at 0 ms (a busy machine) the test fails on `m.isRunning` / title / footer
- [x] Stub run waits on a `Gate` the test opens; only the first run waits, so a second run started by mistake fails the check instead of hanging (mutation: guard without `!isRunning` -> fails in 0.02 s)
- [x] F4 x4, F8, process-group test wait on conditions (`waitUntil` on prompt count, waiter count, open connections, dead pid); internal test counters on `PasswordBroker`, no behaviour change
- [x] Changed tests 30/30 repetitions; full `swift test` twice: 200 core + 118 UI passed

## Handoff
- Done: all criteria.
- Next step: none.
- Blockers / open questions: none.

## Commits

## Completion Notes
`.timeLimit` does not stop a test stuck on a continuation that ignores cancellation (the run hung for 10 min); design gates so a regression returns instead of waiting.
