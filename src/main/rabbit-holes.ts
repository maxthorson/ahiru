import type { ResearchNode } from '../shared/types'

const id = (): string => crypto.randomUUID()
const normalize = (value: string): string => value.toLowerCase().replace(/[^a-z0-9]+/g, '')
const clean = (value: string): string => value.replace(/\*\*/g, '').replace(/\s+/g, ' ').trim()

const phrases: Array<{ title: string; pattern: RegExp }> = [
  { title: 'SFTP', pattern: /\bSFTP\b/i }, { title: 'FTP', pattern: /\bFTP\b/i },
  { title: 'SAML', pattern: /\bSAML\b/i }, { title: 'Single sign-on', pattern: /\bsingle sign-on\b/i },
  { title: 'Open redirect', pattern: /\bopen redirect\b/i }, { title: 'Identity provider', pattern: /\b(?:identity-provider|identity provider|IdP)\b/i },
  { title: 'Callback allow-list', pattern: /\b(?:callback-domain|callback domain|allow-list)\b/i },
  { title: 'CVSS', pattern: /\bCVSS\b/i }, { title: 'CSV', pattern: /\bCSV\b/i },
  { title: 'Data streaming', pattern: /\bstream(?:ing)? (?:the )?(?:export|file)\b/i },
  { title: 'Object storage', pattern: /\bobject storage\b/i }, { title: 'p95 latency', pattern: /\bp95 (?:API )?latency\b/i },
  { title: 'GDPR', pattern: /\bGDPR\b/i }, { title: 'SOC 2', pattern: /\bSOC 2\b/i },
  { title: 'Bernoulli’s principle', pattern: /\bBernoulli(?:’s|'s)? principle\b/i },
  { title: 'Airfoil', pattern: /\bairfoil\b/i },
]

const excludedAcronyms = new Set(['AM', 'AN', 'BUG', 'EOD', 'ET', 'ID', 'MTG', 'PM', 'PT', 'SEC'])

/** Finds terms that invite exploration, preserving their first transcript anchor. */
export function extractRabbitHoles(segments: string[], limit = 8): ResearchNode[] {
  const found: ResearchNode[] = []; const seen = new Set<string>()
  const add = (title: string, segmentIndex: number): void => {
    const canonical = normalize(title); if (!canonical || seen.has(canonical) || found.length >= limit) return
    seen.add(canonical); const excerpt = clean(segments[segmentIndex] ?? '').slice(0, 190)
    found.push({ id: id(), title, kind: 'concept', segmentIndex, depth: 0, summary: `Mentioned in the transcript: “${excerpt}${excerpt.length === 190 ? '…' : ''}”`, status: 'queued' })
  }
  for (const phrase of phrases) { const index = segments.findIndex((segment) => phrase.pattern.test(segment)); if (index >= 0) add(phrase.title, index) }
  for (let segmentIndex = 0; segmentIndex < segments.length && found.length < limit; segmentIndex += 1) {
    for (const match of clean(segments[segmentIndex]!).matchAll(/\b(?:[A-Z]{2,6}|IdP)\b/g)) {
      const acronym = match[0]!; if (!excludedAcronyms.has(acronym)) add(acronym, segmentIndex)
    }
  }
  if (!found.length) {
    const pattern = /\b([A-Za-z][\w’'-]{2,30}(?:\s+[A-Za-z][\w’'-]{2,30}){0,2}\s+(?:principle|theory|law|effect|paradox|equation|model))\b/gi
    segments.forEach((segment, segmentIndex) => { for (const match of segment.matchAll(pattern)) add(match[1]!.replace(/[.,;:!?]+$/, ''), segmentIndex) })
  }
  if (!found.length && segments[0]) for (const word of clean(segments[0]).match(/\b[A-Za-z]{6,}\b/g)?.slice(0, 3) ?? []) add(word, 0)
  return found
}

/** A small, explainable curiosity graph. Search results can add to this later; these links work offline. */
export function followUps(topic: string): string[] {
  const key = normalize(topic)
  const map: Record<string, string[]> = {
    sftp: ['File Transfer Protocol', 'SSH', 'FTPS'], ftp: ['File Transfer Protocol', 'SFTP', 'FTPS'],
    saml: ['Single sign-on', 'Identity provider', 'OpenID Connect'], singlesignon: ['SAML', 'OpenID Connect', 'OAuth 2.0'],
    identityprovider: ['SAML', 'Identity provider metadata', 'OpenID Connect'],
    openredirect: ['OAuth 2.0', 'Redirect URI', 'Web security'], callbackallowlist: ['Redirect URI', 'Domain allow-list', 'OAuth 2.0'],
    cvss: ['Common Vulnerability Scoring System', 'CVSS metrics', 'Security vulnerability'],
    csv: ['Comma-separated values', 'Data streaming', 'ETL'], datastreaming: ['Streaming algorithm', 'Backpressure', 'Object storage'],
    objectstorage: ['Amazon S3', 'Data encryption', 'Cloud storage'], p95latency: ['Percentile', 'Service-level objective', 'Performance testing'],
    gdpr: ['Data protection', 'Personally identifiable information', 'Data processing agreement'], soc2: ['SOC 2', 'Security controls', 'Compliance audit'],
    bernoullisprinciple: ['Fluid dynamics', 'Venturi effect', 'Airfoil'], airfoil: ['Lift (force)', 'Fluid dynamics', 'Angle of attack'],
  }
  return map[key] ?? []
}

/** Pulls potentially useful technical terms out of the first source passage. */
export function discoverFromExcerpt(excerpt: string, currentTopic: string): string[] {
  const sample = excerpt.slice(0, 400); const current = normalize(currentTopic); const found: string[] = []
  const add = (value: string): void => { const title = value.replace(/\s+/g, ' ').trim(); const key = normalize(title); if (title.length >= 3 && key !== current && !found.some((item) => normalize(item) === key)) found.push(title) }
  for (const match of sample.matchAll(/\b(?:[A-Z]{2,8}|SSH2|OAuth 2\.0|OpenID Connect)\b/g)) add(match[0]!)
  const phrasePattern = /\b([A-Z][A-Za-z0-9-]*(?:\s+[A-Z]?[A-Za-z0-9-]*){0,4}\s+(?:Protocol|System|Standard|Framework|Algorithm|Model|Service|Interface|Suite|Specification|Architecture))\b/g
  for (const match of sample.matchAll(phrasePattern)) add(match[1]!)
  const signals: Array<[RegExp, string]> = [
    [/\bFile Transfer Protocol\b/i, 'File Transfer Protocol'], [/\bsecure channel\b/i, 'Secure channel'], [/\bauthentication\b/i, 'Authentication'], [/\bauthorization\b/i, 'Authorization'],
    [/\bencrypt(?:ion|ed)?\b/i, 'Encryption'], [/\bredirect URI\b/i, 'Redirect URI'], [/\bMIME type\b/i, 'MIME type'],
    [/\bRFC\b/i, 'Request for Comments'], [/\bmetadata\b/i, 'Metadata'], [/\bvulnerabilit/i, 'Security vulnerability'],
  ]
  for (const [pattern, title] of signals) if (pattern.test(sample)) add(title)
  return found.slice(0, 4)
}

export const canonicalTopic = normalize
