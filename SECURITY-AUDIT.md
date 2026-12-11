# Security Audit

- **Last audit:** 2026-12-09 (AI-assisted, Claude, iterative loop)
- **Audited commit:** d4f640190f8c8b248800be21bc26d9bc9810bff5 (main), fixes on branch `sec-audit-2026-12`
- **Result:** clean after 2 passes (owner action pending: see below; fixes not build-verified)
- **Method:** see AUDIT-PROMPT.md template (checklist + fix-until-clean loop). No builds were run; changes were syntax-checked only.

## Findings fixed
| # | Severity | Area | Summary | Fix commit |
|---|----------|------|---------|------------|
| 1 | Medium | Input validation | Decoded `Match` (iMessage bubble, `pinline://match` link, Game Center, cross-play host) had unbounded `endIndex`/`arrowIndex`/shot `score`: remote crash (overflow / negative index) and forged scores. Now rejected at decode. | this branch |
| 2 | Medium | Cross-play | `ShotSegment(wire:)` used `Int(Double)` on peer data (traps on huge values) and replay had no step cap (CPU hang). Range-checked, capped at 2000 segments / 60k steps. | this branch |
| 3 | Low | Deep link | `MatchPayloadCodec.decode` had no input size cap. 128 KB cap added. | this branch |
| 4 | Low | Input validation | Player id / displayName uncapped from peers; now 256 / 128 chars. | this branch |
| 5 | Low | Repo hygiene | `.gitignore` lacked secret/signing patterns; no `SECURITY.md`. Added. | this branch |
| 6 | Medium | Content gate | Age gate only inspected `Match.targetMode`; a crafted Olympic-mode payload with animal-target shots made the opponent-shot replay render animal targets for unverified (under-18) users. Gate now scans shot stations. (Rescan; this also weakens the earlier "mitigated by the content gate" accepted-risk note, now actually true.) | rescan commit |
| 7 | Low | Input validation | Shots in a decoded `Match` were only score-checked (0...20, real max 11); distance/wind/aim/hit/hold/pin fed the replay (flight duration, scene placement) unchecked. Now range-checked, score <= 11. | rescan commit |

## Accepted risks (do not re-raise)
- Anti-cheat for iMessage matches is client-side (monotonic progress snapshot); inherent to a serverless bubble design.
- `-pinlineAgeGateOverride`, `-pinlineScreenshotRoute` and the iMessage screenshot-mode default are Release-visible by design (capture rig); they need local launch-argument / sandbox access, no remote path.
- `pinline://match` accepts links from any app; mitigated by payload validation and the content gate (animal targets still need adult verification).

## Owner action required
- None required. Secrets scan of tree and full git history found no live secrets (ASC script reads key from `~/.appstoreconnect`, not committed).
- Consider enabling GitHub private vulnerability reporting on blaineam/Pinline (referenced by SECURITY.md) and Dependabot; repo has no CI workflows (Xcode Cloud only).
- `project.yml` depends on `TetherKit` by relative path `../Tether/swift/TetherKit`; Tether relay/server side was out of scope here.

## History
| Date | Commit | Passes | Result |
|------|--------|--------|--------|
| 2026-12-09 | d4f6401 | 2 | fixes applied, build verification pending |
| 2026-12-09 | 04fe251 | rescan (independent) | findings 6-7 fixed; PinlineCore `swift test` 131 green; earlier fixes reviewed, no regressions (real shots use <=~600 sim steps, so the 60k cap never rejects legitimate play) |
