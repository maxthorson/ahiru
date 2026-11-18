import { api, showError } from '../ui.js';

/** Create a study thread and open it. `firstMessage` is sent automatically as the student's first turn. */
export async function startThread({ goal, title, lectureId = null, origin, parentId = null, branchFromMessageId = null, firstMessage }) {
  try {
    const t = await api('POST', '/api/threads', { goal, title, lectureId, origin, parentId, branchFromMessageId });
    if (firstMessage) sessionStorage.setItem(`ahiru:first:${t.id}`, firstMessage);
    location.hash = `#/thread/${t.id}`;
    return t;
  } catch (e) {
    showError(e);
  }
}

export async function saveQuestion({ text, kind, threadId = null, lectureId = null }) {
  return api('POST', '/api/questions', { text, kind, threadId, lectureId });
}
