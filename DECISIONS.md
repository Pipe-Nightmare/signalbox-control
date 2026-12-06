# Signalbox Control — Decisions

This records product direction supplied in the 2026-12-05 Signalbox request and retained
in the canonical architecture. These are summaries of that direction, not invented quotes,
new rulings or evidence of implementation. No open ruling blocks this cut.

## D-01 · Where does control live? — RESOLVED

**RESOLVED 2026-12-05 — recorded design scope:** the Studio hosts native Control and its persistent
per-user service; additional Macs run Worker. Core is a separate shared contract repo.
Existing lease/verifier adapters stay in `claude-config`. A web dashboard and migration of
queue ownership were excluded because the request retains native apps and existing runners.

## D-02 · Who owns verification proof? — RESOLVED

**RESOLVED 2026-12-05 — recorded design scope:** build once on the Studio; remote Macs execute eligible
unit partitions first and return evidence. The Studio verifier alone validates the full
gate. Worker-generated pass stamps and remote compilation are excluded because they change
the existing gate authority and requested capacity model. Simulator UI is a separately
proved second phase; macOS pointer UI and physical-device work remain with their host.

## D-03 · Can closing the dashboard stop jobs? — RESOLVED

**RESOLVED 2026-12-05 — recorded design scope:** closing/quitting the UI leaves its per-user service and
owned jobs running. Explicit drain/stop has its own lifecycle. A window-owned scheduler is
excluded because closing the app must not interrupt verification. This promises no pre-login
execution, OS permission bypass or weakened security settings.

## D-04 · Where is the public project hosted? — RESOLVED

**RESOLVED 2026-12-06 by Greg:** move Signalbox from GitLab to public GitHub
repositories owned by Pipe Nightmare (`Pipe-Nightmare`). Preserve the three repository
owners and their existing histories. GitHub becomes authoritative; the private GitLab
repositories remain recovery copies. Local Git operations use the authorised SSH account.
This supersedes the earlier private-hosting direction without changing construction,
verification, installation or product-acceptance requirements.
