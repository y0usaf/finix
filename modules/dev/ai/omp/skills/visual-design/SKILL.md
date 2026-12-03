---
name: visual-design
description: Design, redesign or critique anything that is looked at — web pages, app and compositor UI, TUIs, slide decks, diagrams, charts, posters, motion — and prove it by rendering and inspecting the pixels. Use when building or polishing a visual artifact, when cloning an existing look, when something reads as generic, templated or "AI-made", or when deciding type, color, proportion, space, depth or motion.
---

# Visual Design

Design is deciding what deserves attention, in what order, at what size, and with what silence around it. It is not decoration applied to logic. The work is finished when nothing can be removed without loss.

**The law: never ship pixels you have not looked at.** If you have not rendered the artifact and inspected the image yourself, in this session, you have not designed it — you have typed at it. §8 gates everything else.

## 0. Settle four things before the canvas
1. **Material** — what can actually be shown: real copy, real numbers, real imagery, real data. Take inventory before shaping: what is real, what is pictured, what is absent. Absent material is a constraint, not a licence. Never invent metrics, testimonials, logos, users, prices, dates, uptime. Sample data is labelled sample (`example.com`, `Example Kitchen`), never shaped like a claim.
2. **Mode** — Persuade (landing, launch, editorial), Operate (tool, dashboard, settings), Read (docs, long-form), Present (slides), Diagram (structure, flow). The mode picks the rules: Operate wants one family, a 1.125–1.2 scale, fixed rem, 150–250 ms motion and no display voice; Persuade may carry a display face, fluid display type, decisive jumps and a longer authored sequence.
3. **One idea per frame, one primary action.** A frame is a viewport, window, panel, slide, or node cluster. If it needs a caption to explain itself, it is two frames.
4. **Register** — commit to an extreme and name it: editorial, brutalist, soft, utilitarian, luxury, playful, technical, terminal, austere. "Clean and modern" is the absence of a register, and absence is exactly what the default draft produces.

**Kill the reflex.** Centred hero, three equal cards, tracked-caps eyebrow, purple gradient, neon on near-black, emoji as icons — that is the prior, not a decision. When the axis is free, decide by a rule instead of a preference: draw the register from a set you did not reach for first, then run the **mirror test** — would a neighbouring brief in this category receive this exact combination? If yes, change one structural decision and say which. Aim for a **signature**: one thing the viewer remembers (a 4× type jump, a full-bleed subject, one real number set huge because it is the point, a single authored motion moment).
**Two named tests.** *Memory test*: someone leaves after one frame — what do they describe an hour later? "A mood" means uncommitted. *Skeleton test*: strip the copy — does the bare structure still say what this is?

## 0.5 Creative Divergence (Raise the Ceiling)
Anti-slop raises the floor; it does not raise the ceiling. Pure constraint without divergence produces polite, forgettable SaaS minimalism. When a brief asks for original craft or a signature look, run this protocol before laying out a single box:

1. **Ban the default idiom.** Name the 2–3 most predictable patterns for the domain (cards for a dashboard, bar charts for a budget, sidebar+table for a tool) and forbid them.
2. **Invent a physical or graphic metaphor.** Generate 3 structurally distinct metaphors (e.g., fused metaball liquid vessels, topographic elevation contours, oscilloscope trace, frosted optical lens, tactile hardware dial) and commit 100% to the sharpest one. Never hedge by mixing two.
3. **Cross-domain aesthetic collision.** Never borrow a look from another app in the same category. Collide the domain with one *non-software* visual grammar: Swiss International print, 1970s aerospace flight manuals, 90s WipEout/Designers Republic industrial graphics, Japanese transit signage, botanical/anatomical plates, or Braun/Sony hardware.
4. **Use real visual primitives, not just `<div>` boxes.** Reach for SVG filters (gooey metaballs, displacement), Canvas/WebGL shaders, procedural vector geometry, hairline coordinate grids, and architectural typography (vertical, oversized, bleeding off edges, layered behind diagrams) as first-class UI.
5. **Diverge → Render → Kill → Mutate.** For exploratory work, produce 3 structurally different directions (different metaphors, not palette swaps), render all 3, kill the safe/average ones on sight, and push the boldest one further until it feels inevitable.

## 1. Reference-First Dissection
Never improvise from a vibe. If a reference exists — a screenshot, a competitor, the live product, the user's current UI — dissect it before drawing. If none exists, source one real screen from the medium you are working in, not "a modern SaaS look".
- **Measure, don't vibe.** Read actual values: type sizes and the ratio between them, container width and gutters, column count, spacing steps, radii, border weights, accent footprint as a fraction of the surface, durations, easings, contrast pairs.
- **One observation is one sample of a rule.** Vary width, height, state and input until you know what drives each change. A layout inferred from a single screenshot is a guess wearing a measurement's clothes.
- **Classify what drives each difference** — scroll, click, hover, time, or input — and reproduce it with the input a real viewer uses. A click standing in for a scroll-driven section is a different artifact.
- **Name the five load-bearing moves** in five lines: what carries hierarchy (size? weight? ink? position?), the one-idea-per-frame rhythm, the grid and its edges, the depth language, the motion budget. If you cannot name them you will copy the skin and miss the design.
- **Separate mechanism from skin.** Proportion, rhythm, hierarchy logic, choreography transfer. Their typeface, photography, copy, code do not — a same-named substitute face or icon has different metrics, so work from the actually-loaded file. Never ship a reference's layout and copy as your own, never draw a look-alike of a real mark, never pass stock off as the client's product, people or place.
- **Write a five-line design contract** and build to it: palette roles · type roles · grid and edges · spacing step · motion budget + signature. One artifact, one contract. Re-read it before each build step — drift mid-build is the tell that you are improvising.
- **An existing system is append-only.** Extend it in the project's own idiom; a page-level choice beats the master, the master beats the defaults, and a documented master is never overwritten without permission. A documented convention settles taste; it never excuses a rule violation.
- **Extract from the medium's own canon.** A deck's reference is a good deck; a TUI's is a good TUI; a diagram's is a good diagram. Importing another medium's idiom is how a transplant happens.

## 2. Anti-Slop Laws
Each of these substitutes for a decision: a signature of unconsidered generation, not a style. Banned in every medium; a brief that *names* one can earn it, nothing else can.

**Scaffolds** — structure standing in for a decision.
- An eyebrow or kicker above a heading. The one absolute ban: no brief earns it back.
- A badge or "Introducing…" chip over the headline: decoration posing as information.
- Section numbers `01 / 02 / 03` with no informational job.
- Three equal cards in a row; the hero-metric template (big number, small label, supporting stats, accent); an icon tile stacked above every heading.
- Cards inside cards (always wrong), a bordered box inside a well, a card as the default container for plain content.
- A one-sided accent bar down a rounded box, in any colour, for any state; a thick coloured border fighting the radius.
- A modal for a task that needs neither interruption nor protected focus.
- Decorative status dots; middle-dot meta strings (`Design · Motion · 2025`).

**Costume** — borrowed authority.
- Purple/blue/violet gradients, the reflex "AI palette"; gradient text, where emphasis should come from weight or size.
- Neon glow on dark, chromatic halos, radial background halos, decorative spotlights, aurora blobs.
- Glass blur as house style rather than one specific effect; blueprint grid lines; repeating-gradient stripes; scanlines; grain on everything.
- Fake terminal chrome, hand-drawn browser windows, a stamped `LABEL // 2025`.
- Hard offset block shadows outside a genuinely neobrutalist world; a zero-offset coloured halo standing in for elevation; a hairline plus a wide soft shadow ("ghost card") floating with no ground.
- The editorial reflex: italic serif display headline, italic label beside roman body.
- A small card rounded into a blob — ~44 px reads as a capsule, not a card.
- Emoji or unicode glyphs as an icon system; monospace as a costume for "technical" rather than for code, data or measurement.
- Shape-assembled illustrations, hand-coded blob mascots, and geometric masks approximating a photographic subject's edge — worse than omitting the image.
- Shadows on text; nested radii that disagree; a platform control reinvented for flavour.

**Mud** — contrast that was eyeballed instead of measured.
- Grey text on a tinted surface; flat grey text over a translucent one; thin light type on a light ground.
- 12 px body; 5%-alpha hairlines carrying the whole structure; pure `#000`/`#fff` surfaces.
- Five hues distributed timidly; one gap value repeated until everything weighs the same; justified text; all-caps body copy.
- A default system face doing the job of a display voice; one face everywhere with no voice contrast; the beige-paper "tasteful default" — the anti-purple reflex is now its own rut.

**Fake** — content that cannot survive a second look.
- Lorem ipsum shipped; `John Doe`, `Acme`, placeholder avatars in a finished screen.
- Invented statistics, quotes, logos, "99.98% uptime", a badge where proof should be.
- "Scroll to explore" with a bouncing chevron; an empty state reading "No data".
- Any rounded rectangle standing in for the product, the photograph or the chart; a raster at 3% opacity under an overlay — a compliance token, not material; broken or placeholder image sources.
- Generic marketing claims ("supercharge", "world-class, enterprise-grade, next-generation"), forced contrast ("Not a feature. A platform."), em-dash overuse.
- Process words inside the artifact — `Option A`, `Preview`, `v2`, file paths, brief fragments. Names belong in the message, never on the canvas.

**Collision and drift** — a few pixels that read as a bug.
- Overlapping or covered text; a label crossing an edge; a legend standing in for direct labels; truncation with no way back.
- Digits that reflow while counting; an element a few pixels off the shared edge; mixed container widths; a half-filled last row; mixed radii or icon stroke weights; two elements 10% apart in size.
- A heading closer to the previous section than to its own; an overlay clipped by its container; a first viewport lopsided by accident rather than by composition.

**Motion wallpaper** — motion as ornament.
- Everything fading in on scroll; parallax on text; scroll-jacking; auto-rotating carousels; auto-scrolling marquees; shimmer on static content.
- Cursor followers, blinking decorative cursors, decorative loops on persistent elements, a count-up on page load, charts redrawing from zero on mount.
- A stagger on hover or keystroke; bounce or elastic easing on a dialog; any reveal handler that can leave content at opacity 0.

**Ported identity** — someone else's design wearing your logo.
- A brand recalled from memory rather than read; a reference's layout and copy shipped as your own; a stock photo presented as the client's product.
- A web idiom dropped into a native shell: reinvented nav bar, web-shaped buttons, hover-dependent affordances, bottom-only navigation that ignores the system back gesture.

**Whole looks to refuse on sight**: the 2022 look (purple gradient, glass panel, neon glow) · the beige-paper/italic-serif/editorial-label look · the bold-border/hard-shadow/sticker-badge look. Each is a costume with one owner; take the mechanism, never the outfit.

## 3. Restraint & Negative Space
- **One focal hero per surface.** Everything else sits at least one step down in size, weight or ink. If two things compete, the surface has no hero.
- **80% of the frame is breathing room.** Completeness is not density. Past ~4/10 density — roughly four significant elements per frame — split the frame. Cockpit density is earned only by tools operated daily.
- **Group by space, then tint, then hairline.** Never a border first. Gap between groups ≥ 2× the gap inside one (8 inside → ≥16 between). Space above a heading ≥ 2× below it: the heading belongs to what follows.
- **Strip until removal costs meaning, then stop.** After the first pass that feels done, remove 20% of the elements and re-render. If nothing was lost, the cut was overdue. Two signatures cancel; keep exactly one.
- **Deletion is the quality move.** Merge the two things that always travel together, drop the edge the layout already implies, drop the label the value speaks for, drop the sentence that repeats the heading. Say no to good ideas to make room for one great execution.
- **The resting frame is the deliverable.** Anything reachable only on hover, focus or interaction is absent in print, export, embedding and screenshot — so if it carries a fact, it belongs in the default frame.
- **Empty is a state, not a failure.** Empty space is not a vacancy to fill with a card or an illustration. An empty state teaches the interface or names the action; it never says "nothing here".
- **Progressive disclosure over compression.** ≤4 visible choices at any decision point — working memory holds about four. Hide, group, or sequence the rest.
- **One constraint set is the design.** One accent, one depth language, one radius logic, one spacing scale, one icon family, one motion vocabulary. Variety is not richness; it is noise with a budget. A second family, accent or shadow earns its place by a named job, never by variety.
- **Mass beats evenness.** A large quiet field against one dense cluster outranks medium-weight everything spread uniformly.

## 4. Typography & Hierarchy
- **Roles, not sizes**: display, heading, body, label, metadata, data, figure/code. Each role pins size + line-height + weight + ink, so one decision sets four. Hierarchy comes from weight, ink and space as much as from size.
- **One or two families.** A serif over a sans reads deliberate; two near-identical sans faces read as an accident. A third family needs exactly one job only it can do (wordmark, headline figure, code). Product UI usually needs one.
- **Scale ratio**: 1.25 from a 16 px body on Persuade surfaces; 1.125–1.2 on Operate surfaces, fixed rem not fluid. Fluid clamp sizing is for display type only — a fluid heading that shrinks in a sidebar looks worse, not better. Display caps around 6 rem.
- **Steps must be visible.** Adjacent roles 10% apart read as a mistake; primary vs secondary should differ 2–4× in size, weight or ink. Count your sizes: more than six is a system you did not design.
- **Line-height by role**: display 1.0–1.15 (tighter as it grows), headings 1.2–1.3, body 1.5–1.65, prose 1.65–1.75. Lead inversely to measure; anything wrapping to 3+ lines needs ≥1.4. Unitless, always.
- **Measure 45–75 characters** (65–75 for prose); cap headings in `ch` on the element. Data tables may run past 120 ch; prose never runs the container width.
- **Weight**: three maximum, chosen as extremes (300/800, 400/700). Nothing lighter than 400 below 18 px. Light text on dark needs one weight step up, slightly more tracking, slightly more leading.
- **Tracking**: −0.01 to −0.04 em at display sizes (floor −0.04), 0 at body, +0.04 to +0.08 em on short uppercase labels only. No manual kerning fixes. Tracking and leading are size-specific; a single global value is a bug.
- **Optical fixes, counted**: icon-side padding = text-side − 2 px; play triangles shift +2 px right; asymmetric glyphs are fixed in the path, not with margins. Centre on the rendered glyph, not the box.
- **Wrapping**: balance on headings (engine-limited to ~6 lines), pretty on paragraphs and captions, default on 10+ line text. Break a heading only between phrases, and check that break at every width it renders at. No straggler on a last line, no stub last line on a heading.
- **Numerals and glyphs**: tabular figures wherever numbers change, align or compare; proportional for display numbers. Curly quotes, true ellipsis, non-breaking space inside units and shortcuts (`10 MB`, `⌘ K`), loading labels end in `…`.
- **Labels, captions, table heads, nav**: the body face one step smaller, sentence case, untracked. Raw monospace for UI chrome is a defect — mono earns its place only where the material is code, figures or a terminal, and then the whole scale usually rises one or two steps.
- **A heading is one weight, one style, one colour.** No italic word inside a roman head; stress comes from a line break or a size change. Sentence case beats Title Case In Every Row.
- **Text that moves must not move its box**: reserve the bold width where hover bolds a label, stack the longest button label in one grid cell, reserve a line under each field for its error, keep a transparent border in every state.
- **Floors**: body 16 px (17 pt on iOS), UI text 13–14 px, never below 11 px; input text 16 px on touch; heading levels descend and never skip.
- **Hit targets**: 44×44 px, 40×40 in dense desktop UI, 48 dp with 8 dp gaps on Android — grown by an invisible overlay, never by growing the layout.
- **Delivery**: load only the weights used, declare a metric-compatible fallback so text is never invisible and nothing reflows. Antialiased smoothing once at the root, never per element.
- **Squint test**: blur your eyes. If you cannot rank every text element in one pass, there is no hierarchy — fix weight and space before touching size again.

## 5. Color, Surface & Depth
- **Semantic roles, never hexes**: canvas, surface, ink, muted, rule, action, accent-ink, focus, selection, plus state roles (hover, selected, disabled, loading, error, warning, success, info). Every literal lives in the role block; primitives are named by hue, roles by job; components never touch a raw primitive.
- **Build ramps in a perceptual space** (OKLCH: lightness 0–1, chroma 0–~0.4, hue 0–360). Equal lightness steps look equal; hue stays stable as lightness moves; a ramp drifting >10° across steps is visibly wrong. Hold chroma as a *percentage of each hue's maximum* when lightness is shared — cyan and green clip far earlier than orange and purple (at L 0.5, purple reaches C≈0.29, cyan only ≈0.09). Out-of-gamut colours lose chroma at constant lightness and hue; never let a channel clip. Wider-gamut displays take a higher-chroma override as progressive enhancement, with the narrower value as the base.
- **One accent, as a signal not a fill**: under ~5% of any frame in a Restrained posture — one active state, one focus ring, one primary control, the one series a chart argues from. Declare the posture: Restrained (<5%), Committed (one colour carries 30–60% of the surface), Full palette (3–4 named roles, each with a job and a footprint), Drenched (the surface *is* the colour). Never five hues distributed timidly.
- **Tint neutrals** a few percent of chroma toward one anchor hue and keep them consistent. A warm grey beside a cool grey looks like two projects.
- **Contrast, measured in the rendered pixels**: normal text and placeholders clear APCA Lc 60 (aim 75) or WCAG 4.5:1; large text Lc 45 / 3:1; icons, focus rings, field edges and chart marks Lc 30 / 3:1 — against the surface it actually sits on, after tinting and alpha. A light ground (L>0.85) wants ink below L 0.45; a dark ground (L<0.25) wants ink above L 0.75. To fix contrast, move lightness only — chroma barely helps.
- **On coloured surfaces, tint secondary text from that hue**, never grey. Never encode meaning in colour alone: pair it with a label, a shape or a position.
- **Climb the surface ladder**: void → hairline → tinted well → card. A card is only for content that is independently interactive or of a different kind. Never white cards on a tinted ground.
- **One depth language.** Borders *or* shadows, one soft elevation maximum, an elevated surface never darker than its canvas, shadows tinted toward the background hue. Stack a 1 px ring + a short lift + an ambient blur; in dark mode collapse to a single light ring, because layered depth is invisible there. Translucency is material, not decoration: one translucent layer, never stacked, with heavier blur and a deeper shadow as the surface grows.
- **Concentric radii**: outer = inner + padding (+ border). Release the rule when padding exceeds ~24 px and treat the layers as separate surfaces. An identical radius on both reads as a bug at any other padding.
- **Hairline restraint**: shadow-as-border on varied backgrounds (images, gradients, dark), a real border for dividers, table cells, input outlines and focus. A 1 px inset 10% black/white outline on images, never tinted, never the accent — a tinted ring reads as dirt on the edge.
- **Dark mode is derived, never inverted.** Re-derive paper and ink, lift accents so they survive the dark ground, replace shadows with rings and surface steps, then re-check every pairing. A flipped light palette is the commonest dark-mode failure.

## 6. Motion & Micro-interactions
- **Decide whether to animate at all, by frequency.** Seen 100+ times a day (command palette, keyboard shortcut, arrow-key navigation): never — at that frequency any duration reads as delay. Tens of times a day: colour and opacity only, ≤150 ms. Occasional (modal, drawer, toast): standard. Rare (onboarding, success): may carry delight.
- **Name the purpose or do not animate.** Valid: feedback, spatial consistency, showing a state change, explaining a relationship, preventing a jarring cut. Invalid: "it looks cool" on something frequent. Motion with no job is animation debt.
- **Durations**: press feedback 100–160 ms; tooltip and popover 125–200; dropdown and select 150–250; modal, drawer, sheet 200–500; toast ≈400; a deliberately authored focal entrance 500–800. Everything routine stays under 300 ms — long feedback reads as latency.
- **Easing**: custom curves, not the defaults. Entrances `cubic-bezier(0.23, 1, 0.32, 1)`; on-screen movement `cubic-bezier(0.77, 0, 0.175, 1)`; sheets and drawers `cubic-bezier(0.32, 0.72, 0, 1)`; plain ease for colour and hover; linear only for progress. **Never ease-in for UI** — it delays the first frame, and the first frame is the one the user is watching.
- **No bounce by reflex.** Springs default critically damped (response 0.3–0.4 s); bounce 0.1–0.3 only where a real gesture carried momentum, zero when a button triggered the change. An odd-feeling spring is usually under-damped: raise damping before changing anything else.
- **Exit is faster and quieter than entrance**, ~60–75% of it, with a small fixed offset in the direction of travel rather than the full container height — unless spatial return is the point. Exits fire together; never reverse-stagger them.
- **Slow where the user decides, fast where the system responds.** A hold-to-confirm fills linearly over ~2 s; releasing or cancelling snaps back in ~200 ms. Never symmetric timing on a press-and-release.
- **Never animate from scale(0)**: start at 0.95–0.97 with opacity 0 (popover 0.95, modal 0.96, tooltip 0.97). Popovers, menus and tooltips scale from their trigger's origin; modals stay centred because they are not anchored. Press feedback is 0.95–0.98 over ~150 ms, on pointer-down, interruptible.
- **Prefer interruptible mechanisms**: transitions that retarget mid-flight over keyframes that restart; springs for anything a gesture can reverse, because they keep velocity when interrupted. Never `transition: all` — it fires transitions you never designed and blocks optimisation.
- **Direct manipulation is 1:1**: while the pointer is down there is no easing and no duration; physics resumes on release. Ignore extra pointers mid-drag, honour the grab offset, require ~10 px of movement before committing to an axis, and let a boundary resist (elastic ≈0.2) rather than stop dead — damping is what makes a boundary legible.
- **Dismiss on distance or velocity**, not distance alone — a flick should not have to travel. An element leaves along the axis it arrived on; a dismiss direction the element never moved in has to be learned by the user.
- **One entrance per container.** If the panel slides in, its content is already there — never animate a parent's arrival *and* stagger its children.
- **Stagger as a wave, not a metronome**: 30–80 ms between items, shrinking as the group proceeds; cap the group at ~300 ms (items past the fifth share the fifth delay) and a page entrance at ~500 ms. Travel by role — lead 12 px, support 8 then 6 px, decoration fades in place. Stagger never blocks interaction and never applies to hover, keystrokes or tab flips.
- **20–50 ms of overlap** makes a handoff read as one gesture; a crossfade that still double-exposes can be bridged with a 2–4 px blur (keep any animated blur under 20 px — it is expensive, as is an animated shadow).
- **Hover is one signal** that raises contrast or lifts 1–2 px, applied to a child rather than to the element under the pointer (it would slide out from under the cursor near the edge). Gate hover behind a capability query so touch devices do not keep stuck states; once one tooltip in a group is open, its neighbours open with no delay and no animation.
- **State is designed, not defaulted**: rest, hover, focus-visible, active, selected, disabled, loading, empty, error. Hover and focus are *more* prominent than rest, never dimmer. Focus is instant, high-contrast and never covered by sticky chrome. An interface with only rest states is a picture of one.
- **The budget**: transform, opacity and filter are compositor-cheap; a frame is 16.7 ms at 60 Hz and 8.3 ms at 120 Hz. `width`, `height`, `top`, `left`, `margin` force layout and are never animated (a measured accordion height, kept short, is the one exception). Bound blur, shadow and filter work to small regions; apply `will-change` only during a known animation, and only after you have seen the stutter.
- **Reduced motion is an alternative, not an off switch**: drop spatial movement, overshoot and loops; keep the opacity, colour and state change that carries meaning; if the sequence *is* the explanation, cut between frames instead of disabling it.
- **One authored moment per surface.** A page where every section fades in has no entrance at all.

## 7. Medium-Native Adaptation
The floor is universal; the grammar is not. Importing another medium's idiom is how work reads as a transplant.
- **Web**: the first screen says what this is, for whom, with one hard fact and one action, all visible at 1280×800 without scrolling. One capped, centred container whose gutters grow on wide screens while measure and columns do not. Breakpoints come from content, not device names: hold the layout until it stops fitting. Check the narrowest real width and 200% zoom; no horizontal overflow ever, and a stable scrollbar gutter so nothing shifts. Theme the browser's own surfaces — selection, caret, scrollbar, focus ring, underline offset, native control colours — they belong to no design system until you claim them.
- **Native / compositor UI**: obey the host — window controls, titlebar height, system accent and font stack, platform radii, safe areas, system back gesture. Reinventing a platform control for flavour is the most common native slop. Hairlines over heavy borders; elevation only for what truly floats; rows denser than web (32–40 px) but focus unmistakable and never animated.
- **TUI**: the unit is the character cell. Design on a cell grid in one monospace face, align by column, use box-drawing for structure. No gradients, shadows, images or non-glyph icon substitutes. Hierarchy comes from position, blank lines, dim/bold/reverse and one accent from a palette the terminal actually guarantees (16-colour fallback). Never exceed terminal width; 80 columns is a real case; wrap whole rows rather than truncating in place.
- **Slides / fixed canvas**: author on a fixed stage and scale it whole, letterboxing rather than reflowing; a frame that overflows splits into another frame, never shrinks into cramped type. One idea per frame; declare density up front (speaker-led: 1–3 lines at large size; reading-first: 4–8 structured items). Titles share a baseline, body a measure, folio a position, frame after frame. Never the same composition twice in a row; end on a quiet frame.
- **Diagrams**: choose the semantic pattern before the visual type — fan-in, lifecycle, layer stack, before/after. Every node is a distinct idea; two nodes that always travel together are one node. Every edge carries information or is deleted. Budget ~9 nodes, 12 edges, 2 callouts; past that, split into overview and detail instead of shrinking. 1–2 focal nodes take the accent. Orthogonal or 45° routes, edges behind nodes, nothing passing behind a non-endpoint, labels on an opaque mask with a gap from the stroke, fanned attach points where several edges share a side, direct labels over a legend. If a reader would learn more from one sentence, do not draw it.
- **Charts**: one message per chart; bars from a zero baseline; one axis and one consistent scale; direct labels over legends; no 3D, no double axes, nothing that encodes nothing, no series you invented. Colour is a secondary encoding behind position and length.
- **Motion / video**: the frame is the unit, so compose for the still and let motion add continuity. Where a sequence is assembled from pieces, join on the *rendered* boundary frames and crossfade a few frames as insurance — the source stills will not match. Keep content complete and readable at rest; motion adds no fact that only motion carries. Vary pace per beat (dwell where the copy peaks, brisk in transit), never remap the joins.

## 8. Mandatory loop: render → inspect → critique → iterate
No artifact is done until its pixels have been inside this conversation. Budget two rounds minimum; the first render always exposes something the source did not.
1. **Render the real artifact**, with real content, at real sizes, in the states that matter (rest and hover/focus, empty and full, smallest and largest). Any renderer that yields a PNG is legal — headless browser screenshotting HTML/SVG/deck pages at a fixed window size; the compositor's screenshot tool for a native window; a captured terminal buffer rasterised through a monospace font; frame extraction at 4 fps for motion. A markup dump, a computed-style table or a paragraph describing the layout is **not** a render; if a tool is missing, find another path.
2. **Emit every frame into the conversation and look at it** — from `py`:
```python
__omp_emit_image({"mimeType": "image/png", "data": open(path, "rb").read()})
```
Whole frame first for the squint test on real composition, then crop into the regions you doubt. With a reference, build a side-by-side montage at identical width and compare the pair, never your memory of it.
3. **Critique against the rubric and name defects with a location.** "Looks good" is not a finding; a finding is a reason to look closer, not a verdict.
   - *Attention and structure*: what does the eye land on first, and is that the intended thing? One idea per frame? Does the frame balance, or is it half-empty at the bottom while the top is cramped? Design specificity — could an unrelated product ship this unchanged, and would a hostile reviewer call it a template?
   - *Geometry and text*: do all edges line up, or is something a few pixels off, half-filling a row, mixing radii? Anything overflowing, colliding, truncating badly, unreachable or unreadable at the smallest size? Is the type scale visibly a scale? Do all gaps come from one scale? Is the measure 45–75 characters?
   - *Material honesty*: is body contrast ≥ Lc 60 / 4.5:1 *in the pixels*, not in the tokens? Is the accent inside its footprint? Is anything invented, placeholder, process metadata or mislabelled? Walk the states a real user hits: 0 items, 1000 items, a long name, an error, a mid-flow refresh, a keyboard-only path.
4. **Fix the largest visible defect first** — geometry, then missing or fake content, then type and wrapping, then spacing, then motion — and re-render, re-emit, re-critique. Judge alignment, contrast and overflow in pixels only. One batched inspection, one fix batch, at most one confirming round; stop when a round yields only cosmetic nits. Compare at an identical viewport, scroll position and state, after fonts, media and reveals have settled. For anything user-facing, hand the screenshots to a fresh pair of eyes with only the brief and ask for the three worst defects, ranked. Never argue with the screenshot; the screenshot is the ground truth.
5. **Report what you actually checked**, plus every check you could not run, every stand-in and every assumption. Rank findings by impact — blocking, major, minor, polish — and never bundle two defects into one line or average a severe one down because the surface is small. Separate measured from derived from inferred, and write **not verified** rather than a finding. A fabricated "pixel-perfect" claim is the worst output this skill can produce.

## 9. Definition of done
- [ ] Rendered at the smallest and largest supported size, in the states that matter, and the images were emitted and inspected in this session.
- [ ] One idea per frame, one primary action, one signature element you can name out loud.
- [ ] Edges aligned, gaps from one scale, nothing overflowing, colliding or badly truncated; the resting frame carries every fact.
- [ ] Contrast measured in the render: normal text ≥ Lc 60 / 4.5:1; large text, icons, focus ≥ Lc 45 / 3:1.
- [ ] One accent inside its footprint; surfaces climb the ladder; one depth language; radii concentric; dark mode derived rather than flipped.
- [ ] Every control has rest, hover, focus, active, disabled (plus loading and error where relevant), and focus is instant and obvious.
- [ ] Motion: one authored moment, transform/opacity/filter only, exits faster than entrances, reduced motion honoured, content visible without it.
- [ ] No invented facts, no placeholder content, no process metadata, no stock passed off as the subject, no item from §2 surviving in the render.
- [ ] Nothing here would survive unchanged on a different brief.
