// Everything you saved to come back to: moments marked in class, questions for
// research, and questions to bring to a TA.
import { api, html, render, on, fmtTime, fmtDate, showError, toast } from '../ui.js';
import { startThread } from './shared.js';

export default async function questionsView(root) {
  let state = await api('GET', '/api/state');
  const lectureTitle = Object.fromEntries(state.lectures.map((l) => [l.id, l.title]));

  function draw() {
    const marks = state.lectures.flatMap((l) => l.marks.filter((m) => !m.done).map((m) => ({ ...m, lectureId: l.id })));
    const research = state.questions.filter((q) => q.kind === 'research' && !q.done);
    const ta = state.questions.filter((q) => q.kind === 'ta' && !q.done);
    const done = state.questions.filter((q) => q.done);
    render(
      root,
      html`
        <header class="page-head"><h1>Questions</h1></header>
        <section>
          <h2>From class</h2>
          ${marks.length
            ? html`<ul class="list">
                ${marks.map(
                  (m) => html`<li>
                    <span class="tag ${m.kind}">${m.kind === 'lost' ? 'lost' : 'question'}</span> ${m.text || '(no note)'}
                    <span class="muted small"><a href="#/lecture/${m.lectureId}">${lectureTitle[m.lectureId]}</a> at ${fmtTime(m.t)}</span>
                    <button class="btn small" data-mark="${m.lectureId}:${m.id}">Study this</button>
                  </li>`,
                )}
              </ul>`
            : html`<p class="muted">No open moments from class.</p>`}
        </section>
        <section>
          <h2>For my TA or professor</h2>
          ${ta.length ? html`<ul class="list">${ta.map((q) => item(q, true))}</ul>` : html`<p class="muted">When you’re stuck after a couple of tries, Ahiru can draft a question to bring to office hours.</p>`}
        </section>
        <section>
          <h2>To research</h2>
          <p class="muted small">Research with real, checked, linked sources isn’t built yet. It’s planned for the next version. Until then these are saved here, and studying them uses Ahiru’s own knowledge (labeled as such), not outside sources.</p>
          ${research.length ? html`<ul class="list">${research.map((q) => item(q))}</ul>` : html`<p class="muted">Nothing saved for research.</p>`}
        </section>
        ${done.length ? html`<details><summary>Done (${done.length})</summary><ul class="list">${done.map((q) => item(q))}</ul></details>` : ''}
      `,
    );
  }
  const item = (q, copy = false) => html`<li>
    ${q.text}
    <span class="muted small">${q.lectureId && lectureTitle[q.lectureId] ? `${lectureTitle[q.lectureId]} · ` : ''}${fmtDate(q.createdAt)}</span>
    ${copy ? html`<button class="btn small" data-copy="${q.id}">Copy</button>` : html`<button class="btn small" data-study="${q.id}">Study this</button>`}
    ${q.threadId ? html`<a class="small" href="#/thread/${q.threadId}">session</a>` : ''}
    <button class="link small" data-done="${q.id}">${q.done ? 'reopen' : 'done'}</button>
    <button class="link small danger" data-del="${q.id}">delete</button>
  </li>`;
  draw();

  on(root, 'click', '[data-mark]', (e, el) => {
    const [lid, mid] = el.dataset.mark.split(':');
    const l = state.lectures.find((x) => x.id === lid);
    const m = l.marks.find((x) => x.id === mid);
    startThread({ goal: m.text || 'Something confused me in lecture', title: m.text || `Lost at ${fmtTime(m.t)}`, lectureId: lid, origin: { type: 'mark', markId: mid, t: m.t }, firstMessage: `At ${fmtTime(m.t)} in lecture ${m.kind === 'lost' ? 'I got lost' : 'I had a question'}${m.text ? `: “${m.text}”` : '.'}` });
  });
  on(root, 'click', '[data-study]', (e, el) => {
    const q = state.questions.find((x) => x.id === el.dataset.study);
    startThread({ goal: q.text, lectureId: q.lectureId, origin: { type: 'question', questionId: q.id }, firstMessage: q.text });
  });
  on(root, 'click', '[data-copy]', async (e, el) => {
    await navigator.clipboard.writeText(state.questions.find((x) => x.id === el.dataset.copy).text);
    toast('Copied.');
  });
  on(root, 'click', '[data-done]', async (e, el) => {
    const q = state.questions.find((x) => x.id === el.dataset.done);
    Object.assign(q, await api('PATCH', `/api/questions/${q.id}`, { done: !q.done }).catch(showError));
    draw();
  });
  on(root, 'click', '[data-del]', async (e, el) => {
    if (!confirm('Delete this question?')) return;
    await api('DELETE', `/api/questions/${el.dataset.del}`).catch(showError);
    state.questions = state.questions.filter((q) => q.id !== el.dataset.del);
    draw();
  });
}
