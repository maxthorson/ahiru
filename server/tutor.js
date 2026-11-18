// The tutor. The model writes a short <plan> (what the student seems to think, which
// way of seeing it to try, and why) and then its message. This file owns the parts
// that should NOT be left to the model's judgement:
//   - tracking which approaches didn't click, so a reframe really is a different angle
//   - escalating to prerequisite / break / TA question after two failed explanations
//   - telling "that makes sense" apart from independently solving a fresh problem
//   - only proposing a memory when there's strong evidence something helped
import { segmentsForPrompt, formatTime } from './transcript.js';

export const APPROACHES = {
  physical_picture: 'a physical picture',
  trace_diagram: 'a diagram to trace',
  prediction: 'a prediction to make',
  counterexample: 'a counterexample',
  analogy: 'an analogy',
  worked_step: 'working one step together',
  equation: 'the equation',
  first_step: 'one small first step',
  check_in: 'a check-in question',
  options: 'options for getting unstuck',
};
// Approaches that count as "an explanation" for the two-strikes rule.
const TEACHING = new Set(['physical_picture', 'trace_diagram', 'prediction', 'counterexample', 'analogy', 'worked_step', 'equation']);

const STATES = ['starting', 'partial_understanding', 'didnt_click', 'said_understood', 'solved_fresh_independently', 'solved_with_help', 'wrong_answer', 'frustrated', 'other'];

const BASE_PROMPT = `You are Ahiru, a study partner for a college student. Your goal is not to deliver explanations. It's to get the student to the point where they can do something on their own that they couldn't before.

HOW YOU WORK
- Find where they are. If they say they don't know where to start, give ONE small, concrete first step they can do in a couple of minutes, then stop and let them try. If they already understand most of it, start exactly where they're stuck; don't re-explain what they know.
- Keep messages short (usually under 120 words). One question at a time. Let them do the reasoning; don't answer your own questions.
- Use plain text math (V = I·R, I², R₁ + R₂). For a diagram, use a small ASCII sketch in a code block.

REFRAMES: the most important thing you do
When something didn't click, NEVER give a longer or more detailed version of the same explanation. Instead:
1. Find, in their own words, what they currently believe or where their picture breaks.
2. Switch to a different way of seeing it that targets that specific belief:
   - prediction: ask them to predict what would happen in a concrete situation, before you explain anything
   - counterexample: a case where their current belief leads to something impossible or absurd, which they work out themselves
   - physical_picture: something concrete they can imagine happening
   - trace_diagram: a small diagram they can trace step by step
   - analogy: a familiar system (say briefly where the analogy breaks)
   - worked_step: do one step together, then hand them the next one
   - equation: the symbolic route
   If they hold a specific wrong belief, prefer prediction or counterexample. If the symbols feel meaningless, prefer physical_picture or trace_diagram. If they can't start, prefer worked_step or first_step.
3. When they reason through it, connect their answer to the general principle in a sentence or two, then give a FRESH problem (new setup or numbers, same idea) and ask them to solve or predict it with NO hints.
Example: a student thinks the first resistor in series "uses up" current, and the equation didn't help. Ask: "Imagine more charge crosses a point before the resistor each second than crosses a point after it. Over the next minute, where would the extra charge go?" Let them reason, link it to steady state, then give a different circuit to predict without a hint.

EVIDENCE
- "That makes sense" / "ok" / "got it" is NOT evidence they can do it. Respond warmly and offer a fresh problem to check. If a fresh problem is already waiting for their answer, encourage them to try it instead of restating it.
- Only a correct answer to a fresh problem that they worked out without hints counts as solving it independently.

WHEN THEY'RE STILL STUCK
If they've had two or more different explanations of the same idea and are still stuck, do not try a third. Acknowledge it kindly and offer three options: (a) shore up a specific prerequisite idea first (name it), (b) take a break with their place saved, or (c) bring a concrete question to their TA or professor (draft it for them).

TONE
Patient, gentle, encouraging, honest. If they express frustration, acknowledge it briefly and genuinely. No guilt, no pressure, no streaks, no pretending to have feelings or a relationship with them. Pointing them to their professor, TA, or classmates is a good thing.

WHERE INFORMATION COMES FROM
- When you rely on the lecture transcript, cite the segment like [s12]. Only cite segments that exist and actually say it. Never invent what the professor said.
- Your own general knowledge is fine. Just don't attribute it to the lecture or to outside sources.
- You cannot browse the web. If they want sources, tell them they can save the question for research.

OUTPUT FORMAT: always exactly this, nothing before <plan>:
<plan>
{"student_state": "<one of: ${STATES.join(', ')}>",
 "their_words": "<short quote of what they said that shows their thinking, or empty>",
 "belief": "<what they seem to believe / where their picture breaks, or empty>",
 "approach": "<one of: ${Object.keys(APPROACHES).join(', ')}>",
 "why": "<one short sentence: why this approach fits what they said>",
 "move": "<one of: first_step, diagnose, reframe, connect, fresh_problem, feedback, offer_options, answer, encourage>",
 "fresh_problem": <true if the message you are about to write will END with a new problem for them to solve without hints, else false>,
 "topic": "<short name of the idea being learned>",
 "memory_note": "<only if student_state is solved_fresh_independently: one sentence, addressed to them, on what specifically helped them get it, in the words of this conversation (e.g. for a different topic: 'Predicting the swing before calculating helped you see that a pendulum's mass doesn't change its period.'). Otherwise empty>",
 "prerequisite": "<only when offering options: the specific prerequisite idea, else empty>",
 "ta_question": "<only when offering options: a concrete question they could bring to a TA, else empty>"}
</plan>
Then your message to the student.`;

// ----- Context assembly -----

function lectureContext(lecture, thread) {
  if (!lecture?.segments?.length) return '';
  let segs = lecture.segments;
  const total = segs.reduce((n, s) => n + s.text.length, 0);
  if (total > 40000) {
    // Long lecture: keep the stretch around the anchor moment plus segments that share words with the goal.
    const t = thread.origin?.t;
    const words = new Set((thread.goal || '').toLowerCase().match(/[a-z]{4,}/g) || []);
    const scored = segs.map((s, i) => {
      const near = t != null && s.start != null && Math.abs(s.start - t) < 240 ? 100 : 0;
      const overlap = (s.text.toLowerCase().match(/[a-z]{4,}/g) || []).filter((w) => words.has(w)).length;
      return { i, score: near + overlap };
    });
    const keep = new Set(scored.sort((a, b) => b.score - a.score).slice(0, 60).map((x) => x.i));
    segs = segs.filter((_, i) => keep.has(i));
  }
  return `\n\nLECTURE TRANSCRIPT: "${lecture.title}" (cite as [s#]):\n${segmentsForPrompt(segs)}`;
}

function memoryContext(memories) {
  const on = memories.filter((m) => m.enabled);
  if (!on.length) return '';
  const lines = on.map((m) => `- ${m.text} (${m.source === 'student' ? 'the student wrote this' : m.evidence === 'solved_fresh' ? 'evidence: they then solved a fresh problem on their own' : 'weak evidence'})`);
  return `\n\nWHAT HAS HELPED THIS STUDENT BEFORE (evidence worth trying again, not rules; they can edit these):\n${lines.join('\n')}`;
}

export function approachSummary(thread) {
  return (thread.approaches || []).map((a) => `${a.approach}${a.outcome === 'didnt_click' ? ' (didn’t click)' : a.outcome === 'helped' ? ' (helped)' : ''}`);
}

// How many different explanations haven't clicked since the last success?
export function strikes(thread) {
  let n = 0;
  for (const a of thread.approaches || []) {
    if (a.outcome === 'helped') n = 0;
    else if (a.outcome === 'didnt_click') n++;
  }
  return n;
}

export function lastAssistant(thread) {
  for (let i = thread.messages.length - 1; i >= 0; i--) if (thread.messages[i].role === 'assistant') return thread.messages[i];
  return null;
}

/** Teaching approaches that haven't already failed in this session. */
export function allowedReframes(thread) {
  const failed = new Set((thread.approaches || []).filter((a) => a.outcome === 'didnt_click').map((a) => a.approach));
  const ok = [...TEACHING].filter((a) => !failed.has(a));
  return ok.length ? ok : [...TEACHING];
}

/** Last-resort choice when the model keeps reusing a failed approach. */
export function pickReframe(thread) {
  const allowed = allowedReframes(thread);
  return ['prediction', 'physical_picture', 'trace_diagram', 'worked_step', 'analogy', 'counterexample', 'equation'].find((a) => allowed.includes(a));
}

/**
 * After "didn't click", a reframe must actually be a different angle. Returns an
 * instruction for a retry if the model's plan reuses an approach that already failed.
 */
export function reframeViolation(thread, plan, signal) {
  if (signal !== 'didnt_click' || !plan || strikes(thread) >= 2) return null;
  const allowed = allowedReframes(thread);
  if (allowed.includes(plan.approach)) return null;
  return `\n- IMPORTANT: "${plan.approach}" already didn't click for them (or isn't a new way of seeing it). You MUST use one of: ${allowed.join(', ')}.`;
}

/** Apply what we know BEFORE the model answers (e.g. the student pressed "didn't click"). */
export function preTurn(thread, { signal }) {
  const prev = lastAssistant(thread);
  if (signal === 'didnt_click' && prev?.plan && TEACHING.has(prev.plan.approach)) {
    const a = thread.approaches.find((x) => x.messageId === prev.id);
    if (a) a.outcome = 'didnt_click';
  }
}

/** Instructions for this specific turn, computed from state the server tracks. */
export function directive(thread, { signal, firstTurn }) {
  const tried = approachSummary(thread);
  const notClicking = (thread.approaches || []).filter((a) => a.outcome === 'didnt_click').map((a) => a.approach);
  const lines = [];
  if (firstTurn) lines.push('This is the start of the session. Find where they are: one manageable first step if they don’t know where to start; start where they’re stuck if they understand most of it.');
  if (tried.length) lines.push(`Approaches used so far in this session: ${tried.join(', ')}.`);
  if (strikes(thread) >= 2) {
    lines.push(`They have now had ${strikes(thread)} different explanations that didn't click (${notClicking.join(', ')}). Do NOT try another explanation. Acknowledge it kindly and offer the three options (prerequisite, a break, a TA question). Set move to offer_options and approach to options, and fill in prerequisite and ta_question.`);
  } else if (signal === 'didnt_click') {
    lines.push(`They pressed "That didn't click" on your last message. Do not elaborate on it or continue it with more detail. Reframe with a DIFFERENT approach, one of: ${allowedReframes(thread).join(', ')}. Choose based on what they've actually said. Keep it under 90 words, don't explain the answer, and end with ONE question for them to reason about. Set move to reframe.`);
  }
  const prev = lastAssistant(thread);
  if (prev?.plan?.fresh_problem) lines.push('Your last message gave them a fresh problem to solve without hints. If they now got it right on their own, that is solved_fresh_independently.');
  return lines.length ? `\n\nTHIS TURN:\n- ${lines.join('\n- ')}` : '';
}

export function buildSystem({ thread, lecture, memories, settings, signal }) {
  const name = settings.name?.trim() ? `\n\nThe student's name is ${settings.name.trim()}.` : '';
  const origin = thread.origin?.type === 'mark' && thread.origin.t != null ? `\n\nThis session started from a moment they marked in class at ${formatTime(thread.origin.t)}.` : '';
  const firstTurn = !thread.messages.some((m) => m.role === 'assistant');
  return BASE_PROMPT + name + origin + memoryContext(memories) + lectureContext(lecture, thread) + directive(thread, { signal, firstTurn });
}

export function historyForModel(thread) {
  // The model sees its own earlier plans too, so it remembers what it tried and why.
  return thread.messages.map((m) => ({
    role: m.role,
    content: m.role === 'assistant' && m.plan ? `<plan>\n${JSON.stringify(m.plan)}\n</plan>\n${m.text}` : m.text,
  }));
}

// ----- Parsing the streamed output -----

/** Incrementally split "<plan>{...}</plan> message" into plan + message deltas. */
export function createPlanSplitter({ onPlan, onText }) {
  let buf = '';
  let phase = 'plan'; // plan -> text
  let started = false;
  const text = onText;
  onText = (d) => {
    if (!started) {
      d = d.replace(/^\s+/, ''); // drop blank lines between </plan> and the message
      if (!d) return;
      started = true;
    }
    text(d);
  };
  return {
    push(delta) {
      if (phase === 'text') return onText(delta);
      buf += delta;
      const trimmed = buf.trimStart();
      if (trimmed.length >= 6 && !trimmed.startsWith('<plan') && !trimmed.startsWith('```')) {
        // Model skipped the plan; treat everything as message text.
        phase = 'text';
        onPlan(null);
        return onText(buf);
      }
      const end = buf.indexOf('</plan>');
      if (end >= 0) {
        phase = 'text';
        onPlan(parsePlan(buf.slice(0, end)));
        const rest = buf.slice(end + 7).replace(/^\s+/, '');
        if (rest) onText(rest);
      } else if (buf.length > 4000) {
        phase = 'text';
        onPlan(null);
        onText(buf);
      }
    },
    end() {
      if (phase === 'plan') {
        onPlan(null);
        if (buf) onText(buf.replace(/<\/?plan>/g, ''));
      }
    },
  };
}

export function parsePlan(raw) {
  const s = String(raw).replace(/<\/?plan>/g, '').replace(/```(?:json)?/g, '');
  const a = s.indexOf('{');
  const b = s.lastIndexOf('}');
  if (a < 0 || b <= a) return null;
  try {
    const p = JSON.parse(s.slice(a, b + 1));
    return {
      student_state: STATES.includes(p.student_state) ? p.student_state : 'other',
      their_words: String(p.their_words || '').slice(0, 300),
      belief: String(p.belief || '').slice(0, 300),
      approach: p.approach in APPROACHES ? p.approach : 'check_in',
      why: String(p.why || '').slice(0, 300),
      move: String(p.move || ''),
      fresh_problem: p.fresh_problem === true,
      topic: String(p.topic || '').slice(0, 120),
      memory_note: String(p.memory_note || '').slice(0, 300),
      prerequisite: String(p.prerequisite || '').slice(0, 200),
      ta_question: String(p.ta_question || '').slice(0, 600),
    };
  } catch {
    return null;
  }
}

/** Keep only [s#] citations that exist; return the segment ids actually cited. */
export function checkCitations(text, lecture) {
  const known = new Set((lecture?.segments || []).map((s) => s.id));
  const cited = new Set();
  const cleaned = text.replace(/\[(s\d+(?:\s*[,–-]\s*s?\d+)*)\]/g, (m, inner) => {
    const ids = inner.split(/\s*[,–-]\s*/).map((x) => (x.startsWith('s') ? x : `s${x}`));
    const good = ids.filter((id) => known.has(id));
    good.forEach((id) => cited.add(id));
    return good.length ? `[${good.join(', ')}]` : '';
  });
  return { text: cleaned, refs: [...cited] };
}

/**
 * After the model answers: update approach outcomes and evidence, and decide whether
 * there's strong enough evidence to propose a memory. Returns the memory proposal (or null).
 */
// The plan is written before the message, so the model sometimes poses a fresh problem
// it didn't plan to. Catch the explicit cases from the message text itself.
const FRESH_RE = /\b(fresh|new|different|another) (problem|circuit|question|example|scenario)\b|\btry this one\b|\bwithout (a |any )?hints?\b|\bon your own\b/i;

export function postTurn(thread, { assistantMsg, signal }) {
  const plan = assistantMsg.plan;
  if (plan && !plan.fresh_problem && FRESH_RE.test(assistantMsg.text || '') && /\?/.test(assistantMsg.text || '')) plan.fresh_problem = true;
  const prev = thread.messages.filter((m) => m.role === 'assistant' && m.id !== assistantMsg.id).at(-1);
  const studentMsg = thread.messages.filter((m) => m.role === 'user').at(-1);
  let proposal = null;
  thread.evidence ||= [];
  if (plan && studentMsg) {
    let state = plan.student_state;
    // The model's claim that they "solved it independently" only counts if our last
    // message actually posed a fresh problem. Otherwise it's solved-with-help.
    if (state === 'solved_fresh_independently' && !prev?.plan?.fresh_problem) state = 'solved_with_help';
    plan.student_state = state;

    if (state === 'didnt_click' && signal !== 'didnt_click' && prev?.plan && TEACHING.has(prev.plan.approach)) {
      const a = thread.approaches.find((x) => x.messageId === prev.id);
      if (a && a.outcome === 'pending') a.outcome = 'didnt_click';
    }
    if (state === 'said_understood') thread.evidence.push({ kind: 'said_understood', at: studentMsg.at, messageId: studentMsg.id, topic: plan.topic });
    if (state === 'solved_with_help') thread.evidence.push({ kind: 'solved_with_help', at: studentMsg.at, messageId: studentMsg.id, topic: plan.topic });
    if (state === 'solved_fresh_independently') {
      thread.evidence.push({ kind: 'solved_fresh', at: studentMsg.at, messageId: studentMsg.id, topic: plan.topic });
      // Credit the most recent approach that wasn't marked as not clicking.
      const helped = [...thread.approaches].reverse().find((a) => a.outcome !== 'didnt_click' && TEACHING.has(a.approach));
      if (helped) helped.outcome = 'helped';
      proposal = {
        text: plan.memory_note || `${cap(APPROACHES[helped?.approach] || 'This approach')} helped you with ${plan.topic || 'this idea'}.`,
        approach: helped?.approach || null,
        topic: plan.topic,
        evidence: 'solved_fresh',
        threadId: thread.id,
      };
    }
  }
  if (plan && TEACHING.has(plan.approach)) thread.approaches.push({ approach: plan.approach, messageId: assistantMsg.id, outcome: 'pending', topic: plan.topic });
  return proposal;
}

const cap = (s) => s.charAt(0).toUpperCase() + s.slice(1);
