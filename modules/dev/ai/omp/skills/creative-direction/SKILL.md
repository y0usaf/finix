---
name: creative-direction
description: Originate a visual point of view before touching a medium — name an aesthetic philosophy, derive a cohesive named theme (palette roles + type pairing), design a seeded generative system, and commit to one spatial/typographic stance. Use for distinctive identity, signature looks, generative or algorithmic artwork, poster/canvas composition, brand or deck theming — or when work is technically correct but forgettable. Pairs with visual-design, which owns the anti-slop floor and the render → inspect loop.
---

# Creative Direction

Two skills, one pipeline. `visual-design` is the **floor**: reference dissection, the anti-slop bans, type/color/geometry law, contrast measured in pixels, and the mandatory render → `__omp_emit_image` → critique loop. This skill is the **ceiling and the origin**: what the artifact believes, what generates it, and which decisions could not have been made for any other brief.

**Direct here, execute there.** Every rule below produces a decision; `visual-design` executes and proves it in pixels. Nothing leaves this skill unrendered.

**The law: no artifact before a named philosophy.** If the movement cannot be named in two words and defended in five sentences, you are about to ship the prior — the statistically average output for that medium, wearing a new palette.

## 0. Intake — three facts before the first mark

State, in three lines: **subject** (concrete, never a category), **audience**, **primary job** (what the person does or understands because this exists). If the brief supplies none of them, invent one plausible set and say you invented it — then design against it (`frontend-design`). Vague direction is not freedom; it is an unstated subject that will be replaced by the average of the medium.

## 1. Philosophy gate — five fields, not five paragraphs

`canvas-design` and `algorithmic-art` both open with "write a manifesto for an art movement, then express it." Keep the mechanism, drop the poetry: a manifesto that could describe any artifact is decoration. Emit exactly this, in this order, before any code or canvas:

```
MOVEMENT — <1–2 words, a noun phrase, never an adjective pair>
1  BELIEVES      one sentence the artifact argues. Falsifiable, not a mood.
2  CARRIES       the channel that does the arguing: space / colour / repetition /
                 material / motion / scale. Exactly one primary, one support.
3  REFUSES       the default idiom banned for this brief, named explicitly.
4  PERTURBS      how it responds to a change of seed, scale, or density —
                 what stays invariant, what is allowed to differ.
5  CRAFT PROOF   three commitments a hostile reviewer can check in the render.
```

Field 5 is where both source skills' "repeat that it must look meticulously crafted, painstaking, top of field" instruction lands, honestly: self-praise in a manifesto changes nothing; a checkable commitment does. "Edge marks sit on a 24-column grid at every density" is craft. "Painstakingly refined by a master" is a wish.

Naming: *Chromatic Silence*, *Field Dynamics*, *Geometric Silence* — a claim about method, not a genre label (`algorithmic-art`, `canvas-design`). Never "Modern & Clean."

## 2. The conceptual seed — the invisible quote

Both source skills demand a **subtle, niche reference** to the subject: "like a jazz musician quoting another song — only those who know will catch it, but everyone appreciates the music" (`algorithmic-art`, `canvas-design`). Operationalized so it cannot degrade into a caption:

- Pick **one** idea from the brief's subject matter — a mechanism, a material, a number, a historical form.
- Encode it in **≥2 structural channels**, never in text. A tide chart becomes a baseline that breathes *and* a mark whose density thins at the horizon — not a caption reading "tides."
- **Announce it to nobody.** If the render needs the seed explained to work, the seed is doing the work of composition instead of depth.
- One seed per artifact. Two hidden references cancel; the viewer reads neither.

Test: a stranger who knows nothing sees a resolved composition; a stranger who knows the subject feels it before they can name it.

## 3. Aesthetic commitment — decide the axes, refuse the average

Ground every choice in the **subject's own world** — its materials, industry, vernacular, audience (`frontend-design`). A toy for 8–11-year-olds and a risk desk do not share a grammar; if the brief names no subject, invent one concrete subject and state it before designing.

Then commit, in writing, before building:

| Axis | The decision required | Failure |
|---|---|---|
| Register | name the extreme: editorial, brutalist, austere, technical, terminal, luxury, playful | "clean and modern" = absence |
| Hero | the one thing the frame is about, in the form most native to the subject (`frontend-design`: headline, image, live demo, single number, motion) | the hero-metric template by reflex |
| Type voice | one family in several roles, or two that are *clearly* distinct (`frontend-design`) | two near-identical sans faces |
| Structure | every divider, rule, number, and border carries information or is deleted (`frontend-design`) | `01 / 02 / 03` on non-sequential content |
| Motion | one orchestrated moment, on load or on a real action; nothing else moves | fade-and-slide on every section |
| Signature | the single thing a viewer describes an hour later | a mood |

**Mirror test** (`frontend-design`'s plan-then-review pass): write the plan, then ask whether a neighbouring brief in the same category would receive this exact plan. If yes, change one *structural* decision — not a colour — and say which.

**Spend boldness once** (`frontend-design`, Chanel): one loud element, everything around it quiet and disciplined. Two signatures is zero.

## 4. Generative systems — seeded procedural randomness

From `algorithmic-art`, generalized past p5.js: **one algorithm, many prints.** The system is the artifact; a single frame is one pull from a plate.

**Anatomy of the system.**
- **Seed.** One integer seeds every stochastic call (`randomSeed(seed); noiseSeed(seed)` — the Art Blocks pattern). Same seed → byte-identical output, always. The seed is displayed, navigable (prev/next/random/jump), and recorded with the artifact.
- **One parameter object.** Every tunable in one place so it can be serialized, reset, and wired to controls. Derive parameters from the philosophy's *properties*, never from a pattern menu — the source's rule, kept literally: quantities, scales, probabilities, ratios, angles, thresholds.
- **Determinism boundary.** What the seed may touch (positions, weights, phases, jitter) versus what it may never touch (palette roles, type scale, structural grid, the signature). Randomize texture, never hierarchy.
- **Termination.** Static system: generate once, stop. Animated: run to equilibrium or N frames. A system with no stated end state has no composition.

**Claim → mechanism.** The philosophy dictates the algorithm; the algorithm is not chosen from a catalogue (`algorithmic-art`). Translate the claim, don't decorate it:

| Philosophy claims | System component |
|---|---|
| order emerging from disorder | random placement + a relaxation/repulsion pass to equilibrium |
| invisible force made visible | field (noise or analytic) + agents that leave only traces |
| self-similarity across scales | recursive subdivision, line weight and angle decaying per level |
| interference | per-element phase, amplitudes summed where elements overlap |
| crystallization | random points, mutual push-apart, cells coloured by size or degree |
| accumulation over time | feedback buffer, trails fading at a fixed alpha |

**Seed-hunting is not design.** Generate wide (tens of seeds), look, and if only a handful resolve, the parameters are under-specified — fix the system, not the luck. Promote at most three seeds; kill the rest without sentiment. A gallery of variations is the deliverable's *edge*, never its centre.

**Medium-agnostic translation of the seed** — same mechanism, different surface:

- **Canvas / poster / deck** — seeded placement within an authored grid; density and interval jitter around a fixed structure.
- **UI / product** — seeded *token* variation (tint temperature, radii rhythm) across themes, never seeded layout of primary actions.
- **Type / data** — seeded sampling for specimen sheets, glyph grids, plot jitter; never a seeded value in real data.
- **Shader / motion** — seed as a uniform: phase offsets, cell hashes, dither patterns; identical frames for identical uniforms.

**Fixed frame, variable work.** `algorithmic-art` splits its deliverable into a fixed chrome (structure, seed navigation, actions) and a variable core (the algorithm, parameters, controls), and forbids rebuilding the fixed part from scratch. Generalize it: settle the **frame** once — the plate size, margins, grid, chrome, control vocabulary — and then vary only the **work**. Re-litigating the container on each exploration pass burns the budget that belongs to the idea, and produces artifacts whose only difference is their scaffolding.

## 5. Spatial composition — museum restraint

From `canvas-design`, which is the strictest of the four sources on this:

- **90% visual, 10% text.** Words are a gesture, a label, an anchor — never an explanation. Information lives in the composition; if it needs a paragraph, it is a document, and a document is the wrong artifact.
- **Clinical observation as a visual language.** Its strongest mechanism, worth stealing whole: treat the abstract subject as if it were a specimen in an imaginary discipline — dense accumulation of marks, patient repetition, systematic reference markers, thin clinical typography, the reverence of a field notebook. Analysing something ephemeral with the rigor of observable phenomena is what makes it read as art rather than as a slide.
- **Nothing overlaps, nothing falls off, margins hold.** Its non-negotiable, and the reason the work photographs well: every element inside the canvas with breathing room and clear separation.
- **Refine, never add.** Second pass = make the existing composition crisper and more cohesive. New shapes and new filters are the amateur move; deletion and re-proportioning are the professional one.
- **A series is a book, not a set of slides.** Additional frames are variations of the same philosophy, telling one quiet story — same plate, different pulls (§4), not new ideas per page.

Courage lives in **scale and edge discipline**: one element 4–10× everything else; type that bleeds or sits vertically; a large silent field carrying the composition; a single mark at the exact optical centre. `visual-design` §3 supplies the density and spacing limits that keep this from becoming a collage.

## 6. Theme derivation — from scene to roles

`theme-factory`'s transferable mechanism is not its hexes (its own themes are four colours plus a system font); it is the **named theme package**: a memorable name, a small palette with assigned roles, a font pairing, and a one-line statement of where it applies. Derive in this order:

1. **Scene, not colour wheel.** Every cohesive palette in the source is a remembered place — *Ocean Depths*, *Golden Hour*, *Desert Rose*, *Arctic Frost*. Name the physical scene the subject belongs to; sample it; that is why the four colours agree.
2. **Three mood words**, then keep the one that is not the obvious adjective. "Calm, maritime, sun-bleached" → build from *sun-bleached*.
3. **Four roles, named by job:** ground, surface, ink, accent. Add one support accent only if it has a stated job. (`visual-design` §5 owns ramps, OKLCH, and contrast; derive here, verify there.)
4. **Font pairing with a reason:** one family across roles, or two that are unmistakably different. Name the pairing's job — *condensed grotesque for the shout, humanist serif for the record* — never "modern sans + serif."
5. **Applicability line.** "Best used for: X, never Y." The constraint is the mechanism: it stops the theme drifting when it is applied to a second artifact.
6. **Show before applying.** Present the theme as one specimen artifact; get the choice confirmed; then apply it unchanged across the whole set. A theme that mutates per slide is a mood.

Custom theme when nothing fits, derived the same way — the derivation is the skill, the catalogue is only a shortcut.

## 7. Words are design material

From `frontend-design`: copy is not filler around the layout, and bad copy makes a good layout read as templated. Write it with the same intent as the spacing.

- **Name by what the person understands, not how the system is built** — "notifications," not "webhook configuration."
- **One job per string.** A heading orients, a label identifies, a control says exactly what happens: "Save changes," never "Submit." An action keeps its name through the flow — the button that says *Publish* produces the toast that says *Published*.
- **Active voice, sentence case, no filler.** Verbs, not adjectives. Nothing apologizes; errors say what happened and how to fix it.
- **Failure and emptiness are direction, not mood.** An error names the cause; an empty state names the next action. Neither is a shrug with an illustration.
- **Tone follows register** (§3): a terminal says six words, a luxury label says three. A different voice per medium is correct; a different voice per screen is drift.
- **Nothing process-shaped on the canvas** — no `Option A`, `v2`, file paths, or brief fragments. Those belong in the message to the user.

## 8. Divergence — three directions, structurally different

When the brief asks for something new, generate **three** directions that differ in metaphor, not palette (`visual-design` §0.5 governs the protocol; this adds the collision rule): each direction must be a *different physical or graphic system* — e.g. topographic contour, oscilloscope trace, transit diagram, botanical plate, fused liquid vessels — each with its own philosophy-gate fields (§1). Then render all three, kill the safe two on sight, and push the survivor until the signature is undeniable. Committing 100% to the sharpest one beats hedging across two.

## 9. Failure modes

- **Manifesto as decoration** — a philosophy that would fit any brief. Fix: field 3 (REFUSES) must name a real idiom, field 5 must be checkable.
- **Seed-hunting** — curating lucky frames instead of specifying the system.
- **Caption-seed** — the hidden reference written out in words.
- **Metaphor mixing** — two metaphors hedged together; both die.
- **Palette swaps as alternatives** — three "directions" that are one idea in three colours.
- **Outfit without mechanism** — borrowing `theme-factory`'s hexes or `canvas-design`'s paper feel without the derivation that produced them (`visual-design` §2 calls this Ported identity).
- **Restraint that never commits** — tasteful, quiet, and indistinguishable from every other quiet artifact. Restraint is the silence *around* a commitment, not a substitute for one.

## 10. Done

- [ ] Philosophy gate emitted: named movement, five fields, before any construction.
- [ ] One conceptual seed, encoded in ≥2 structural channels, stated nowhere in the artifact.
- [ ] Register, hero, type voice, structural logic, and the single signature named out loud; mirror test passed with one structural change recorded.
- [ ] Generative work: one seed → identical output, one parameter object, determinism boundary stated, termination condition stated, wide exploration done and only ≤3 seeds promoted.
- [ ] Frame settled once and reused; only the work varied between exploration passes.
- [ ] Theme: scene-derived, four role-named colours, reasoned font pairing, applicability line, applied unchanged across the set.
- [ ] Text is gesture, not explanation; nothing overlaps; every element inside its margins.
- [ ] Every string does one job, uses the same vocabulary as the control it explains, and names no process metadata.
- [ ] Second pass removed or refined — nothing new was added to look impressive.
- [ ] Rendered, emitted, and inspected via `visual-design` §8; every claim above verified in the pixels, and anything unverified reported as **not verified**.
