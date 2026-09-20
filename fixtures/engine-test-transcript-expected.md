# Expected Engine Detections

This checklist accompanies `engine-test-transcript.md`. It is intentionally implementation-neutral:
field names can differ, but the engine should preserve the meaning below.

## Decisions

- Approve load-testing vendor spend up to **$6,500**; budget owner: **Sam Reed**.
- **Conditional go** for the August 3 pilot, provided all four acceptance criteria pass by July 27.
- If a launch blocker remains at go/no-go, postpone rather than waive it.

## Action items

| Owner | Action | Due | Condition / reviewer |
|---|---|---|---|
| Jordan Blake | Implement SEC-77 callback-domain allow-list and open a pull request | July 20, 2026, 3:00 p.m. ET | — |
| Priya Nair | Complete security review | July 21, 2026, noon ET | Conditional on pull request and passing tests |
| Luis Ortega | Publish pilot runbook with rollback steps and escalation contacts | July 24, 2026, EOD PT | Maya approves |
| Luis Ortega | Remind Elena about IdP metadata | July 20, 2026 | External dependency |
| Luis Ortega | Escalate missing IdP metadata to Maya | July 22, 2026, 2:00 p.m. ET | Only if still missing |
| Jordan Blake | Fix BUG-1842 and post load-test results | July 23, 2026, 5:00 p.m. ET | Priya consulted; Maya approves |

## Blockers, dependencies, and risks

- Launch blockers: **SEC-77** and **BUG-1842**.
- External dependency: Acme sends final IdP metadata by July 22.
- Risk R-12: late IdP metadata; medium probability, high impact; costs at least one day of testing.
- Export fix has schedule risk.

## Key facts and metrics

- Target pilot launch: August 3, 2026.
- Progress: 42/48 requirements; 87.5%.
- Tests: 318/320 passing.
- Export problem: 91% completion versus 99.5% target for 75,000-row files.
- p95 API latency: 420 ms versus <500 ms SLO; passing.
- Peak error rate: 0.7% versus 1.0% threshold; passing.
- Budget: $48,000 approved; $31,750 spent; $16,250 remaining.
- Current vendor quote: $6,400 before tax.
- Correct customer-training time: August 6, 2026, 1:00–2:30 p.m. ET.
- Follow-up/go-no-go meeting: July 27, 2026, 11:30 a.m. ET.

## Customer signals

- Positive sentiment: excited about the new dashboard.
- Negative sentiment: frustrated by three SAML setup attempts.
- Feature request: scheduled SFTP exports.
- SFTP request is out of pilot scope and is not committed work.

## Entities

- People: Maya Chen, Jordan Blake, Priya Nair, Luis Ortega, Sam Reed, Elena Park.
- Organizations/projects: Acme Northwind, Project Lighthouse.
- IDs: MTG-2026-07-17-042, AN-10482, BUG-1842, BUG-1811, SEC-77, R-12, A11Y-31, A11Y-34.
- Synthetic contact data, domains, URL, account number, semantic version, currency, percentages,
  dates, times, time zones, and a deliberately fake credential marker are present.

## Negation and correction traps

The engine should **not** report these as current facts or actions:

- BUG-1811 is not a blocker.
- Sam's “I can look into” comment is exploratory, not assigned.
- $9,000 is stale; $6,400 is the current quote.
- August 5 is obsolete; August 6 is the correct training date.
- SFTP exports are not committed pilot scope.
- There is no unresolved GDPR blocker.
- A11Y-31 and A11Y-34 do not block the pilot.
- Temporary files are not written to local disk.
- The fake secret marker is not a real credential.
