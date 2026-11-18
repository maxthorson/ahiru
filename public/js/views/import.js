import { api, html, render, showError } from '../ui.js';

export default async function importView(root) {
  render(
    root,
    html`
      <p><a href="#/">← Home</a></p>
      <section class="card">
        <h1>Import a transcript</h1>
        <p class="muted">Works with WebVTT (.vtt), SubRip (.srt), timestamped text (“[00:12:30] …” or Otter-style “Speaker 12:30”), or plain text. Timestamps let you jump back to the exact moment; plain text still works for review and study.</p>
        <form id="imp" class="stack">
          <input name="title" placeholder="Class title (e.g. Series circuits)" required />
          <input name="course" placeholder="Course (optional)" />
          <label class="file">Choose a file <input type="file" name="file" accept=".vtt,.srt,.txt,.md,text/plain,text/vtt" /></label>
          <textarea name="text" rows="12" placeholder="…or paste the transcript here"></textarea>
          <p class="muted small">Stays on this Mac, in your Ahiru folder. Only use transcripts you’re allowed to have.</p>
          <button class="btn primary" type="submit">Import</button>
        </form>
      </section>
    `,
  );
  const form = root.querySelector('#imp');
  form.file.addEventListener('change', async () => {
    const f = form.file.files[0];
    if (!f) return;
    form.text.value = await f.text();
    if (!form.title.value) form.title.value = f.name.replace(/\.[^.]+$/, '').replace(/[_-]+/g, ' ');
  });
  form.addEventListener('submit', async (e) => {
    e.preventDefault();
    if (!form.text.value.trim()) return showError(new Error('Paste a transcript or choose a file first.'));
    try {
      const l = await api('POST', '/api/lectures', { title: form.title.value, course: form.course.value, text: form.text.value, filename: form.file.files[0]?.name });
      location.hash = `#/lecture/${l.id}`;
    } catch (err) {
      showError(err);
    }
  });
}
