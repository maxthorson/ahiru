// "What helps me": the learner memory, fully in the student's hands.
import { api, html, render, on, fmtDate, showError, toast } from '../ui.js';

export default async function memoryView(root) {
  let { memory } = await api('GET', '/api/state');

  function draw() {
    render(
      root,
      html`
        <header class="page-head">
          <h1>What helps me</h1>
          <p class="muted">Notes about what has helped you learn. Ahiru reads the ones that are <strong>on</strong> at the start of each study session and treats them as hints worth trying, not rules. Ahiru only suggests one after you’ve solved a fresh problem on your own, and nothing is saved unless you click save.</p>
        </header>
        <form id="add" class="card stack">
          <label for="newmem"><strong>Add your own</strong></label>
          <textarea id="newmem" name="text" rows="2" placeholder="e.g. Drawing the circuit and tracing it with my finger helps more than equations at first."></textarea>
          <button class="btn" type="submit">Add</button>
        </form>
        ${memory.length
          ? html`<ul class="memlist">
              ${memory.map(
                (m) => html`<li class="card ${m.enabled ? '' : 'off'}">
                  <textarea data-edit="${m.id}" rows="2" aria-label="Memory text">${m.text}</textarea>
                  <div class="row small">
                    <span class="tag ${m.evidence === 'solved_fresh' ? 'strong' : ''}">${m.evidence === 'solved_fresh' ? 'You solved a fresh problem after this' : 'You wrote this'}</span>
                    ${m.topic ? html`<span class="muted">${m.topic}</span>` : ''}
                    <span class="muted">${fmtDate(m.createdAt)}${m.edited ? ' · edited' : ''}</span>
                    ${m.threadId ? html`<a href="#/thread/${m.threadId}">session</a>` : ''}
                    <span class="spacer"></span>
                    <label class="switch"><input type="checkbox" data-toggle="${m.id}" ${m.enabled ? 'checked' : ''} /> ${m.enabled ? 'On' : 'Off'}</label>
                    <button class="link danger" data-del="${m.id}">Delete</button>
                  </div>
                </li>`,
              )}
            </ul>`
          : html`<p class="muted">Nothing yet. When you crack a fresh problem on your own, Ahiru will ask if you want to remember what helped.</p>`}
      `,
    );
  }
  draw();

  on(root, 'submit', '#add', async (e) => {
    e.preventDefault();
    const text = root.querySelector('#newmem').value.trim();
    if (!text) return;
    try {
      memory.unshift(await api('POST', '/api/memory', { text, source: 'student' }));
      draw();
    } catch (err) {
      showError(err);
    }
  });
  on(root, 'change', '[data-edit]', async (e, el) => {
    const m = memory.find((x) => x.id === el.dataset.edit);
    try {
      Object.assign(m, await api('PATCH', `/api/memory/${m.id}`, { text: el.value }));
      toast('Updated.');
    } catch (err) {
      showError(err);
    }
  });
  on(root, 'change', '[data-toggle]', async (e, el) => {
    const m = memory.find((x) => x.id === el.dataset.toggle);
    Object.assign(m, await api('PATCH', `/api/memory/${m.id}`, { enabled: el.checked }).catch(showError));
    draw();
  });
  on(root, 'click', '[data-del]', async (e, el) => {
    if (!confirm('Delete this memory? Ahiru will stop using it. This can’t be undone.')) return;
    await api('DELETE', `/api/memory/${el.dataset.del}`).catch(showError);
    memory = memory.filter((m) => m.id !== el.dataset.del);
    draw();
  });
}
