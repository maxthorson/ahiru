import { test } from 'node:test';
import assert from 'node:assert/strict';
import os from 'node:os';
import fs from 'node:fs';
import path from 'node:path';

process.env.AHIRU_DATA = fs.mkdtempSync(path.join(os.tmpdir(), 'ahiru-test-'));
const { parseTranscript, locateQuote } = await import('../server/transcript.js');
const { verifyReview } = await import('../server/review.js');
const { createPlanSplitter, preTurn, postTurn, strikes, directive, checkCitations } = await import('../server/tutor.js');
const { SAMPLE } = await import('../server/sample/index.js');

test('parses the sample VTT into timestamped segments', () => {
  const t = parseTranscript(SAMPLE.vtt());
  assert.equal(t.format, 'vtt');
  assert.ok(t.hasTimes);
  assert.ok(t.segments.length >= 15, `got ${t.segments.length}`);
  assert.equal(t.segments[0].id, 's1');
  assert.equal(t.segments[0].start, 2);
});

test('parses SRT, bracketed timestamps, Otter-style and plain text', () => {
  const srt = parseTranscript('1\n00:00:01,000 --> 00:00:04,000\nHello there.\n\n2\n00:00:05,000 --> 00:00:09,500\nCurrent is a rate.\n');
  assert.equal(srt.format, 'srt');
  assert.equal(srt.segments[0].start, 1);
  const br = parseTranscript('[00:00:05] First idea here.\n[00:01:10] Second idea here.\n[00:02:00] Third.');
  assert.equal(br.format, 'timestamped');
  assert.equal(br.segments.at(-1).start, 120);
  const otter = parseTranscript('Professor  0:05\nToday we do circuits.\n\nProfessor  1:12\nCurrent is the same in series.\n');
  assert.equal(otter.format, 'timestamped');
  assert.equal(otter.segments[0].start, 5);
  const plain = parseTranscript('Current is a rate. It is charge per time. Voltage is energy per charge.');
  assert.equal(plain.format, 'plain');
  assert.equal(plain.hasTimes, false);
});

test('only verbatim quotes are shown as the professor’s words', () => {
  const lecture = { segments: parseTranscript(SAMPLE.vtt()).segments, marks: [] };
  const real = 'The current is the same everywhere in a series loop.';
  assert.ok(locateQuote(real, lecture.segments));
  const r = verifyReview(
    {
      summary: 's',
      key_ideas: [
        { title: 'A', explanation: 'x', quote: real, segment_ids: ['s999'] },
        { title: 'B', explanation: 'y', quote: 'Resistors eat electrons for breakfast.', segment_ids: ['s3'] },
      ],
      marks: [],
      connection: { title: 'c', explanation: 'e', segment_ids: ['s1', 'nope'] },
    },
    lecture,
  );
  assert.equal(r.keyIdeas[0].provenance, 'lecture-quote');
  assert.ok(r.keyIdeas[0].segmentIds.length >= 1 && !r.keyIdeas[0].segmentIds.includes('s999'));
  assert.equal(r.keyIdeas[1].quote, null);
  assert.equal(r.keyIdeas[1].provenance, 'lecture-cited');
  assert.deepEqual(r.connection.segmentIds, ['s1']);
  assert.equal(r.connection.provenance, 'ahiru-inferred');
});

test('plan splitter separates plan from streamed text, even across chunk boundaries', () => {
  let plan;
  let text = '';
  const s = createPlanSplitter({ onPlan: (p) => (plan = p), onText: (t) => (text += t) });
  const full = '<plan>\n{"student_state":"didnt_click","approach":"prediction","fresh_problem":false}\n</plan>\nImagine more charge...';
  for (let i = 0; i < full.length; i += 7) s.push(full.slice(i, i + 7));
  s.end();
  assert.equal(plan.approach, 'prediction');
  assert.equal(text, 'Imagine more charge...');

  let plan2 = 'unset';
  let text2 = '';
  const s2 = createPlanSplitter({ onPlan: (p) => (plan2 = p), onText: (t) => (text2 += t) });
  s2.push('Sure! Here is a hint.');
  s2.end();
  assert.equal(plan2, null);
  assert.equal(text2, 'Sure! Here is a hint.');
});

function fakeThread() {
  return { id: 't1', messages: [], approaches: [], evidence: [] };
}
const say = (t, role, extra = {}) => {
  const m = { id: `${role[0]}${t.messages.length}`, role, text: 'x', at: 'now', ...extra };
  t.messages.push(m);
  return m;
};

test('two failed explanations trigger the prerequisite / break / TA offer', () => {
  const t = fakeThread();
  say(t, 'user');
  let a = say(t, 'assistant', { plan: { approach: 'equation', student_state: 'starting' } });
  postTurn(t, { assistantMsg: a });
  say(t, 'user', { signal: 'didnt_click' });
  preTurn(t, { signal: 'didnt_click' });
  assert.equal(strikes(t), 1);
  assert.match(directive(t, { signal: 'didnt_click' }), /Reframe/);
  a = say(t, 'assistant', { plan: { approach: 'analogy', student_state: 'didnt_click' } });
  postTurn(t, { assistantMsg: a, signal: 'didnt_click' });
  say(t, 'user', { signal: 'didnt_click' });
  preTurn(t, { signal: 'didnt_click' });
  assert.equal(strikes(t), 2);
  assert.match(directive(t, { signal: 'didnt_click' }), /offer the three options/);
});

test('"makes sense" is weak evidence; solving a fresh problem proposes a memory', () => {
  const t = fakeThread();
  say(t, 'user');
  let a = say(t, 'assistant', { plan: { approach: 'prediction', student_state: 'starting', fresh_problem: false } });
  postTurn(t, { assistantMsg: a });
  say(t, 'user');
  // Model claims "solved independently" but no fresh problem was posed -> downgraded.
  a = say(t, 'assistant', { plan: { approach: 'check_in', student_state: 'solved_fresh_independently', fresh_problem: true, topic: 'series current' } });
  assert.equal(postTurn(t, { assistantMsg: a }), null);
  assert.equal(a.plan.student_state, 'solved_with_help');
  say(t, 'user');
  a = say(t, 'assistant', { plan: { approach: 'check_in', student_state: 'said_understood', fresh_problem: true } });
  assert.equal(postTurn(t, { assistantMsg: a }), null);
  say(t, 'user');
  a = say(t, 'assistant', { plan: { approach: 'check_in', student_state: 'solved_fresh_independently', fresh_problem: false, topic: 'series current', memory_note: 'Predicting where charge would pile up helped you.' } });
  const proposal = postTurn(t, { assistantMsg: a });
  assert.ok(proposal);
  assert.equal(proposal.evidence, 'solved_fresh');
  assert.equal(proposal.approach, 'prediction');
  assert.deepEqual(t.evidence.map((e) => e.kind), ['solved_with_help', 'said_understood', 'solved_fresh']);
  assert.equal(t.approaches[0].outcome, 'helped');
});

test('citations to segments that do not exist are removed', () => {
  const lecture = { segments: [{ id: 's1' }, { id: 's2' }] };
  const r = checkCitations('Per the lecture [s2], and also [s40].', lecture);
  assert.equal(r.text, 'Per the lecture [s2], and also .');
  assert.deepEqual(r.refs, ['s2']);
});

test('a reframe that reuses a failed approach is rejected', async () => {
  const { reframeViolation } = await import('../server/tutor.js');
  const t = fakeThread();
  say(t, 'user');
  const a = say(t, 'assistant', { plan: { approach: 'counterexample', student_state: 'starting' } });
  postTurn(t, { assistantMsg: a });
  say(t, 'user', { signal: 'didnt_click' });
  preTurn(t, { signal: 'didnt_click' });
  assert.match(reframeViolation(t, { approach: 'counterexample' }, 'didnt_click'), /MUST use one of/);
  assert.match(reframeViolation(t, { approach: 'check_in' }, 'didnt_click'), /MUST/);
  assert.equal(reframeViolation(t, { approach: 'prediction' }, 'didnt_click'), null);
  assert.equal(reframeViolation(t, { approach: 'counterexample' }, null), null);
});
