# Ahiru: customizable friction and onboarding (draft spec)

Status: planning. Decided with Max on 2026-11-19. Edit freely.

## The idea

Students choose how much friction stands between them and an answer, and how Ahiru teaches them. It's the opposite of manufactured friction in mobile apps: nothing is paid, nothing is imposed, and every limit is one the student set for themselves and can change anytime.

**Decision:** the open design choices (what refills reveals, what happens at zero, what counts as an answer, modes) are **not** decided once by us. Each one becomes a setting the student picks during onboarding, with a sensible default.

## Guardrails (these don't change, whatever the settings)

These come from the brief and apply under every combination of settings:

- **Friction never blocks help, only answers.** Hints, reframes, worked steps and escalation (prerequisite, break, TA question) are always available.
- **No guilt or scarcity theater.** No "only 1 left!", no countdowns, no streaks, no disappointed tone when a reveal is used.
- **The student owns it.** Every setting is changeable anytime from "How I study," with no friction on changing the friction.
- **Enforced in code, not just the prompt.** The model is told the rules, and the app also checks each reply's plan, so an answer above the allowed rung is caught and regenerated, the same way reframes are enforced today.
- **Settings are separate from evidence.** "How I study" holds what the student *chose*. "What helps me" holds what *worked*. Both are shown, and neither silently overrides the other.

## The reveal ladder

Help comes in rungs. Friction decides which rungs are free, which cost something, and which are off.

| Rung | What Ahiru gives |
|---|---|
| 1. Nudge | A question or a hint at where to look |
| 2. Next step | The next step, then hands it back |
| 3. Similar example | A worked problem with different numbers or setup |
| 4. Full solution | This problem's worked solution |
| 5. Final answer | Just the answer |

## Settings

Defaults are suggestions. Onboarding asks about the **bold** ones; the rest live one level deeper in "How I study."

### Friction

| Setting | Options | Suggested default |
|---|---|---|
| **What counts as "the answer"** (which rungs cost a reveal) | Final answer only · Full solution and final answer · Anything past a nudge | Full solution and final answer |
| **Reveals available** | 0 · 1 · 2 · 3 · Unlimited | 1 |
| **What refills reveals** | Each new problem · Each study session · Each day · Never (manual top-up only) | Each new problem |
| **What happens at zero** | Speed bump: give your best guess first, then reveal · Short wait (e.g. 60 s) then reveal · Ask me to confirm · Hard stop until it refills | Speed bump |
| Before any reveal, require | Nothing · An attempt or guess · Explaining where I'm stuck | An attempt or guess |

### Modes

| Setting | Options | Suggested default |
|---|---|---|
| **Use modes?** | One setting for everything · Pick a mode per session | Pick a mode per session |
| Modes (if on) | Each mode has its own friction settings. Starter modes: **Learn** (high friction), **Review for an exam** (medium), **Get unstuck / deadline** (low). Students can rename, edit, add or delete them. | The three starter modes |
| Default mode | Any mode · Ask me each time | Ask me each time |

### How Ahiru teaches

| Setting | Options | Suggested default |
|---|---|---|
| **Approaches to try first** | Rank: physical picture, diagram to trace, prediction, counterexample, analogy, step together, equation · "Let Ahiru choose" | Let Ahiru choose |
| Use what helped me before | On · Off | On |
| Message length | Short · Medium · Detailed | Short |
| Check me with a fresh problem | After every idea · Sometimes · Only when I ask | After every idea |
| Misses before offering a prerequisite, break or TA question | 1 · 2 · 3 · 4 | 2 |
| Tone | Gentle · Direct (always kind, with no guilt in either) | Gentle |

## Onboarding

- **Under 2 minutes, skippable,** with defaults that work if you skip it.
- **Plain questions, not settings jargon.** For example: "When you're stuck, what do you usually want?" or "How should Ahiru handle answers?"
- **A live preview.** Each choice shows how Ahiru would respond to the same stuck moment, so you see what you're picking.
- **Presets to start from** (names are placeholders): e.g. *Make me work for it*, *Balanced*, *Help me move*. Each one fills in the settings above, and you can adjust any of them.
- **Revisit anytime:** "How I study" in Settings, plus a mode switcher at the start of each study session if modes are on.

## Testing (to add to the smoke tests)

- **U:** The rung gate rejects a reply above the allowed rung and regenerates. The reveal count decrements and refills per each policy. Each at-zero behavior works. Changing settings mid-session takes effect on the next turn.
- **L:** Over N runs, Ahiru doesn't leak the final answer when it isn't allowed, including when the student asks "just tell me". When a reveal is allowed, it gives exactly that rung.
- **A:** Complete onboarding, skip onboarding, switch modes, change settings later.

## Open questions

1. **Order of work.** This isn't a student setting: build friction and onboarding before or after hardening the core and the test harness? I recommend after, because the rung gate reuses the same enforcement and test machinery.
2. **How Ahiru knows which rung a reply is on.** The plan would declare `rung`, and code checks it, plus live tests for leaks. Detecting a leaked answer perfectly isn't possible without knowing the answer, so the live pass rate matters here.
