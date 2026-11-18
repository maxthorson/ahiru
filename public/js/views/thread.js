// A study session. The things that matter most here:
//   - "That didn't click" is always one click (or ⌥D) away, and Ahiru shows which new
//     angle it chose and why, based on what you said
//   - rabbit holes open as side trips with a way back to exactly where you were
//   - progress separates "I said it made sense" from "I solved a fresh one myself"
import { api, html, raw, render, on, md, fmtTime, showError, toast, kbd, esc } from '../ui.js';
import { startThread, saveQuestion } from './shared.js';

const APPROACH_LABEL = {
  physical_picture: 'a physical picture',
  trace_diagram: 'a diagram to trace',
  prediction: 'a prediction',
  counterexample: 'a counterexample',
  analogy: 'an analogy',
  worked_step: 'one step together',
  equation: 'the equation',
  first_step: 'one small first step',
  check_in: 'a check-in',
  options: 'ways to get unstuck',
};

export default async function threadView(root, id) {
  let thread = await api('GET', `/api/threads/${id}`);
  const lecture = thread.lectureId ? await api('GET', `/api/lectures/${thread.lectureId}`).catch(() => null) : null;
  const parent = thread.parentId ? await api('GET', `/api/threads/${thread.parentId}`).catch(() => null) : null;
  let streaming = null; // { plan, text } while Ahiru is answering
  let sending = false;

  const seg = (sid) => lecture?.segments.find((s) => s.id === sid);

  function planNote(plan) {
    if (!plan || !APPROACH_LABEL[plan.approach]) return '';
    const isReframe = plan.move === 'reframe';
    if (!isReframe && !['first_step', 'offer_options'].includes(plan.move)) return '';
    return html`<details class="why">
      <summary>${isReframe ? 'New angle' : 'Approach'}: ${APPROACH_LABEL[plan.approach]}</summary>
      ${plan.their_words ? html`<div>You said: “${plan.their_words}”</div>` : ''}
      ${plan.belief ? html`<div>Ahiru’s read: ${plan.belief}</div>` : ''}
      ${plan.why ? html`<div>Why this angle: ${plan.why}</div>` : ''}
    </details>`;
  }

  function messageHTML(m, i, isLast) {
    if (m.role === 'user') {
      return html`<div class="msg user">${m.signal === 'didnt_click' ? html`<span class="tag lost">didn’t click</span> ` : ''}${raw(md(m.text))}</div>`;
    }
    const plan = m.plan;
    const trips = (thread.sideTrips || []).filter((s) => s.fromMessageId === m.id);
    return html`<div class="msg ahiru" data-mid="${m.id}">
      <div class="who">Ahiru <span class="muted small">· ${m.provider}${m.local ? '' : ' · cloud'}</span></div>
      ${planNote(plan)}
      <div class="body">${raw(md(m.text))}</div>
      ${plan?.move === 'offer_options' && isLast ? optionsCard(m) : ''}
      ${m.memoryProposal?.status === 'pending' ? memoryCard(m) : ''}
      ${m.memoryProposal?.status === 'saved' ? html`<p class="muted small">Saved to <a href="#/memory">What helps me</a>.</p>` : ''}
      ${trips.map((s) => html`<a class="trip" href="#/thread/${s.threadId}">↳ Side trip: ${s.title}</a>`)}
      <div class="msg-actions">
        ${isLast ? html`<button class="btn small" data-act="didnt" title="Ahiru will try a genuinely different angle">That didn’t click ${kbd('⌥D')}</button>` : ''}
        <button class="link small" data-act="branch" data-from="${m.id}">Rabbit hole from here…</button>
        <button class="link small" data-act="research" data-from="${m.id}">Save a question for research</button>
      </div>
    </div>`;
  }

  function optionsCard(m) {
    const p = m.plan;
    return html`<div class="options">
      ${p.prerequisite ? html`<button class="btn small" data-act="prereq" data-mid="${m.id}">Shore up: ${p.prerequisite}</button>` : ''}
      <button class="btn small" data-act="break">Take a break (save my place)</button>
      <button class="btn small" data-act="ta" data-mid="${m.id}">Save a TA question</button>
    </div>`;
  }

  function memoryCard(m) {
    return html`<div class="memory-card">
      <div><strong>Remember what helped?</strong> <span class="muted small">You solved a fresh problem on your own, so this is good evidence.</span></div>
      <textarea class="memtext" rows="2">${m.memoryProposal.text}</textarea>
      <div class="row">
        <button class="btn small primary" data-act="savemem" data-mid="${m.id}">Save to what helps me</button>
        <button class="link small" data-act="dismissmem" data-mid="${m.id}">Not now</button>
      </div>
      <p class="muted small">Ahiru uses saved notes as hints next time. You can edit, turn off, or delete them any time.</p>
    </div>`;
  }

  function progress() {
    const ev = thread.evidence || [];
    const count = (k) => ev.filter((e) => e.kind === k).length;
    const tried = thread.approachSummary || [];
    return html`<aside class="progress card">
      <h3>This session</h3>
      <ul class="evidence">
        <li class="${count('solved_fresh') ? 'strong' : ''}"><span class="n">${count('solved_fresh')}</span> fresh problem${count('solved_fresh') === 1 ? '' : 's'} solved on your own</li>
        <li><span class="n">${count('solved_with_help')}</span> worked through with help</li>
        <li><span class="n">${count('said_understood')}</span> said it made sense</li>
      </ul>
      <p class="muted small">Saying it makes sense is a good sign. Solving a new one yourself is the real test.</p>
      ${tried.length ? html`<h4>Angles tried</h4><ul class="tried">${tried.map((t) => html`<li>${t.replace(/_/g, ' ')}</li>`)}</ul>` : ''}
      ${lecture ? html`<p class="small">Using: <a href="#/lecture/${lecture.id}">${lecture.title}</a>${lecture.kind === 'sample' ? ' (sample)' : ''}</p>` : ''}
    </aside>`;
  }

  function draw() {
    const msgs = thread.messages;
    const lastAssistantIdx = msgs.map((m) => m.role).lastIndexOf('assistant');
    render(
      root,
      html`
        ${parent
          ? html`<div class="card trip-banner">Side trip from <strong>${parent.title}</strong> <a class="btn small" href="#/thread/${parent.id}">← Return to where you were</a></div>`
          : html`<p><a href="#/">← Home</a></p>`}
        ${thread.status === 'paused' ? html`<div class="card accent">You took a break here. Welcome back, pick up whenever you’re ready.</div>` : ''}
        <div class="study">
          <div class="chat">
            <h1 class="thread-title">${thread.title}</h1>
            <div id="msgs">
              ${msgs.map((m, i) => messageHTML(m, i, i === lastAssistantIdx && !streaming))}
              ${streaming
                ? html`<div class="msg ahiru streaming"><div class="who">Ahiru <span class="muted small">· thinking${streaming.plan ? '' : '…'}</span></div>${planNote(streaming.plan)}<div class="body">${raw(md(streaming.text) || '<span class="spinner"></span>')}</div></div>`
                : ''}
            </div>
            <form id="composer" class="composer">
              <textarea name="text" rows="2" placeholder="${msgs.length ? 'Your answer, your thinking, or where it stopped making sense…' : 'What are you working on? “I don’t know where to start” is fine.'}" ${sending ? 'disabled' : ''}></textarea>
              <button class="btn primary" type="submit" ${sending ? 'disabled' : ''}>Send ${kbd('↵')}</button>
            </form>
            <p class="muted small">${kbd('⇧↵')} new line · ${kbd('⌥D')} that didn’t click</p>
          </div>
          ${progress()}
        </div>
        <div id="pop" class="pop" hidden></div>
      `,
    );
    const box = root.querySelector('#composer textarea');
    if (!sending) box.focus({ preventScroll: true });
    const last = root.querySelector('#msgs').lastElementChild;
    if (last) last.scrollIntoView({ block: 'end' });
  }

  async function send(text, signal = null) {
    if (sending) return;
    sending = true;
    streaming = { plan: null, text: '' };
    const pending = { id: 'pending', role: 'user', text: text || 'That didn’t click.', signal };
    thread.messages.push(pending);
    draw();
    try {
      const res = await fetch(`/api/threads/${id}/turn`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ text, signal }) });
      if (!res.ok) {
        const d = await res.json().catch(() => ({}));
        throw Object.assign(new Error(d.error || 'Request failed'), { hint: d.hint });
      }
      const reader = res.body.getReader();
      const dec = new TextDecoder();
      let buf = '';
      let lastPaint = 0;
      for (;;) {
        const { value, done } = await reader.read();
        if (done) break;
        buf += dec.decode(value, { stream: true });
        let nl;
        while ((nl = buf.indexOf('\n')) >= 0) {
          const evt = JSON.parse(buf.slice(0, nl));
          buf = buf.slice(nl + 1);
          if (evt.type === 'plan') {
            streaming.plan = evt.plan;
            draw();
          } else if (evt.type === 'delta') {
            streaming.text += evt.text;
            if (Date.now() - lastPaint > 60) {
              lastPaint = Date.now();
              const body = root.querySelector('.streaming .body');
              if (body) {
                body.innerHTML = md(streaming.text);
                body.scrollIntoView({ block: 'end' });
              }
            }
          } else if (evt.type === 'done') thread = evt.thread;
          else if (evt.type === 'error') throw Object.assign(new Error(evt.message), { hint: evt.hint });
        }
      }
    } catch (e) {
      thread.messages = thread.messages.filter((m) => m !== pending);
      showError(e);
      sending = false;
      streaming = null;
      draw();
      root.querySelector('#composer textarea').value = text || '';
      return;
    }
    sending = false;
    streaming = null;
    draw();
  }

  draw();
  const first = sessionStorage.getItem(`ahiru:first:${id}`);
  if (first && !thread.messages.length) {
    sessionStorage.removeItem(`ahiru:first:${id}`);
    send(first);
  }

  on(root, 'submit', '#composer', (e) => {
    e.preventDefault();
    const box = root.querySelector('#composer textarea');
    const text = box.value.trim();
    if (!text) return;
    box.value = '';
    send(text);
  });
  on(root, 'keydown', '#composer textarea', (e) => {
    if (e.key === 'Enter' && !e.shiftKey && !e.isComposing) {
      e.preventDefault();
      root.querySelector('#composer').requestSubmit();
    }
  });
  const onKey = (e) => {
    if (e.altKey && e.code === 'KeyD' && !e.metaKey && !e.ctrlKey) {
      e.preventDefault();
      didnt();
    }
  };
  document.addEventListener('keydown', onKey);

  function didnt() {
    if (sending || !thread.messages.some((m) => m.role === 'assistant')) return;
    const box = root.querySelector('#composer textarea');
    const text = box.value.trim();
    box.value = '';
    send(text, 'didnt_click');
  }
  on(root, 'click', '[data-act=didnt]', didnt);

  on(root, 'click', '[data-act=branch]', (e, el) => {
    const q = prompt('What’s the rabbit hole? (You can come back here any time.)');
    if (!q?.trim()) return;
    startThread({ goal: q.trim(), title: q.trim(), lectureId: thread.lectureId, parentId: id, branchFromMessageId: el.dataset.from, origin: { type: 'rabbit_hole' }, firstMessage: q.trim() });
  });
  on(root, 'click', '[data-act=research]', async () => {
    const q = prompt('What do you want researched later? (Research with real, checked sources is coming in a later version; for now this saves it to your Questions.)');
    if (!q?.trim()) return;
    await saveQuestion({ text: q.trim(), kind: 'research', threadId: id, lectureId: thread.lectureId }).catch(showError);
    toast('Saved to Questions.');
  });
  on(root, 'click', '[data-act=prereq]', (e, el) => {
    const m = thread.messages.find((x) => x.id === el.dataset.mid);
    const p = m.plan.prerequisite;
    startThread({ goal: p, title: `Prerequisite: ${p}`, lectureId: thread.lectureId, parentId: id, branchFromMessageId: m.id, origin: { type: 'prerequisite' }, firstMessage: `Before going back to “${thread.title}”, I want to shore up: ${p}.` });
  });
  on(root, 'click', '[data-act=break]', async () => {
    const lastA = [...thread.messages].reverse().find((m) => m.role === 'assistant');
    thread = await api('POST', `/api/threads/${id}/pause`, { note: `Paused on: ${lastA?.plan?.topic || thread.title}. Your place is saved.` });
    toast('Your place is saved. Come back any time, from Home.');
    location.hash = '#/';
  });
  on(root, 'click', '[data-act=ta]', async (e, el) => {
    const m = thread.messages.find((x) => x.id === el.dataset.mid);
    const text = prompt('Your question for the TA (edit it so it sounds like you):', m.plan.ta_question || `I'm stuck on ${thread.title}. Could you help me see…`);
    if (!text?.trim()) return;
    await saveQuestion({ text: text.trim(), kind: 'ta', threadId: id, lectureId: thread.lectureId }).catch(showError);
    toast('Saved to Questions → for my TA.');
  });
  on(root, 'click', '[data-act=savemem]', async (e, el) => {
    const m = thread.messages.find((x) => x.id === el.dataset.mid);
    const text = el.closest('.memory-card').querySelector('.memtext').value.trim();
    try {
      await api('POST', '/api/memory', { text, approach: m.memoryProposal.approach, topic: m.memoryProposal.topic, evidence: 'solved_fresh', source: 'ahiru', threadId: id, messageId: m.id });
      m.memoryProposal.status = 'saved';
      draw();
    } catch (err) {
      showError(err);
    }
  });
  on(root, 'click', '[data-act=dismissmem]', async (e, el) => {
    const m = thread.messages.find((x) => x.id === el.dataset.mid);
    await api('POST', `/api/threads/${id}/messages/${m.id}/dismiss-memory`).catch(showError);
    m.memoryProposal.status = 'dismissed';
    draw();
  });

  // Lecture citations: show exactly what the professor said.
  on(root, 'click', '.cite', (e, el) => {
    const s = seg(el.dataset.seg);
    const pop = root.querySelector('#pop');
    if (!s) return;
    pop.innerHTML = `<div class="prov lecture">From the lecture${s.start != null ? ` · ${fmtTime(s.start)}` : ''}</div><blockquote>“${esc(s.text)}”</blockquote><a href="#/lecture/${lecture.id}" class="small">Open the lecture</a> <button class="link small" id="popclose">close</button>`;
    const r = el.getBoundingClientRect();
    pop.style.top = `${window.scrollY + r.bottom + 6}px`;
    pop.style.left = `${Math.max(12, Math.min(window.innerWidth - 380, r.left - 40))}px`;
    pop.hidden = false;
    pop.querySelector('#popclose').onclick = () => (pop.hidden = true);
  });

  return () => document.removeEventListener('keydown', onKey);
}
