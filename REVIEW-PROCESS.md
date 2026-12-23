# TunBridge review process — standing rules (Ben, 2026-12-22)

Applies to every security-review round on this project (iOS/macOS app + Android fork), rounds 4+.

1. **Full-source coverage by default.** Every round pastes the FULL current source of every
   in-scope file of BOTH repos into each reviewer's message — no curated subsets, no
   "only the changed files". Commit diffs are included as a *supplement* so reviewers can
   focus verification on the batch, but pre-existing/upstream code is always in scope.
   (Rounds 1-3 covered all iOS/macOS source; the Android packet was curated to failover-relevant
   files — round 3b closed that gap on the omitted files. From now on: everything, every round.)
2. Reviewers have no file access → inline paste only (payload files built under /tmp, sent via
   `agents.spawn` from inside `run_typescript` so the main session context stays small).
3. Reviewers: all-roles-large4, all-roles-flash, all-roles-glm, all-roles-deepseek + ux-reviewer
   (5 spawns per round). Findings labeled VERIFIED (quoted) vs ASSUMPTION; severity + perspective
   tag; dismissed items need explicit rationale; corrections of prior rounds welcome.
4. After each round: main agent re-verifies every CRITICAL/HIGH against the repo source before
   writing the synthesis; synthesis written to REVIEW-roundN.md in this repo, committed+pushed.
5. After the final synthesis: matrix-verdict skill run on the model×perspective matrix and
   appended to the synthesis; all spawned agents confirmed idle (in-session agents archive with
   the session).
6. Runtime-test plan lives in the latest REVIEW-roundN.md; signing/runtime testing only after the
   CRITICAL/HIGH gate is green.
