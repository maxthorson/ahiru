// The demo lecture. Everything here is SIMULATED: the transcript was written for the
// demo (not a real professor or recording), and the notes/marks are what a student
// might have captured in class. The UI labels it as a sample.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));

export const SAMPLE = {
  title: 'Series circuits (sample lecture)',
  course: 'PHYS 208 (sample)',
  vtt: () => fs.readFileSync(path.join(here, 'series-circuits.vtt'), 'utf8'),
  notes: `Series = one loop, no branches
I same everywhere?? (KCL)
R_eq = R1 + R2
V = IR on each resistor, drops add to battery V (KVL)
12V, 2Ω + 4Ω → 2A, 4V + 8V
power: P = IV = I²R  → bigger R hotter in series
HW 1-6, #5 is hard`,
  marks: [
    { t: 85, kind: 'lost', text: 'How is the current the same if the resistor resists it?' },
    { t: 302, kind: 'question', text: 'If current isn’t used up, what IS the resistor using up? Energy how?' },
    { t: 448, kind: 'question', text: 'Rabbit hole: if electrons drift at mm/s, how does the light turn on instantly?' },
  ],
};
