// Settings: who you are, where thinking happens (local vs cloud), and your data.
import { api, html, render, on, showError, toast } from '../ui.js';

const CLAUDE_MODELS = [
  ['claude-opus-5-5', 'Claude Opus 5.5: most capable, ~$4 / $20 per million tokens in/out'],
  ['claude-sonnet-5-5', 'Claude Sonnet 5.5: fast and capable, ~$2 / $10'],
  ['claude-haiku-5-5', 'Claude Haiku 5.5: cheapest, ~$0.10 / $0.50'],
];

export default async function settingsView(root) {
  let [state, status] = await Promise.all([api('GET', '/api/state'), api('GET', '/api/status')]);
  let s = state.settings;

  function draw() {
    const local = s.provider !== 'anthropic';
    render(
      root,
      html`
        <header class="page-head"><h1>Settings</h1></header>
        <form id="f" class="stack">
          <section class="card stack">
            <label>What should Ahiru call you? <input name="name" value="${s.name}" placeholder="optional" /></label>
          </section>

          <section class="card stack">
            <h2>Where Ahiru thinks</h2>
            <label class="choice"><input type="radio" name="provider" value="ollama" ${local ? 'checked' : ''} />
              <span><strong>On this Mac</strong> (Ollama). Free, private, works offline. Nothing leaves your computer.</span></label>
            ${local
              ? html`<div class="indent stack">
                  <label>Model
                    <select name="ollamaModel">
                      ${[...new Set([s.ollamaModel, ...(status.llm.models || [])])].map((m) => html`<option ${m === s.ollamaModel ? 'selected' : ''}>${m}</option>`)}
                    </select>
                  </label>
                  <label>Ollama address <input name="ollamaUrl" value="${s.ollamaUrl}" /></label>
                </div>`
              : ''}
            <label class="choice"><input type="radio" name="provider" value="anthropic" ${local ? '' : 'checked'} />
              <span><strong>Claude, in the cloud</strong>, with your own Anthropic API key. Helpful on laptops that can’t run a local model well. Paid per use, billed to your key.</span></label>
            ${!local
              ? html`<div class="indent stack">
                  <label>Model
                    <select name="anthropicModel">${CLAUDE_MODELS.map(([v, l]) => html`<option value="${v}" ${v === s.anthropicModel ? 'selected' : ''}>${l}</option>`)}</select>
                  </label>
                  <label>API key ${state.hasAnthropicKey ? html`<span class="tag strong">saved</span>` : ''}
                    <input name="anthropicKey" type="password" autocomplete="off" placeholder="${state.hasAnthropicKey ? 'leave blank to keep the saved key' : 'sk-ant-…'}" />
                  </label>
                  <p class="muted small">Stored only on this Mac, in an owner-only file in your Ahiru folder (or set ANTHROPIC_API_KEY instead).</p>
                  <label class="choice consent"><input type="checkbox" name="cloudConsent" ${s.cloudConsent ? 'checked' : ''} />
                    <span>I understand that while this is on, my transcripts, notes, marked moments, study messages and saved memories are sent to Anthropic to generate responses, and usage is billed to my API key.</span></label>
                </div>`
              : ''}
            <p class="status ${status.llm.ok ? 'ok' : 'warn'}"><strong>${status.llm.label}:</strong> ${status.llm.message} ${status.llm.hint ? html`<code>${status.llm.hint}</code>` : ''}</p>
          </section>

          <section class="card stack">
            <h2>Transcribing recordings</h2>
            <p class="status ${status.whisper.ok ? 'ok' : 'warn'}">${status.whisper.message}</p>
            ${status.whisper.ok ? '' : html`<p class="muted small">Install whisper.cpp and a model to transcribe on this Mac (free, private). Steps are in the README under “Turn on local transcription”. Until then, recordings are kept and you can attach a transcript from elsewhere.</p>`}
          </section>

          <button class="btn primary" type="submit">Save</button>
        </form>

        <section class="card stack">
          <h2>Your data</h2>
          <p>Everything (recordings, transcripts, notes, study sessions, memories) is plain files in <code>${state.dataDir}</code>. Back it up, inspect it, or delete it like any folder.</p>
          <p><button class="btn small" id="reveal">Show in Finder</button></p>
        </section>
      `,
    );
  }
  draw();

  on(root, 'change', 'input[name=provider]', (e, el) => {
    s = { ...s, provider: el.value };
    draw();
  });
  on(root, 'submit', '#f', async (e) => {
    e.preventDefault();
    const f = new FormData(e.target);
    const patch = { name: f.get('name') || '', provider: f.get('provider') };
    if (patch.provider === 'anthropic') {
      patch.anthropicModel = f.get('anthropicModel');
      patch.cloudConsent = f.get('cloudConsent') === 'on';
      if (!patch.cloudConsent) return showError(new Error('To use Claude in the cloud, check the box confirming what gets sent. Or choose “On this Mac”.'));
      if (f.get('anthropicKey')) patch.anthropicKey = f.get('anthropicKey');
    } else {
      patch.ollamaModel = f.get('ollamaModel');
      patch.ollamaUrl = f.get('ollamaUrl');
    }
    try {
      s = await api('PUT', '/api/settings', patch);
      [state, status] = await Promise.all([api('GET', '/api/state'), api('GET', '/api/status')]);
      draw();
      window.dispatchEvent(new Event('ahiru:settings'));
      toast('Saved.');
    } catch (err) {
      showError(err);
    }
  });
  on(root, 'click', '#reveal', () => api('POST', '/api/reveal').catch(showError));
}
