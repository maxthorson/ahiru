// Turn whatever transcript a student has into timestamped segments.
// Handles WebVTT (.vtt), SubRip (.srt), "[00:01:23] text" / "Speaker  1:23" style
// exports (Zoom, Teams, Otter, Panopto, Voice Memos copy-paste), and plain text.

const TIME = String.raw`(?:(\d{1,2}):)?(\d{1,2}):(\d{2})(?:[.,](\d{1,3}))?`;

export function toSeconds(h, m, s, ms) {
  return (Number(h) || 0) * 3600 + Number(m) * 60 + Number(s) + (ms ? Number(ms.padEnd(3, '0')) / 1000 : 0);
}

export function formatTime(sec) {
  if (sec == null || Number.isNaN(sec)) return '';
  sec = Math.max(0, Math.floor(sec));
  const h = Math.floor(sec / 3600);
  const m = Math.floor((sec % 3600) / 60);
  const s = String(sec % 60).padStart(2, '0');
  return h ? `${h}:${String(m).padStart(2, '0')}:${s}` : `${m}:${s}`;
}

const clean = (t) =>
  t
    .replace(/<\/?[^>]+>/g, '') // VTT voice/class tags
    .replace(/\{\\[^}]*\}/g, '')
    .replace(/\s+/g, ' ')
    .trim();

// Merge many tiny caption cues into readable, citable segments.
function mergeCues(cues) {
  const out = [];
  let cur = null;
  let lastText = '';
  for (const c of cues) {
    if (!c.text || c.text === lastText) continue; // rolling captions repeat lines
    lastText = c.text;
    if (!cur) {
      cur = { ...c };
      continue;
    }
    const dur = (cur.end ?? cur.start) - cur.start;
    const endsSentence = /[.?!]["')\]]?$/.test(cur.text);
    // Break at a sentence end after ~12 s; unpunctuated captions (common from
    // whisper) break at ~20 s so citations and jump-to-moment stay precise.
    if ((dur >= 12 && endsSentence) || dur >= 20 || cur.text.length > 420) {
      out.push(cur);
      cur = { ...c };
    } else {
      cur.text += ' ' + c.text;
      cur.end = c.end ?? cur.end;
    }
  }
  if (cur) out.push(cur);
  return out;
}

function parseCues(text) {
  const arrow = new RegExp(`${TIME}\\s*-->\\s*${TIME}`);
  const cues = [];
  for (const block of text.split(/\n\s*\n/)) {
    const lines = block.split('\n');
    const i = lines.findIndex((l) => arrow.test(l));
    if (i < 0) continue;
    const m = lines[i].match(arrow);
    const start = toSeconds(m[1], m[2], m[3], m[4]);
    const end = toSeconds(m[5], m[6], m[7], m[8]);
    const body = clean(lines.slice(i + 1).join(' '));
    if (body) cues.push({ start, end, text: body });
  }
  return mergeCues(cues);
}

function parseTimestampedLines(text) {
  const lines = text.split('\n').map((l) => l.trim()).filter(Boolean);
  if (!lines.length) return null;
  const leading = new RegExp(`^\\[?${TIME}\\]?\\s*[-–:]?\\s*(.*)$`); // "[01:23] text" or "01:23 text"
  const header = new RegExp(`^(.{0,60}?)\\s+\\(?${TIME}\\)?$`); // "Speaker 1  01:23" (Otter style)
  const hits = lines.filter((l) => leading.test(l) || header.test(l)).length;
  if (hits < Math.max(2, lines.length * 0.25)) return null;

  const cues = [];
  let cur = null;
  for (const l of lines) {
    let m = l.match(leading);
    if (m) {
      if (cur) cues.push(cur);
      cur = { start: toSeconds(m[1], m[2], m[3], m[4]), end: null, text: clean(m[5] || '') };
      continue;
    }
    m = l.match(header);
    if (m && m[1] && !/[.?!]$/.test(m[1])) {
      if (cur) cues.push(cur);
      cur = { start: toSeconds(m[2], m[3], m[4], m[5]), end: null, text: '' };
      continue;
    }
    if (cur) cur.text = clean(cur.text + ' ' + l);
    else cur = { start: 0, end: null, text: clean(l) };
  }
  if (cur) cues.push(cur);
  for (let i = 0; i < cues.length; i++) cues[i].end = cues[i + 1]?.start ?? cues[i].start + 10;
  return mergeCues(cues.filter((c) => c.text));
}

function parsePlain(text) {
  // No timestamps: split into ~2-3 sentence chunks so we can still cite and quote.
  const sentences = text.replace(/\s+/g, ' ').match(/[^.?!]+[.?!]+["')\]]*|[^.?!]+$/g) || [];
  const out = [];
  let cur = '';
  for (const s of sentences) {
    cur = cur ? `${cur} ${s.trim()}` : s.trim();
    if (cur.length > 260) {
      out.push({ start: null, end: null, text: cur });
      cur = '';
    }
  }
  if (cur) out.push({ start: null, end: null, text: cur });
  return out;
}

export function parseTranscript(raw) {
  const text = String(raw || '').replace(/^﻿/, '').replace(/\r\n?/g, '\n');
  let segs;
  let format;
  if (/^\s*WEBVTT/.test(text) || /-->/.test(text)) {
    segs = parseCues(text);
    format = /^\s*WEBVTT/.test(text) ? 'vtt' : 'srt';
  }
  if (!segs?.length) {
    segs = parseTimestampedLines(text);
    format = 'timestamped';
  }
  if (!segs?.length) {
    segs = parsePlain(text);
    format = 'plain';
  }
  return {
    format,
    hasTimes: segs.some((s) => s.start != null),
    segments: segs.map((s, i) => ({ id: `s${i + 1}`, start: s.start, end: s.end, text: s.text })),
  };
}

// Render segments for a prompt: "[s12 4:05] text"
export function segmentsForPrompt(segments) {
  return segments.map((s) => `[${s.id}${s.start != null ? ' ' + formatTime(s.start) : ''}] ${s.text}`).join('\n');
}

// Normalize text for "did the professor actually say this?" checks.
export const norm = (t) =>
  String(t || '')
    .toLowerCase()
    .replace(/[‘’]/g, "'")
    .replace(/[“”]/g, '"')
    .replace(/[^a-z0-9' ]+/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();

// Find the segment(s) containing a quote. Returns segment ids or null.
export function locateQuote(quote, segments, preferIds = []) {
  const q = norm(quote);
  if (q.length < 8) return null;
  const tryIds = (ids) => {
    const segs = ids.map((id) => segments.find((s) => s.id === id)).filter(Boolean);
    // allow a quote spanning adjacent segments
    const joined = norm(segs.map((s) => s.text).join(' '));
    return joined.includes(q) ? segs.map((s) => s.id) : null;
  };
  if (preferIds.length) {
    const hit = tryIds(preferIds);
    if (hit) return hit.find((id) => tryIds([id])) ? [hit.find((id) => tryIds([id]))] : hit; // cite the narrowest match
  }
  for (let i = 0; i < segments.length; i++) {
    if (norm(segments[i].text).includes(q)) return [segments[i].id];
    if (i + 1 < segments.length && norm(segments[i].text + ' ' + segments[i + 1].text).includes(q))
      return [segments[i].id, segments[i + 1].id];
  }
  return null;
}
