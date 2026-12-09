## Summary

What changed, and why.

## Release Notes

What someone using the app will notice, written for them, in plain words with no internal names (PRs, files, CI, scripts). `release.py cut` turns these into the TestFlight notes.

- A change worth pointing out: one bullet each.
- `Minor: …` for a small bug fix or UI tweak. These are grouped under "Bug fixes and other improvements".
- `None` when users won't see the change (harness, CI, docs, marketing).

## Decision Tree and Rationale

Options considered, the choice, and why.

## Test Plan

How to verify this PR (commands, screens, edge cases).

- [ ] `python3 scripts/validate-rules.py`
- [ ] `python3 scripts/validate-tests.py`
- [ ] `python3 scripts/validate-pr-body.py --pr <number>` (or pipe the body on stdin)
- [ ] `xcodebuild test -scheme SilverScreen -only-testing:SilverScreenTests`
- [ ] Screenshot path (if UI changed):

## AI Harness notes

Harness, skills, hooks, or agent-workflow changes in this PR. None if the work is app-only.
