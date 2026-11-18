import { api, html, render, on, fmtDate, showError, kbd } from '../ui.js';
import { startThread } from './shared.js';

export default async function home(root) {
  const [state, status] = await Promise.all([api('GET', '/api/state'), api('GET', '/api/status').catch(() => null)]);
  const { lectures, threads, questions } = state;
  const openThreads = threads.filter((t) => t.messageCount > 0).slice(0, 6);
  const openMarks = lectures.flatMap((l) => l.marks.filter((m) => !m.done)).length;
  const openQs = openMarks + questions.filter((q) => !q.done).length;
  const capturing = lectures.find((l) => l.capturing);
  const llm = status?.llm;

  render(
    root,
    html`
      ${llm && !llm.ok
        ? html`<div class="card warn"><strong>${llm.message}</strong> ${llm.hint ? html`<code>${llm.hint}</code>` : ''} <a href="#/settings">Settings</a></div>`
        : ''}
      ${capturing ? html`<div class="card accent"><strong>Class in progress:</strong> ${capturing.title} <a class="btn small" href="#/capture/${capturing.id}">Back to class</a></div>` : ''}

      <section class="card hero">
        <h1>Stuck on something?</h1>
        <p class="muted">Paste the problem or just say where you are. “I don’t even know where to start” is a perfectly good first message.</p>
        <form id="stuck">
          <textarea name="goal" rows="3" placeholder="e.g. Problem 5: three resistors in series, find the power in each… I don't know where to start" required></textarea>
          <div class="row">
            <select name="lectureId" aria-label="Connect to a class">
              <option value="">Not tied to a class</option>
              ${lectures.filter((l) => l.segmentCount).map((l) => html`<option value="${l.id}">Use “${l.title}” as context</option>`)}
            </select>
            <button class="btn primary" type="submit">Start ${kbd('⌘↵')}</button>
          </div>
        </form>
      </section>

      <div class="grid2">
        <section class="card">
          <h2>Class starting?</h2>
          <p class="muted">Take your own notes and mark confusing moments in a keystroke. Recording is optional.</p>
          <form id="capture" class="stack">
            <input name="title" placeholder="What’s today’s class? (e.g. Series circuits)" required />
            <input name="course" placeholder="Course (optional)" />
            <button class="btn" type="submit">Start class</button>
          </form>
        </section>
        <section class="card">
          <h2>Have a transcript?</h2>
          <p class="muted">Bring in a .vtt, .srt or text transcript (Zoom, Panopto, Teams, Otter, Voice Memos), and Ahiru builds your review.</p>
          <div class="stack">
            <a class="btn" href="#/import">Import a transcript</a>
            <button class="btn ghost" id="sample">Try the sample lecture</button>
          </div>
        </section>
      </div>

      ${openThreads.length
        ? html`<section>
            <h2>Pick up where you left off</h2>
            <ul class="list">
              ${openThreads.map(
                (t) => html`<li>
                  <a href="#/thread/${t.id}"><strong>${t.title}</strong></a>
                  ${t.parentId ? html`<span class="tag">side trip</span>` : ''}
                  ${t.status === 'paused' ? html`<span class="tag">on a break</span>` : ''}
                  <span class="muted small">${fmtDate(t.updatedAt)}</span>
                  ${t.pausedNote ? html`<div class="muted small">${t.pausedNote}</div>` : ''}
                </li>`,
              )}
            </ul>
          </section>`
        : ''}

      <section>
        <h2>Your classes</h2>
        ${lectures.length
          ? html`<ul class="list">
              ${lectures.map(
                (l) => html`<li>
                  <a href="#/${l.capturing ? 'capture' : 'lecture'}/${l.id}"><strong>${l.title}</strong></a>
                  ${l.kind === 'sample' ? html`<span class="tag sim">sample</span>` : ''}
                  <span class="muted small">${l.course} · ${fmtDate(l.createdAt)} · ${l.marks.length} marked moment${l.marks.length === 1 ? '' : 's'}${l.hasReview ? ' · reviewed' : l.segmentCount ? '' : ' · no transcript yet'}</span>
                </li>`,
              )}
            </ul>`
          : html`<p class="muted">No classes yet. Start one, import a transcript, or try the sample.</p>`}
      </section>

      ${openQs ? html`<p><a href="#/questions">${openQs} saved question${openQs === 1 ? '' : 's'} waiting →</a></p>` : ''}
    `,
  );

  const stuck = root.querySelector('#stuck');
  stuck.addEventListener('submit', async (e) => {
    e.preventDefault();
    const f = new FormData(stuck);
    await startThread({ goal: f.get('goal'), lectureId: f.get('lectureId') || null, origin: { type: 'homework' }, firstMessage: f.get('goal') });
  });
  stuck.goal.addEventListener('keydown', (e) => {
    if (e.key === 'Enter' && (e.metaKey || e.ctrlKey)) stuck.requestSubmit();
  });
  root.querySelector('#capture').addEventListener('submit', async (e) => {
    e.preventDefault();
    const f = new FormData(e.target);
    try {
      const l = await api('POST', '/api/lectures', { mode: 'capture', title: f.get('title'), course: f.get('course') });
      location.hash = `#/capture/${l.id}`;
    } catch (err) {
      showError(err);
    }
  });
  on(root, 'click', '#sample', async () => {
    try {
      const l = await api('POST', '/api/lectures/sample');
      location.hash = `#/lecture/${l.id}`;
    } catch (err) {
      showError(err);
    }
  });
}
