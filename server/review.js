// After-class review: key ideas grounded in what the professor actually said,
// the student's own marks lined up with the transcript, and one connection that is
// clearly labeled as Ahiru's inference. Quotes are checked against the transcript
// in code; anything that can't be found is relabeled, never shown as a quote.
import { json } from './llm.js';
import { segmentsForPrompt, formatTime, locateQuote } from './transcript.js';

const obj = (properties) => ({ type: 'object', properties, required: Object.keys(properties), additionalProperties: false });
const str = { type: 'string' };
const ids = { type: 'array', items: str };

export const REVIEW_SCHEMA = obj({
  summary: str,
  key_ideas: {
    type: 'array',
    items: obj({ title: str, explanation: str, quote: str, segment_ids: ids }),
  },
  marks: {
    type: 'array',
    items: obj({ mark_id: str, context: str, first_step: str }),
  },
  connection: obj({ title: str, explanation: str, segment_ids: ids }),
});

const SYSTEM = `You are Ahiru, helping a college student review a lecture they just attended. You are given the lecture transcript as numbered segments like "[s12 4:05] text", the student's own notes, and moments they marked during class.

Write a SHORT review the student will actually read in 3 minutes:
- summary: 1-2 plain sentences on what the lecture was about.
- key_ideas: the 3 to 5 ideas that matter most. For each: a short title; a 1-3 sentence explanation in your own words; "quote": a short EXACT quote (copied word for word, 6-25 words) from the transcript where the professor says it; "segment_ids": the segment id(s) that contain that quote. Never paraphrase inside "quote".
- marks: for EACH student mark, "mark_id" (as given), "context": one or two sentences on what the professor was saying at that moment (based on the transcript near that time), and "first_step": one small, concrete thing the student could think about or try to start untangling it. Do not fully answer their question; leave the thinking to them.
- connection: ONE interesting link the student might have missed: between two parts of this lecture that the professor didn't explicitly connect, or to an everyday phenomenon, a device, or a nearby topic. It must be something NEW: do not restate an analogy, example, or link the professor already made. Make it short and intriguing enough to be worth a rabbit hole. This is your inference, not something the professor said. "segment_ids" lists the parts of the lecture it builds on.

Be accurate. Never attribute to the professor anything that is not in the transcript.`;

export async function generateReview(lecture) {
  const marks = (lecture.marks || []).map((m) => `- ${m.id} at ${formatTime(m.t)} (${m.kind === 'lost' ? 'got lost' : 'question'}): ${m.text || '(no note)'}`);
  const user = `LECTURE: ${lecture.title}${lecture.course ? ` (${lecture.course})` : ''}

TRANSCRIPT:
${segmentsForPrompt(lecture.segments)}

STUDENT'S NOTES:
${lecture.notes?.trim() || '(none)'}

STUDENT'S MARKS:
${marks.join('\n') || '(none)'}`;

  const validate = (d) => {
    if (!d || typeof d !== 'object') return 'not an object';
    if (!Array.isArray(d.key_ideas) || !d.key_ideas.length) return 'missing key_ideas';
    if (!d.connection || typeof d.connection.explanation !== 'string') return 'missing connection';
    return null;
  };
  const { data, provider } = await json({ system: SYSTEM, user, schema: REVIEW_SCHEMA, validate });
  return { ...verifyReview(data, lecture), provider: provider.label, local: provider.local, createdAt: new Date().toISOString() };
}

// Check every claim of "the professor said X" against the transcript.
export function verifyReview(data, lecture) {
  const segs = lecture.segments;
  const known = new Set(segs.map((s) => s.id));
  const keyIdeas = (data.key_ideas || []).slice(0, 6).map((k) => {
    const cited = (k.segment_ids || []).filter((id) => known.has(id));
    const found = k.quote ? locateQuote(k.quote, segs, cited) : null;
    return {
      title: String(k.title || ''),
      explanation: String(k.explanation || ''),
      // A quote is only shown as the professor's words if we found it verbatim.
      quote: found ? String(k.quote) : null,
      unverifiedQuote: found ? null : k.quote || null,
      segmentIds: found || cited,
      provenance: found ? 'lecture-quote' : cited.length ? 'lecture-cited' : 'ahiru',
    };
  });
  const markIds = new Set((lecture.marks || []).map((m) => m.id));
  const marks = (data.marks || []).filter((m) => markIds.has(m.mark_id)).map((m) => ({ markId: m.mark_id, context: String(m.context || ''), firstStep: String(m.first_step || '') }));
  const c = data.connection || {};
  return {
    summary: String(data.summary || ''),
    keyIdeas,
    marks,
    connection: { title: String(c.title || ''), explanation: String(c.explanation || ''), segmentIds: (c.segment_ids || []).filter((id) => known.has(id)), provenance: 'ahiru-inferred' },
  };
}

// Which transcript segment was playing at time t (seconds)?
export function segmentAt(segments, t) {
  if (t == null) return null;
  let best = null;
  for (const s of segments) {
    if (s.start == null) continue;
    if (s.start <= t) best = s;
    else break;
  }
  return best;
}
