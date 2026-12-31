# Ahiru — notes for Claude

Ahiru is a native SwiftUI study partner for macOS (iPad later). See README.md for what it does and how it's laid out.

- Build: `scripts/run.sh` or `DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer xcodebuild …`. Don't change `xcode-select`.
- Tests: `cd AhiruCore && DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer swift test` (fake-model smoke tests must pass 100%). Live model: `swift run ahiru-smoke --runs 3` (needs Ollama). The smoke-test spec is `docs/core-functions-and-smoke-tests.md`. New model-facing behavior gets a smoke ID, a U test with `FakeLLM`, and, if it depends on model quality, a live scenario.
- Anything that must be reliable goes in code, not just the prompt (see the reframe retry ladder in `Tutor.swift`). Model code talks to `any LLMClient`, never to `OllamaClient` directly.
- Ask before running tests, launching the app, or using computer control if Max says he's busy.
- Teaching logic lives in `AhiruCore`. Views stay thin.
- Ask Max before making foundational platform or stack choices.

## Design: follow the apple-design skill

Every UI change follows Apple's design principles from the `apple-design` skill (`~/.claude/skills/apple-design/SKILL.md`). Load it before UI work. The skill is written for the web. The rules below are the SwiftUI version, and they are what you check UI changes against.

### Brand: the duck
The source art is in `docs/brand` (the duck, and the duck with the wordmark). The look comes from it: a cream page, duck-white cards, cocoa-brown text, and one bill-orange accent.
- **Colors come from `Brand` in `Design.swift`**, backed by `Assets.xcassets`, where each has light, dark, and Increase Contrast versions. Never write a color value in a view.
- **Bill orange is for fills only:** the one main action on a screen (`.buttonStyle(.prominent)`), the student's own messages, and soft tints. Text on it is `Brand.onBill`. Orange text uses `Brand.link`, which is dark enough to read.
- **Every window's content and every sheet gets `.brandPage()`**, which sets the cream background and brown text. Quieter text uses `Brand.inkSecondary`, not `.secondary`, which is too faint on cream.
- **Link-like buttons use `.buttonStyle(.textLink)`**, not `.link`, which loses its color here.
- **Titles use `.brandTitle(…)`** (the system serif, echoing the wordmark). Everything else stays in the system sans.
- **The duck is quiet.** It sits on the Home card, beside Ahiru's name in a session, and in an empty screen. It never moves, talks, reacts, or shows feelings.

The feeling Ahiru should give is **calm, patient, and confident**. Delight comes from getting the basics right. No confetti, streaks, guilt, or simulated attachment (that's from the product brief too).

### Motion
- **Springs by default.** Use `.spring(duration: 0.35, bounce: 0)` (critically damped, the same as `dampingFraction: 1`) for anything that moves, appears, or resizes. Use a little bounce (`bounce: 0.15–0.2`) only when a gesture had momentum, like a flick or a drag release. Don't use `.easeOut`/`.linear` durations for UI motion.
- **Shared values live in one place:** `Ahiru/Views/Design.swift`. Add new tokens there instead of one-off values.
  - Motion: `Motion.standard(reduceMotion:)` for appear/disappear/change, `Motion.travel(reduceMotion:)` for scrolling or moving somewhere, `Motion.press` for press feedback, `.transition(.arrive(from:reduceMotion:))` for things that slide in.
  - Surfaces: `Card` / `.plainSurface()` for neutral containers, `.tintedSurface(color)` for tinted ones (never `color.opacity(…)` backgrounds by hand), `.floatingSurface(in:)` for toasts. These handle Increase Contrast.
  - Shape: `.inputSurface()` for anything you type in, `Radius.small` (quotes, highlights) and `Radius.card` (cards, bubbles).
  - Rows that act as one button use `RowButtonStyle` (hover and press feedback).
- **Keep it interruptible.** Never disable controls or ignore input while something animates. Don't sequence animations with `DispatchQueue.asyncAfter` or `Task.sleep`. Let SwiftUI springs retarget from where things currently are.
- **Keep paths consistent.** Things leave the way they came in, using the same edge for `.transition(.move(edge:))` in both directions. Popovers and menus attach to the control that opened them. A side trip opens from where you were, and **← Return** takes you back to that same place.
- **Gestures (mostly iPad):**
  - Track the finger 1:1, keeping the offset from where it grabbed.
  - Pass the release `velocity` into the spring.
  - Use `predictedEndTranslation` to pick the snap target.
  - Rubber-band at edges instead of hard-stopping.
  - Require about 10 pt of movement before committing to a direction.

### Response and feedback
- **Feedback on press, never late.** Standard button styles already do this. Custom `ButtonStyle`s react to `configuration.isPressed` (for example, scale to 0.97 with a fast spring).
- **Show model work immediately.** Show model work the instant it starts: a streaming state, a "thinking" status, partial text. Never leave a frozen screen while Ollama works.
- **Four kinds of feedback, each where it belongs:**
  - *Status:* the model and whisper footer, recording indicators.
  - *Completion:* the `flash()` notice.
  - *Warning:* shown before the problem happens.
  - *Error:* inline, next to the thing that failed. Use the alert only for unexpected failures.
- **Confirm only big, irreversible deletions** (a class, a recording, a memory, a study session). For small ones, delete right away and offer Undo with `app.flash("…", undo: { … })`, as removing a mark or a question does. Too many confirmations train people to click through.
- **Recording is always visible and one click to stop.** That means the menu-bar item and the toolbar Stop button. Never hide it behind a menu.

### Materials and depth
- **Use system materials** (`.regularMaterial`, `.bar`, the sidebar's own material) for floating chrome, not custom translucent colors.
- **Never stack translucent on translucent.** Heavier materials go on structural areas, lighter ones on interactive elements.
- **Avoid hard dividers under floating chrome where a scroll-edge effect works.** `scrollEdgeEffectStyle` is macOS 26+, so wrap it in `if #available` (the deployment target is macOS 15).
- **Dim the background only for modal tasks** (sheets). Panels you use alongside your work, like progress or the transcript, don't get a scrim.

### Typography and color
- **Use the system font with semantic text styles** (`.title2`, `.headline`, `.body`, `.callout`, `.caption`). Don't use fixed `.system(size:)` unless there's a stated reason. A big display number may use a fixed size, but it must scale with `@ScaledMetric`. Note: on the Mac these styles are fixed sizes (macOS doesn't apply Dynamic Type to SwiftUI apps, and setting `dynamicTypeSize` has no visible effect there). They exist so the iPad version scales. Real text-size control on the Mac would need an in-app setting.
- **Build hierarchy from weight, size, and spacing together.** Don't hand-tune `.tracking` (the system font already adjusts tracking by size). Use `.monospacedDigit()` for clocks and times.
- **Use semantic colors only** (`.primary`, `Brand` colors, and system red for recording and errors), so light and dark mode both work. No hardcoded RGB in views.
- **Don't use colored body text on pale backgrounds.** Pure orange or green text is unreadable in light mode. Chips mix their color toward `.primary`. Elsewhere, color the number or icon and keep the words `.primary`.

### Accessibility (required, not optional)
- **Reduce Motion** (`@Environment(\.accessibilityReduceMotion)`): swap moves, scales, and springs for short opacity crossfades. Keep the feedback, drop the movement.
- **Reduce Transparency** (`accessibilityReduceTransparency`): use solid backgrounds instead of materials.
- **Increase Contrast** (`colorSchemeContrast == .increased`): use stronger borders and near-solid fills.
- **Avoid motion that bothers people:** no looping or oscillating animation, and no large moving backgrounds.
- **Every control has an accessibility label.** Icon-only buttons and `TextField("")` need one.
- **Never disable a text field while Ahiru is working.** Let the student keep typing; only the Send action waits.
- **Things that look like links must be links.** Brown-orange (`Brand.link`) text is clickable; times that don't jump anywhere are `Brand.inkSecondary`.
- **Keyboard on the Mac:** every main action has a shortcut that's shown in the UI. Prefer ⌘ or ⌃, because text fields eat ⌥ + letter.
- **iPad:** touch targets are at least 44 pt.

### Structure and wording
- **Wayfinding:** every screen answers "where am I, where can I go, how do I get out?" Never trap the student. Side trips and paused sessions always show the way back.
- **Specific labels beat generic ones:** "That didn't click", "Make my review", "Save for my TA". Name things for what they contain.
- **Keep controls next to what they affect.** Show the common path first and put advanced options one level deeper.
- **Do less, better.** A feature has to earn the student's attention. Cut anything that doesn't.

### Before calling UI work done
Run the app (`scripts/run.sh`, with `AHIRU_DATA` set to a scratch folder for tests) and check the change:
- **Dark and light mode.** To force light mode without touching system settings: `open --env AHIRU_DATA=… build/Build/Products/Debug/Ahiru.app --args -NSRequiresAquaSystemAppearance YES`.
- **Reduce Motion.** It can't be faked per app, so check that the code path uses the `Motion` helpers. Ask Max to try it with the setting on if the motion matters.
- **Nothing floating covers controls** you're about to use.

Say in the summary which of these you actually checked.
