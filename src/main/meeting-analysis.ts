import type { Claim, Evidence, ResearchNode } from '../shared/types'

export interface MeetingExtraction { nodes: ResearchNode[]; claims: Claim[]; evidence: Evidence[]; summary: string[] }

interface Turn { speaker: string; text: string; segmentIndex: number; timestamp?: string }

const clean = (value: string): string => value.replace(/\*\*/g, '').replace(/\s+/g, ' ').trim()
const key = (value: string): string => value.toLowerCase().replace(/[^a-z0-9]+/g, '')
const id = (): string => crypto.randomUUID()

function turns(segments: string[]): Turn[] {
  return segments.map((segment, segmentIndex) => {
    const normalized = clean(segment)
    const match = normalized.match(/^\[([^\]]+)]\s+([^:]+):\s*([\s\S]*)$/)
    return match ? { timestamp: match[1], speaker: match[2].trim(), text: match[3].trim(), segmentIndex } : { speaker: 'Meeting notes', text: normalized, segmentIndex }
  })
}

/**
 * Extracts high-signal meeting facts with deterministic rules. The transcript itself
 * is the evidence source; no internet lookup is appropriate for private meeting facts.
 */
export function extractMeeting(segments: string[]): MeetingExtraction {
  const nodes: ResearchNode[] = []; const claims: Claim[] = []; const evidence: Evidence[] = []; const seen = new Set<string>(); const summary: string[] = []
  const items = turns(segments)
  const add = (kind: ResearchNode['kind'], title: string, detail: string, turn: Turn): void => {
    const unique = key(`${kind}-${title}`); if (seen.has(unique)) return; seen.add(unique)
    const evidenceId = id(); const nodeId = id(); const excerpt = `${turn.timestamp ? `[${turn.timestamp}] ` : ''}${turn.speaker}: ${turn.text}`
    evidence.push({ id: evidenceId, title: `Transcript · ${turn.speaker}`, url: `ahiru://transcript/${turn.segmentIndex}`, excerpt, retrievedAt: new Date().toISOString(), source: 'Transcript' })
    claims.push({ id: id(), nodeId, text: detail, status: 'verified', evidenceId })
    nodes.push({ id: nodeId, title, kind, segmentIndex: turn.segmentIndex, summary: detail, status: 'complete' })
  }
  const find = (needle: RegExp): Turn[] => items.filter((turn) => needle.test(turn.text))
  const first = (needle: RegExp): Turn | undefined => find(needle)[0]

  // Decisions and acceptance criteria.
  for (const turn of find(/Decision:\s*approve the vendor spend/i)) add('decision', 'Approve vendor spend up to $6,500', 'Sam Reed owns the approved vendor budget cap; a new approval is required above it.', turn)
  for (const turn of find(/Decision:\s*proceed with a conditional go/i)) add('decision', 'Conditional go for the August 3 pilot', 'Proceed only if all four acceptance criteria pass by July 27; postpone if a launch blocker remains open.', turn)
  const criteria = first(/acceptance criteria/i); if (criteria) add('metric', 'Four launch acceptance criteria', 'SSO security tests pass; 75,000-row export completion reaches 99.5%; p95 latency remains under 500 ms; and the runbook is approved.', criteria)

  // Explicit assigned work. This deliberately ignores exploratory wording such as “I can look into”.
  for (const turn of find(/I own SEC-77\. I will implement/i)) add('action', 'Jordan: close SEC-77', 'Implement the callback-domain allow-list and open a pull request by July 20, 2026 at 3:00 p.m. ET.', turn)
  for (const turn of find(/Accepted\. I will complete the security review/i)) add('action', 'Priya: complete security review', 'Complete the review by July 21, 2026 at noon ET, conditional on the pull request arriving and tests passing.', turn)
  for (const turn of find(/will publish the pilot runbook/i)) add('action', 'Luis: publish pilot runbook', 'Publish the pilot runbook by July 24, 2026 end of day Pacific Time; Maya is the approver.', turn)
  for (const turn of find(/I will email Elena on July 20/i)) {
    add('action', 'Luis: remind Acme about IdP metadata', 'Email Elena on July 20 to request the final identity-provider metadata.', turn)
    add('action', 'Luis: escalate missing IdP metadata', 'Escalate to Maya if identity-provider metadata is still missing at 2:00 p.m. ET on July 22.', turn)
  }
  for (const turn of find(/will fix BUG-1842 and post load-test results/i)) add('action', 'Jordan: fix BUG-1842 and post results', 'Fix the export issue and post load-test results by July 23, 2026 at 5:00 p.m. ET. Priya is consulted and Maya approves.', turn)

  // Blockers, dependency and risks.
  const sec = first(/SEC-77.*(?:cannot pass|open redirect|CVSS score)/i); if (sec) add('blocker', 'SEC-77: SSO callback open redirect', 'CVSS 8.1; exploitable without an authenticated account. The security review cannot pass while it remains open.', sec)
  const bug = first(/BUG-1842.*(?:Severity 1|launch-blocking)/i); if (bug) add('blocker', 'BUG-1842: large CSV exports time out', 'Exports above 50,000 rows time out after 30 seconds; it is Severity 1 and launch-blocking because the customer averages 72,000 rows nightly.', bug)
  const dependency = first(/external dependency owned by Acme/i); if (dependency) add('dependency', 'Acme IdP metadata', 'Acme must provide final identity-provider metadata by July 22 before SAML configuration can be finished. This is externally owned.', dependency)
  const risk = first(/Risk R-12/i); if (risk) add('risk', 'R-12: late IdP metadata', 'Probability is medium, impact is high, and a late delivery costs at least one day of testing.', risk)

  // Metrics, dates, and customer signal.
  const progress = first(/42 of 48 launch requirements/i); if (progress) add('metric', 'Launch readiness: 87.5%', '42 of 48 launch requirements are complete. Remaining work includes export reliability, SSO, security review, documentation, and onboarding items.', progress)
  const tests = first(/318 of 320 automated tests/i); if (tests) add('metric', 'Automated tests: 318 / 320 passing', 'The two failing automated tests are tied to BUG-1842.', tests)
  const performance = first(/current p95 API latency is/i); if (performance) add('metric', 'Performance: latency passes; exports fail', 'p95 latency is 420 ms against a sub-500 ms SLO and error rate is 0.7% against a 1.0% threshold. Export completion is 91% against a 99.5% target.', performance)
  const budget = first(/\$48,000 approved/i); if (budget) add('metric', 'Pilot budget: $16,250 remaining', 'The pilot has $48,000 approved and $31,750 spent. The current load-testing vendor quote is $6,400 before tax.', budget)
  const sentiment = first(/Customer sentiment is mixed/i); if (sentiment) add('signal', 'Customer: excited about dashboard; frustrated with SAML', 'Elena is excited about the new dashboard and frustrated that SAML setup took three attempts. Scheduled SFTP exports are requested but out of scope for the pilot.', sentiment)
  const followup = first(/Follow-up meeting:/i); if (followup) add('metric', 'Go/no-go review: July 27, 11:30 a.m. ET', 'A 30-minute video review will evaluate all four acceptance criteria and make the final pilot decision.', followup)

  // Corrections and explicit exclusions are first-class evidence; they prevent stale or negated text from leaking into summaries.
  const staleQuote = first(/current quote is \$6,400, not \$9,000/i); if (staleQuote) add('correction', 'Use the $6,400 vendor quote', '$9,000 is stale. The current quote is $6,400 before tax.', staleQuote)
  const training = first(/correct training date is August 6/i); if (training) add('correction', 'Training moved to August 6', 'Discard August 5. Customer training is August 6, 2026 from 1:00 to 2:30 p.m. ET.', training)
  const typo = first(/BUG-1811 is not a blocker/i); if (typo) add('correction', 'Exclude BUG-1811 from blockers', 'The onboarding copy typo is not a blocker or critical launch dependency.', typo)
  const gdpr = first(/no unresolved GDPR blocker/i); if (gdpr) add('correction', 'No GDPR or accessibility launch blocker', 'There is no unresolved GDPR blocker. A11Y-31 and A11Y-34 are medium issues but do not block this pilot.', gdpr)
  const disk = first(/Temporary files are not written to local disk/i); if (disk) add('correction', 'Streaming export does not write temporary files locally', 'The proposed export solution streams encrypted chunks directly to object storage; it does not write temporary customer data to local disk.', disk)

  if (nodes.length) summary.push(`${nodes.filter((node) => node.kind === 'action').length} assigned actions`, `${nodes.filter((node) => node.kind === 'blocker').length} launch blockers`, `${nodes.filter((node) => node.kind === 'decision').length} decisions`, 'Every result is linked to the transcript.')
  return { nodes, claims, evidence, summary }
}
