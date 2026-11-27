# Task 12: Touch ID instead of typing the admin password (deferred)

## Description
Owner asked whether Bumpbar supports fingerprint (Touch ID). It does not: every sudo step goes through the askpass
helper and the in-app password prompt (D-004). Parked by the owner on 2026-11-28 ("not now"); no work started.

Findings so far (not yet tested):
- An in-app `LAContext` check alone cannot help: `sudo -A` needs the password itself, and a fingerprint check
  does not produce it.
- Option 1 (recommended): system-level `auth sufficient pam_tid.so` in `/etc/pam.d/sudo_local` (file absent on this
  Mac as of 2026-11-28). sudo would try Touch ID before calling the askpass helper; no password stored anywhere.
  System change: needs the owner's approval. Unknowns: whether the Touch ID sheet appears for sudo started by a
  menu bar app with no tty, and how many scans one run needs (brew and mas run as separate processes; no-tty sudo
  caches per parent).
- Option 2: password in the Keychain behind biometric access control. Reverses D-004 (no admin password at rest);
  raise with the owner and record a new decision before choosing it.

## Acceptance Criteria
- [ ] Owner picks an option (and approves the system change for option 1, or a new decision replacing D-004 for option 2)
- [ ] Spike on the real app: Touch ID sheet appears during a real update run; scans per run counted
- [ ] App changes needed after the spike (e.g. no password prompt when Touch ID succeeded, fallback to the prompt when it fails or is cancelled), with tests
- [ ] README/CLAUDE.md updated

## Handoff
- Done: question answered, options written down.
- Next step: wait for the owner to resume; start with the option 1 spike.
- Blockers / open questions: owner decision.

## Commits

## Completion Notes
