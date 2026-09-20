import { readFile } from 'node:fs/promises'
import { describe, expect, it } from 'vitest'
import { extractMeeting } from './meeting-analysis'
import { discoverFromExcerpt, extractRabbitHoles, followUps } from './rabbit-holes'

const fixture = new URL('../../fixtures/engine-test-transcript.md', import.meta.url)
const split = (text: string): string[] => text.split(/\n\s*\n/).map((value) => value.replace(/\s+/g, ' ').trim()).filter(Boolean)

describe('meeting transcript extractor', () => {
  it('captures the Lighthouse launch meeting without turning corrections into facts', async () => {
    const result = extractMeeting(split(await readFile(fixture, 'utf8')))
    const titles = result.nodes.map((node) => node.title)
    expect(titles).toEqual(expect.arrayContaining([
      'Approve vendor spend up to $6,500', 'Conditional go for the August 3 pilot',
      'Jordan: close SEC-77', 'Priya: complete security review', 'Luis: publish pilot runbook',
      'Luis: remind Acme about IdP metadata', 'Luis: escalate missing IdP metadata', 'Jordan: fix BUG-1842 and post results',
      'SEC-77: SSO callback open redirect', 'BUG-1842: large CSV exports time out', 'Acme IdP metadata', 'R-12: late IdP metadata',
      'Launch readiness: 87.5%', 'Automated tests: 318 / 320 passing', 'Performance: latency passes; exports fail', 'Pilot budget: $16,250 remaining',
      'Customer: excited about dashboard; frustrated with SAML', 'Use the $6,400 vendor quote', 'Training moved to August 6', 'No GDPR or accessibility launch blocker',
    ]))
    expect(result.nodes.find((node) => node.title === 'Exclude BUG-1811 from blockers')?.summary).toMatch(/not a blocker/i)
    expect(result.nodes.every((node) => result.claims.some((claim) => claim.nodeId === node.id && claim.status === 'verified'))).toBe(true)
    expect(result.evidence.every((source) => source.source === 'Transcript' && source.excerpt.length > 30)).toBe(true)
  })

  it('starts curiosity trails from acronyms and technical phrases, then expands them', async () => {
    const segments = split(await readFile(fixture, 'utf8'))
    const roots = extractRabbitHoles(segments, 12).map((node) => node.title)
    expect(roots).toEqual(expect.arrayContaining(['SFTP', 'SAML', 'Single sign-on', 'Open redirect', 'CVSS', 'CSV', 'Data streaming', 'Object storage']))
    expect(followUps('SFTP')).toEqual(expect.arrayContaining(['File Transfer Protocol', 'SSH', 'FTPS']))
    expect(followUps('SAML')).toEqual(expect.arrayContaining(['Single sign-on', 'Identity provider', 'OpenID Connect']))
    expect(discoverFromExcerpt('The SSH File Transfer Protocol provides secure file transfer functionality over the SSH2 protocol suite.', 'SFTP')).toEqual(expect.arrayContaining(['SSH', 'SSH2', 'File Transfer Protocol']))
  })
})
