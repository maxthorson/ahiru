// One small interface over the two ways Ahiru can think:
//   - "ollama":    a model running on this Mac. Nothing leaves the machine. Default.
//   - "anthropic": Claude in the cloud with the student's own API key. Only after an
//                  explicit opt-in (settings.cloudConsent), and every message records
//                  which provider produced it so the student can always tell.
import { getSettings, getSecret } from './store.js';

export class LLMError extends Error {
  constructor(message, { status = 503, hint } = {}) {
    super(message);
    this.status = status;
    this.hint = hint;
  }
}

export function activeProvider(settings = getSettings()) {
  if (settings.provider === 'anthropic') {
    return { id: 'anthropic', model: settings.anthropicModel, local: false, label: `Claude (${settings.anthropicModel}, cloud)` };
  }
  return { id: 'ollama', model: settings.ollamaModel, local: true, label: `${settings.ollamaModel} (on this Mac)` };
}

export async function providerStatus(settings = getSettings()) {
  const p = activeProvider(settings);
  if (p.id === 'ollama') {
    try {
      const r = await fetch(`${settings.ollamaUrl}/api/tags`, { signal: AbortSignal.timeout(2000) });
      const { models = [] } = await r.json();
      const names = models.map((m) => m.name);
      const has = names.includes(settings.ollamaModel);
      return {
        ...p,
        ok: has,
        models: names,
        message: has ? 'Ready' : `Ollama is running but the model "${settings.ollamaModel}" isn't installed.`,
        hint: has ? '' : `Run: ollama pull ${settings.ollamaModel} (or pick an installed model in Settings)`,
      };
    } catch {
      return { ...p, ok: false, models: [], message: 'Ollama isn’t running.', hint: 'Start it with: ollama serve (or open the Ollama app)' };
    }
  }
  const hasKey = Boolean(getSecret('anthropicKey') || process.env.ANTHROPIC_API_KEY);
  let sdk = true;
  try {
    await import('@anthropic-ai/sdk');
  } catch {
    sdk = false;
  }
  const ok = hasKey && sdk && settings.cloudConsent;
  return {
    ...p,
    ok,
    message: !settings.cloudConsent
      ? 'Cloud processing is off until you agree to it in Settings.'
      : !sdk
        ? 'The Anthropic SDK isn’t installed.'
        : !hasKey
          ? 'No API key yet.'
          : 'Ready (sends your material to Anthropic, billed to your key)',
    hint: !sdk ? 'Run: npm install' : !hasKey ? 'Add your key in Settings or set ANTHROPIC_API_KEY' : '',
  };
}

// Rough token estimate so the local model gets a big enough context window.
const ctxFor = (chars) => Math.min(65536, Math.max(8192, Math.ceil((chars / 3.2 + 3000) / 4096) * 4096));

/**
 * Stream a chat completion.
 * @param {{system: string, messages: {role:'user'|'assistant', content:string}[], onDelta?: (t:string)=>void, maxTokens?: number}} opts
 * @returns {Promise<{text: string, provider: object}>}
 */
export async function chat({ system, messages, onDelta = () => {}, maxTokens = 2000, signal }) {
  const settings = getSettings();
  const provider = activeProvider(settings);
  if (provider.id === 'anthropic') return anthropicChat({ settings, provider, system, messages, onDelta, maxTokens, signal });
  return ollamaChat({ settings, provider, system, messages, onDelta, signal });
}

/**
 * Get JSON that matches a schema. Local models are coaxed with instructions first
 * (fast); if that doesn't parse/validate we retry with the schema enforced (slower).
 */
export async function json({ system, user, schema, validate, maxTokens = 6000 }) {
  const settings = getSettings();
  const provider = activeProvider(settings);
  if (provider.id === 'anthropic') {
    const data = await anthropicJSON({ settings, system, user, schema, maxTokens });
    const problem = validate(data);
    if (problem) throw new LLMError(`Claude returned an unexpected shape: ${problem}`, { status: 502 });
    return { data, provider };
  }
  const instructions = `${system}\n\nRespond with ONLY a JSON object (no code fences, no commentary) matching this JSON Schema exactly, using these exact keys:\n${JSON.stringify(schema)}`;
  let last = '';
  try {
    const { text } = await ollamaChat({ settings, provider, system: instructions, messages: [{ role: 'user', content: user }] });
    last = text;
    const data = extractJSON(text);
    const problem = data ? validate(data) : 'no JSON found';
    if (!problem) return { data, provider };
    last = problem;
  } catch (e) {
    if (e instanceof LLMError) throw e;
    last = e.message;
  }
  // Second attempt: let the model think and enforce the schema at decode time.
  const { text } = await ollamaChat({ settings, provider, system: instructions, messages: [{ role: 'user', content: user }], format: schema, think: true });
  const data = extractJSON(text);
  const problem = data ? validate(data) : 'no JSON found';
  if (problem) throw new LLMError(`The local model couldn't produce a usable result (${problem}). Try again, or try a different model in Settings.`, { status: 502 });
  return { data, provider, retried: last };
}

export function extractJSON(text) {
  const t = String(text).replace(/```(?:json)?/g, '');
  const start = t.indexOf('{');
  const end = t.lastIndexOf('}');
  if (start < 0 || end <= start) return null;
  try {
    return JSON.parse(t.slice(start, end + 1));
  } catch {
    return null;
  }
}

// ---------- Ollama (local) ----------

async function ollamaChat({ settings, provider, system, messages, onDelta = () => {}, format, think = false, signal }) {
  const chars = system.length + messages.reduce((n, m) => n + m.content.length, 0);
  let res;
  try {
    res = await fetch(`${settings.ollamaUrl}/api/chat`, {
      method: 'POST',
      signal,
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({
        model: settings.ollamaModel,
        stream: true,
        think,
        keep_alive: '30m',
        ...(format ? { format } : {}),
        options: { num_ctx: ctxFor(chars), temperature: 0.5 },
        messages: [{ role: 'system', content: system }, ...messages],
      }),
    });
  } catch {
    throw new LLMError('Can’t reach Ollama on this Mac.', { hint: 'Start it with: ollama serve' });
  }
  if (!res.ok) {
    const body = await res.text();
    throw new LLMError(`Ollama error: ${body.slice(0, 200)}`, {
      status: 502,
      hint: res.status === 404 ? `Run: ollama pull ${settings.ollamaModel}` : '',
    });
  }
  let text = '';
  let buf = '';
  const decoder = new TextDecoder();
  for await (const chunk of res.body) {
    buf += decoder.decode(chunk, { stream: true });
    let nl;
    while ((nl = buf.indexOf('\n')) >= 0) {
      const line = buf.slice(0, nl).trim();
      buf = buf.slice(nl + 1);
      if (!line) continue;
      const evt = JSON.parse(line);
      if (evt.error) throw new LLMError(`Ollama error: ${evt.error}`, { status: 502 });
      const d = evt.message?.content || '';
      if (d) {
        text += d;
        onDelta(d);
      }
    }
  }
  return { text, provider };
}

// ---------- Anthropic (cloud, opt-in, student's own key) ----------

async function anthropicClient(settings) {
  if (!settings.cloudConsent) throw new LLMError('Cloud processing is off. Turn it on in Settings if you want to use Claude.', { status: 403 });
  let Anthropic;
  try {
    ({ default: Anthropic } = await import('@anthropic-ai/sdk'));
  } catch {
    throw new LLMError('The Anthropic SDK isn’t installed.', { hint: 'Run: npm install' });
  }
  const apiKey = getSecret('anthropicKey') || process.env.ANTHROPIC_API_KEY;
  if (!apiKey) throw new LLMError('No Anthropic API key configured.', { status: 403, hint: 'Add it in Settings.' });
  return { client: new Anthropic({ apiKey }), Anthropic };
}

function anthropicError(e, Anthropic) {
  if (e instanceof Anthropic.AuthenticationError) return new LLMError('Anthropic rejected the API key.', { status: 401 });
  if (e instanceof Anthropic.RateLimitError) return new LLMError('Anthropic rate limit hit. Wait a moment and try again.', { status: 429 });
  if (e instanceof Anthropic.APIError) return new LLMError(`Anthropic API error ${e.status}: ${e.message}`, { status: 502 });
  return e;
}

// Request fields shared by both calls. `fallbacks: "default"` lets the API retry
// on another model if a safety classifier declines a (benign) study question.
const anthropicBase = (settings, maxTokens) => ({
  model: settings.anthropicModel,
  max_tokens: maxTokens,
  output_config: { effort: 'medium' },
  betas: ['server-side-fallback-2026-07-01'],
  fallbacks: 'default',
});

async function anthropicChat({ settings, provider, system, messages, onDelta, maxTokens, signal }) {
  const { client, Anthropic } = await anthropicClient(settings);
  try {
    const stream = client.beta.messages.stream({ ...anthropicBase(settings, Math.max(maxTokens, 8000)), system, messages }, { signal });
    stream.on('text', (d) => onDelta(d));
    const msg = await stream.finalMessage();
    if (msg.stop_reason === 'refusal') throw new LLMError('Claude declined to answer this one.', { status: 502 });
    const text = msg.content.filter((b) => b.type === 'text').map((b) => b.text).join('');
    return { text, provider: { ...provider, model: msg.model } };
  } catch (e) {
    throw anthropicError(e, Anthropic);
  }
}

async function anthropicJSON({ settings, system, user, schema, maxTokens }) {
  const { client, Anthropic } = await anthropicClient(settings);
  try {
    const stream = client.beta.messages.stream({
      ...anthropicBase(settings, Math.max(maxTokens, 16000)),
      output_config: { effort: 'medium', format: { type: 'json_schema', schema } },
      system,
      messages: [{ role: 'user', content: user }],
    });
    const msg = await stream.finalMessage();
    if (msg.stop_reason === 'refusal') throw new LLMError('Claude declined this request.', { status: 502 });
    return extractJSON(msg.content.filter((b) => b.type === 'text').map((b) => b.text).join(''));
  } catch (e) {
    throw anthropicError(e, Anthropic);
  }
}
