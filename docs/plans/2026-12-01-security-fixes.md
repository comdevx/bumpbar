# Security fixes: badge, notification, details

Date: 2026-12-01. Status: approved by the owner 2026-12-01 (decision D-014, task 16).
Mockup: `docs/mockups/menu.html` frames 16A-16W (`docs/mockups/security/*.png`), approved 2026-12-01 with the
inline details variant (16I/16J/16T/16U/16V) and the no-badge option for unknown severity (16R). The overlay
popover frames (16C/16D/16E/16K/16N/16P) are rejected alternatives; 16E is superseded by 16R.
Reviews: jobs-review intake (Merge), mockup rounds 1 and 2 (Rework, fixes applied; open items decided by the owner).

## Approved changes to the design below (2026-12-01, these win over older text in this file)
- Details expand inline under the row (like "N major updates"); the whole row toggles; one open at a time; not
  persisted; heading "Fixes N vulnerabilities"; the id is the link; no "Fixed in" line; no inner height cap.
- uv severity: GitHub advisory database queried by name + installed version
  (`GET https://api.github.com/advisories?ecosystem=pip&affects=<name>@<version>&per_page=100`), which returns
  severity, CVSS, first patched version. PyPI per-version `vulnerabilities` is the cross-check: an advisory there
  with no GHSA alias that GitHub did not return gets its severity from NVD by CVE id
  (`GET https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=<CVE>`, CVSS v3.1/v4 baseSeverity). Still unknown,
  or lookup failed -> no badge. GitHub rate limit (60/h unauthenticated, shared with the release lookup): on 403/429
  keep the previous advisories for that source.
- Links are built from validated ids, never taken from payloads: GHSA -> `https://github.com/advisories/<id>`,
  CVE -> `https://nvd.nist.gov/vuln/detail/<id>`, PYSEC -> `https://osv.dev/vulnerability/<id>`, macOS ->
  `https://support.apple.com/en-us/100100`. One id shown per advisory: CVE if present, else GHSA, else PYSEC.
- Capsule = highest severity (CRITICAL red, HIGH dark orange, own token), "SECURITY" only on macOS. Sort: severity,
  then name. Major security rows show "· major" in the version line. RESTART capsule neutral grey and
  "Software Update" (was "Open Software Update") on every macOS row, including frames 1-15 and their specs.
- Notification: title "N security fixes" (macOS only: "Security-only macOS release"), body "next, serve · 9 other
  updates" (more than 2 names: "next, pm2 and 4 more"); a check with no new advisory uses the normal title.

## Goal

When an update Bumpbar already lists closes a published vulnerability in the installed
version, mark the row SECURITY, move it to the top of the popover, say so in the existing
notification, and let the owner open the advisory details from the row.

## Owner decisions (2026-12-01)

- Scope: the packages Bumpbar already checks. npm/pnpm globals and uv tools have data;
  Homebrew, App Store and rustup have no vulnerability data source and are not covered.
- Data sources: only servers the app already contacts on every check. npm/pnpm: the npm
  registry bulk advisory endpoint (`POST https://registry.npmjs.org/-/npm/v1/security/advisories/bulk`,
  the one `npm audit` uses). uv: PyPI per-version JSON (`https://pypi.org/pypi/<name>/<version>/json`,
  field `vulnerabilities`). New data leaving the Mac: the installed version of each package.
  Always on, no setting. OSV.dev rejected (adds Google as a new party).
- Severity: only high and critical get the badge and the notification.
- macOS: kept. A macOS item is marked SECURITY when its title/version marks it as a
  security-only release (Background Security Improvement / Rapid Security Response, version
  with a letter suffix like `26.3.1 (a)`). Details = a link to Apple's security releases page.
- Details: in the app, with a link to the original advisory.
- Placement: security rows move to the top of the list. Update rules do not change: a major
  npm/pnpm row still updates only on its own (D-013), macOS stays notify only (D-005).

## Behaviour (from the intake review, owner choices applied)

1. Badge rule (npm/pnpm/uv): the installed version is inside an advisory's vulnerable range AND
   the offered version is outside it AND severity is high or critical. Otherwise no badge.
   Vulnerable without an update: no row (not `npm audit`). Withdrawn advisories are ignored.
2. "Security fixes N" group at the top of the popover, always expanded, never behind a
   collapsed group, "N major updates" or "Show N more". The version line names the source
   ("npm · 13.1.2 → 16.4.6"). Rows keep their own action (Update, major single Update, or
   Open Software Update for macOS). The source group count drops by the moved rows.
3. The SECURITY capsule takes the row's single badge slot (wins over MAJOR) and is the only new
   control. Click opens the details.
4. Details: a transient popover attached to the badge: heading "next 13.1.2 → 16.4.6 fixes 3
   known vulnerabilities"; per advisory the ids + severity on one line, summary clamped to 2
   lines, "Fixed in x · View advisory"; scrolls when long. No Update button in it. macOS: one
   line plus "Apple security releases". Fallback if the nested popover steals key from or
   closes the MenuBarExtra window (checked on the real window via Accessibility): expand the
   details inline under the row, like the "N major updates" row.
5. Notification: the existing one-per-check notification leads with security fixes
   ("2 security fixes · next, playwright · 12 more updates"). Each advisory id (macOS: each
   security item label) is notified once, persisted. Obeys "Notify when new updates appear".
   Click opens the popover (existing behaviour, now covered by a test).
6. A failed advisory lookup shows no badge and logs at debug level only; the app never claims
   "no vulnerabilities". The previous advisories are kept until a check finishes.
7. `last-results.json` carries the advisories (badge survives relaunch). QA and demo launches
   never call the advisory endpoints.

## Superseded proposal: uv severity (kept for history; see the approved changes above)

PyPI's `vulnerabilities` field has no severity, so "high and critical only" cannot be applied
to uv tools from PyPI alone. Proposal: for a uv advisory that passes the version rule and has a
GHSA alias, read its severity from GitHub's advisory database
(`GET https://api.github.com/advisories/<GHSA id>`, unauthenticated; GitHub is already
contacted on every check for the release lookup, D-012). Usually 0-2 calls per check. No GHSA
alias or lookup failed: show the badge with "Severity unknown" (a missed critical is worse
than one extra badge). Rejected: OSV.dev (owner rejected the new party); badging every uv
advisory (breaks the high/critical rule).

## Technical design

- Core (`BumpbarCore`):
  - `SecurityAdvisory` model: ids (primary + aliases), severity (`low|moderate|high|critical|unknown`),
    summary (plain text, length-capped), fixed version or vulnerable range, advisory URL.
  - `UpdateItem` gains `advisories: [SecurityAdvisory]` (Codable with a default, so old
    `last-results.json` still loads).
  - `AdvisoryFetcher` port with a real `URLSession` implementation (ephemeral, like
    `GitHubReleaseFetcher`) and stubs for tests. npm: one bulk POST per check for all npm+pnpm
    items with an update (name -> [installed version]). uv: one GET per uv item with an update.
  - `AdvisoryPolicy` (pure): semver range matching for npm ranges (`<2.0.0`, `>=4.0.0 <4.17.21`,
    `||`), PEP 440 comparison for PyPI `fixed_in`, the badge rule, the severity filter,
    withdrawn handling. Reuses `Version.swift` where it fits.
  - macOS: `softwareupdate -l` parser marks security-only releases. Spike first: run
    `softwareupdate -l` and `softwareupdate -l --include-config-data` on this Mac (read-only)
    to see whether security-only releases appear in the plain listing.
    Spike result 2026-12-01: this Mac (26.7.3) has no security-only release pending; both
    commands list only `macOS 27.2.1`, so the real title format could not be observed.
    Detection is built from Apple's naming (`26.3.1 (a)`, "Background Security Improvement",
    "Rapid Security Response") with fixture tests; it stays unverified on a real release
    until Apple ships one, and a regular point release is never badged.
  - Advisory lookup runs after the source checks, inside the same check; its failure never
    fails a source.
- UI (`BumpbarUI`): security group in `PopoverState` grouping, SECURITY badge, details popover,
  notification copy in `NewItems.message`, notified-id set persisted next to `last-results.json`.
  `--qa-open popover-state=security|security-major|security-details` with fixture advisories.
- Advisory URLs: only `https://github.com/advisories/GHSA-...`, `https://osv.dev/vulnerability/...`,
  `https://nvd.nist.gov/vuln/detail/CVE-...` and Apple's security releases page are ever opened;
  anything else shows the ids without a link.

## Threats and abuse cases (each becomes a test)

- Advisory text is untrusted (registry/PyPI content): rendered as plain text, control
  characters stripped, summary capped; never interpreted as Markdown links.
- A malicious or odd URL in an advisory (`javascript:`, `file:`, lookalike host
  `github.com.evil.io`, `http://`): not opened, no link shown.
- Huge response or thousands of advisories: response size cap, per-item cap with "and N more".
- Garbage versions/ranges (`*`, empty, prerelease, `>=0`): no crash; unparseable range = no badge,
  logged.
- Package names reach a URL path (PyPI) and a JSON body (npm): only names that already passed
  `NameValidator`, percent-encoded.
- Offline / timeout / 5xx / rate limited (GitHub 60/h): no badge change for that source, previous
  advisories kept, debug log only, check still completes.
- Clock or check repeated quickly: an advisory id is notified once across checks and relaunches.
- QA and demo launches: no network call (wiring test like `ReleaseLookupWiringTests`).

## Tests

- Unit: range matching and PEP 440 tables, badge rule incl. severity filter and withdrawn,
  parsers on recorded real payloads (captured from public packages: `ms@0.7.0`, `lodash@4.17.15`,
  `requests@2.19.0`), macOS title detection, notification copy and once-per-id dedupe,
  grouping (security group first, counts, majors leave the collapsed row, filter).
- Wiring: the checker calls the advisory fetcher after sources; QA/demo never do; notification
  click opens the popover.
- Integration (`BUMPBAR_INTEGRATION=1`): real npm bulk endpoint and real PyPI JSON with the
  public packages above.
- UI: render tests per new frame, fidelity gate 0 FAIL with the new frames (light and dark),
  real window frames via Accessibility for the details popover (key, anchoring, right edge),
  jobs-review ship checkpoint on the real app.

## Steps

1. Mockup frame 16 (states: security group with a safe row + a major row, details popover with
   1 and many advisories, long summary, uv "Severity unknown", macOS security row, many-items
   pile-up, notification copy; light and dark). Jobs review mockup checkpoint, then owner.
2. Spike: macOS listing of security-only releases (done, see above).
3. Core: models, fetcher, policy, parsers, tests.
4. UI: grouping, badge, details, notification, QA states, render + fidelity.
5. Real-app verification, jobs-review ship, test-integrity audit.
6. Release as 0.4.0 (feature = minor) when the owner asks.
