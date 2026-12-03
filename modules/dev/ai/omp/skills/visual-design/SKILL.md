---
name: visual-design
description: Design, redesign, review or debug anything visual - pages, native and compositor UIs, TUIs, slides, diagrams, motion pieces. Declares a token system, dissects references before coding, bans generated-design tells, and enforces a render, screenshot, inspect, iterate loop. Use whenever a task touches layout, typography, colour, spacing, surfaces, motion, charts, diagrams, or how an interface looks and feels.
---

# Visual Design

Design is an argument made of space. Three laws sit above every rule here; when a rule and the work disagree, the law wins and the rule gets waived in writing, never quietly.

1. **One idea per frame.** A frame is a viewport, a window, a slide, a diagram sheet, a TUI pane. Each one is about a single thing, and that thing is the biggest thing there. If you cannot name it in five words, the frame is unfinished.
2. **Hierarchy is scale, weight, space and one colour.** Never decoration, never effects, never more boxes. When two elements compete, one of them loses.
3. **Nothing ships unseen.** No visual output is done until it has been rendered, screenshotted, emitted as an image and inspected at full size, by you, in this session.

## Order of work

1. **Dissect** the reference, or take the four answers, and write the brief.
2. **Declare the system** - tokens, scale, ladder, rungs, motion classes. Nothing exists outside it.
3. **Build one frame**, the one that carries the idea, and verify it before building anything else.
4. **Build outward** from that frame, varying composition, then run the full loop.
5. **Close** with the pass line and the single change that would most improve it.

## Floor

Binds every output in every medium. Not waivable, not stylistic, not a matter of taste.

1. Every colour, face, size, space, radius, duration and easing comes from a token set declared at the top of the work. No literals downstream. Optical nudges off the scale: three maximum, each named.
2. Body text at 16px-equivalent or larger, leading 1.5-1.65, measure 45-75 characters. Inputs never below 16px. Text containers get max-width and min-height, never a fixed height - translated strings grow, and the shortest labels grow proportionally most.
3. Contrast: body 4.5:1 (target 7:1); large text, icons, meaningful rules, control edges and focus rings 3:1. Every dark surface swaps its text colour in the same declaration. Grey text never sits on a saturated fill.
4. Two families maximum plus one outlier with exactly one role (wordmark, a single figure, code). Three weights maximum, chosen as extremes: 300 beside 800, or 400 beside 700. Further hierarchy comes from weight, colour and space, not from more sizes.
5. Heading levels descend; a subordinate heading never outranks its parent, and no heading is smaller than body text except a deliberate overline.
6. One accent, used as a signal, under roughly 5% of the frame by default. Never decoration, never a gradient stop.
7. Depth is a ladder: space, then a hairline, then a tinted well, then a card. A card takes a border or a shadow, never both. Never a card in a card, never a bordered box inside a well, never a glow.
8. Motion is transform and opacity only. Arrivals ease out, exits ease in, exits run at 60-75% of the enter. No bounce or overshoot on UI state. Every animation has a reduced-motion end state, and content is visible at rest without scripts.
9. Every interactive element carries focus-visible (instant, never faded in), hover, active and disabled. Disabled uses three channels: opacity, cursor, and the platform's own disabled state.
10. Never invent data. No invented metric, testimonial, logo, count, user, or success message with nothing behind it. A missing fact is a visible slot or nothing - never a plausible number.
11. Labels, captions, table heads, tags and nav items are the body face, one step smaller, sentence case, untracked. Capitals belong to a wordmark, or to a design whose display voice is already uppercase.
12. No emoji as icons, no mixed icon families. One set, one stroke width, sized to the type and aligned to cap height.
13. One primary action per frame. Secondary actions are outlined or typographic and never louder than the primary.
14. One entrance per view, 800ms at most including stagger, once. Nothing loops except a loader or a declared ambient loop, and anything still moving past five seconds can be paused.

## Reference first

When a reference exists - an image, a recording, a live product, a brand, a competitor - dissect it before writing a line. Never eyeball the vibe. Six passes, in this order, written down:

1. **Argument.** What is this frame for? What do you look at first, second, third? Name the focal object and the reading path. A path that is not deliberate is the first thing to fix.
2. **Palette roles.** Count, do not sample: paper, ink, one accent, the neutrals between them, any second hue carrying a job. Record hue angle, chroma and lightness. Neutrals are tinted toward the anchor hue, not neutral grey.
3. **Type.** Measure rendered sizes for display, section head, item title, lead, body, label; divide consecutive pairs to get the real ratio (1.2, 1.25, 1.333, 1.5). Record the families, the weight pairs, tracking and leading per role.
4. **Geometry.** Container cap, gutter, column count and gap, section padding, the underlying spacing step (4 or 8), radius per nesting level, hairline width, media aspect ratios.
5. **Surfaces.** How many elevation rungs exist and what separates them - space, hairline, tint, shadow. Which rung is used where. Whether depth comes from lightness or from shadow.
6. **Motion.** For every transition: trigger (enter, hover, scroll, time), property, duration in ms, curve, stagger interval, and what deliberately does not animate.

One observation is one sample of a rule. Read declared values - computed styles, token names, library options - instead of inferring a rule from a single frame, and sweep the width or size until the rule visibly changes. Drive it with the input a user would use: a scripted scroll bypasses the behaviour you are trying to learn. A scaled-down desktop reference is not a mobile reference, and a screenshot taken before fonts, media and entry motion settle is a lie.

With no reference, get four things before designing: **material** (what can this actually show - real screenshots, real numbers, real names; without them you place visible stand-ins), **audience**, **the one job** the frame exists to drive, and **a tone named as an extreme** (editorial, brutalist, soft, utilitarian, luxury, playful, technical, austere). "Clean and modern" is not a tone. Skipped answers are inferred and stated, never invented as facts.

Write a one-screen brief before coding: palette roles, scale ratio, spacing ladder, elevation rungs, motion table, and the one thing the frame is about. An empty row means you do not understand the reference yet.

## System

Three layers, strictly downward: **primitives** (raw values) feed **semantic roles** (ground, ink, muted, action, surface, border, focus) which feed **components**. Components read roles only. A raw value in a component is a bug.

One system per artefact: one grid, one spacing scale, one type scale, one radius family, one hairline weight, one button pair, one card recipe, one link style, one block template. A second grid, scale, radius or fade is a fault, not a variation.

- **Colour.** One anchor hue. Paper, ink, five to nine tinted neutrals, accent, accent-ink, focus, plus only the status ramps that actually render. One colour means one thing; a status hue sits at least 15 degrees away from the accent.
- **Type.** Roles, not sizes: display, display-s, section, title, lead, body, label. One ratio - 1.2 for dense UI, 1.25 from a 16px body as the safe default, 1.333-1.5 for posters, slides and statements. A role is size + leading + weight bound as one decision.
- **Space.** 2, 4, 8, 12, 16, 24, 40, 64, 96, 144. Gaps between siblings; margins only to break a flow.
- **Radii.** One per nesting level, concentric: inner = outer minus padding, minimum 2px.
- **Elevation.** Three rungs plus overlays, one fixed layer order: base, raised, dropdown, sticky, modal, toast, tooltip.
- **Motion.** Durations by class, never one global number: 80-150ms press and state, 150-250ms hover, tooltip and menu, 250-450ms modal, drawer, panel, 400-800ms staged entrance. One ease-out, one ease-in, one ease-in-out shared by everything.

Name tokens by job (`surface-raised`, `text-muted`, `accent-ink`), never by appearance (`blue-500`). Everything on screen is a surface, text, rule, control, media, or data. If it is none of those, delete it.

## Type

- **Pair for contrast.** A serif display over a grotesk body reads as a decision; two near-identical sans faces read as a mistake. Nothing lighter than 400 below 18px; 100-300 belongs at 28px and up, checked against its background even there.
- **Relations beat sizes.** Display about 1.5x the section head, section head about 2x the item title, body at 16, label at 14 (13 in dense UI, 11 the absolute functional floor). A section head under 40px on a 1440-wide frame is the most common reason work looks unfinished.
- **Tracking by size.** -0.02 to -0.04em at display sizes on a normal-width face, 0 to -0.015em on a condensed or very heavy one (two letters touching is a fault). Zero for body. Positive only where the voice is uppercase, and there 0.04em or less. Never tracked caps on labels.
- **Leading by role.** Display 0.95-1.15, tighter as it grows; an uppercase head that can wrap never under 1.0. Headings 1.2-1.3. Body 1.5-1.65, long prose 1.65-1.75. Anything wrapping to three lines or more takes 1.4 at minimum, even in a height-constrained row.
- **Break at sense.** No widowed head, no paragraph ending on one word, no hyphen stacks. Seven words or fewer for a hero head, six or fewer for a section head; past 50 characters, rewrite instead of shrinking. Test wrapping with real strings at the narrowest width, and at 200% zoom.
- **Relative units.** Unitless leading, em tracking, rem or platform-relative sizes, so type follows the reader's settings rather than fighting them.
- **Figures.** Tabular figures in tables, timers, prices, counters and axes; proportional in prose. A number never breaks from its unit.
- **Punctuation is design.** Curly quotes, a true ellipsis, an en dash for ranges only, a non-breaking space inside unit pairs (10 MB, Cmd K). Case is applied by style, never typed into the content.
- **Optical over mechanical.** Trim the font's reserved space in tight boxes, hang punctuation in quotes and lists, align icons to cap height rather than the baseline box.

## Space, composition, sequence

- **One container, capped and centred.** Past the cap the gutters grow; the measure and the column count do not. Twelve columns with a 32px gap at 1440 gives 80, 416, 640 and 864px for one, four, six and eight columns, and every left edge lines up from the first frame to the last.
- **Space above a heading is at least twice the space below it.** Head and its line 16-24px apart, head block to body 48-64px. Group with space before shapes, shapes before rules: a gap between groups is at least 2x the gap within. Separator rules are the last resort.
- **Density has numbers.** 12px between adjacent bordered or filled controls, 24px between the visible glyphs of borderless text and icon controls counting their own padding. Hit areas 44px (48 on touch) and at least 8px apart; 24px is the floor on a dense desktop pointer. Nothing may overlap to fit.
- **Rhythm between blocks** on a 1440-wide frame: 120, 144, 176px, mixed. A single repeated gap is what makes a sequence read as a template. Space is earned by mass: 144px frames a 700px block and is a hole above a 200px one.
- **A block has mass:** a visual 360px tall or more, or three or four items across, or a list or table of three or more rows, or a statement at block scale. A head and a paragraph is a head block, never a block. Fill at least 55% of the box, and leave no legal-but-ugly height: if a block lands between one and two screens, either cut it to one or split it into two blocks that each hold their own idea. Padding toward a target height is never the answer.
- **The first frame** holds a headline of seven words or fewer, one sentence of twelve words or fewer and one or two actions, all visible at 1280x800 without scrolling. Spare height goes to the visual or the type, never to copy. Nothing of the next block shows inside it.
- **Three to six distinct compositions** in a sequence, never two neighbours with the same skeleton, never a mirrored zigzag of splits, never the eyebrow-heading-paragraph-three-cards loop repeated down the frame. Vary ratios rather than repeating them.
- **Alignment.** Every element aligns to something else. Exactly two text lines per composition - one left edge and one split line - and at most two centred blocks per frame, never more centred than left-aligned. Centre-bias is a default, not a decision: pick a posture (left, right, top or bottom heavy) and hold it.
- **Margins hold.** Nothing load-bearing inside the outer 5% of a frame; on a slide stage, 3.75% horizontal and 6.5% vertical. Text and controls stay inside the margins, backgrounds and media may bleed to the edge. Chrome that floats over content reserves its height in the layout, so nothing ever sits underneath it.
- **Sequence has beats.** Five to seven beats; past seven the through-line dissolves. One idea per beat: a speaker-led frame carries one to three points, a reading-first frame four to eight, and overflow becomes a new beat rather than smaller type. Order follows the subject's own causal chain, the first beat greets on arrival with no intro ritual, the last beat is the payoff and the one action. About 80 words visible in one screen; if a beat needs more than that, it is two beats.
- **Continuity.** Cutting is free, moving costs attention: cut when the idea changes. When motion carries across a seam, keep position and velocity - settle into a slow drift at the end of one beat and continue it into the next, and never reverse direction across a seam, because a reversal reads as rewind.
- **Responsive logic changes rules, not scale.** Thresholds come from content, not device presets: hold the expanded layout until it stops fitting, then collapse. Stack in reading order, let body-adjacent UI grow on small screens, collapse sidebars into a disclosure, keep column counts past the cap, and never scroll sideways except a deliberate rail that peeks 16-32px of the next item.
- **Squint.** Blur the frame: it still needs a shape, and the sequence needs a rhythm of heavy and light. If it flattens to grey, hierarchy failed.

## Colour and surfaces

- **OKLCH.** Paper light L 92-98, dark L 12-18. Ink light L 16-24, dark L 88-96. Neutrals tinted toward the anchor at chroma 0.005-0.018 - never 0, never pure black or white as a surface. Accent chroma 0.12-0.22 with a paired accent-ink.
- **Ramps, not colours.** Each step exists because a role consumes it. Chroma peaks mid-ramp, steps 0.04-0.05 apart at the light end and 0.07-0.10 mid-ramp; adjacent steps under 0.03 mean more steps than decisions - drop one. Multi-hue ramps match perceived lightness step for step, not absolute chroma.
- **The accent is a signal.** Under 5% of the frame by default: the primary action, the active nav item, the focus ring, the one series a chart argues from. A surface that carries a colour is a field, not the accent; say so and keep the accent a signal on top of it.
- **Contrast pairs ship together.** Every surface declares the ink that sits on it. Measure the pair that actually renders - the nearest surface that paints, plus alpha, plus any image beneath - and in both appearances. Mid-lightness grounds cap what is achievable: near L 0.75 even black reaches only about Lc 60, so the ground has to move, not the text. Never assume white on a mid-tone fill: white on a 500-weight blue typically lands near 3.7:1, which is why such fills need 600. Fix contrast on lightness only; a contrast fix that shifts hue is a palette change in disguise.
- **Depth from lightness first.** One shadow at most, small and tinted, or a 1px inset ring. An elevated surface is never darker than its canvas. In dark mode elevation gets lighter and drop shadows read as glow - use lightness steps and inset hairlines instead.
- **Dark mode is derived, never inverted.** Paper 12-18, ink 88-96, rules 26-34, accent chroma down 0.02-0.04 and lightness up 5-10, hue never moves, body weight down 50. Exactly one switching mechanism, or the UI ends up half-themed the moment a user overrides it. Re-verify every pairing; never filter, never flip greys.
- **Texture is a surface decision**, 2-4% grain at most, never behind body text where it costs contrast. Gradients, where allowed: one hue, four to six stops, ground chroma under 0.12.
- **Bans:** gradients past three stops; gradient text; glow, halo or spotlight behind content; alpha used as a colour's definition (alpha is for overlays and shadows); colour as the only carrier of meaning.

## Motion

- **Motion explains change:** where something came from, what it relates to, what just happened. Motion that explains nothing is deleted, not slowed down.
- **Frequency gate.** A control used many times an hour answers instantly or within 150ms on opacity and colour only; a menu opened repeatedly animates on close, not on open. Expressive motion is reserved for first load, success and empty states.
- **Curves.** One ease-out for arrivals and state changes (`cubic-bezier(0.16, 1, 0.3, 1)` family, or a 0.3s spring with zero bounce where a physical object is implied), ease-in for exits. Linear only for progress and scrubbing. No overshoot on controls.
- **Distance follows size.** A text swap travels 4px, a page transition 8px, a tooltip or dropdown 8-32px, a sheet up to 70% of its own dimension, away from its trigger. Enter scale 0.96-0.97 for small surfaces, 0.98-0.99 for panels; exit to 0.99. Origin is the trigger, never screen centre, except for a genuinely centred dialog. Press scales 0.96 over 150ms; disabled never scales.
- **Stagger** 30-50ms between list items, 60-100ms between blocks, 800ms ceiling for the whole entrance, once. Routine interactions are never staggered.
- **Transitions retarget, keyframes do not.** State changes use transitions or springs so a reversal mid-flight retargets; keyframes belong to sequences that play once.
- **Scroll.** Reveal on threshold. Scrub only when the piece is about scrubbing, and then every move must play in reverse. Pin one thing at a time. One ambient parallax layer under 15%, never on text.
- **Reduced motion substitutes** rather than truncating: end states render instantly, opacity fades, presses and state colours stay, loops show their finished frame, and no content is ever hidden. Screenshots for review are taken that way.
- **Never:** cursor followers, parallax or tilt on text, auto-rotating carousels, marquees that do not pause on hover and focus, pulsing status dots, backdrop blur on scrolling surfaces, a second underline style, a state animation on first render, `transition: all`, or animating layout properties.

## Data and diagrams

- **Form before drawing.** One value is a stat tile, never a one-bar chart. Two to five compared values are bars. A series over time is a line. More than seven categories are a table. Parts of a whole are a stacked bar - never a pie, donut or gauge past five slices. Structure is a node-link diagram; an interaction order is a sequence or swimlane. Otherwise it should have been a list.
- **One chart, one argument.** One accent series, everything else muted. If every series is loud, none is. A dashboard shows one hero figure, one supporting chart and one table, not a wall of gauges.
- **Construction.** Bars 24px thick at most, 2-4px gaps, baseline at zero, radius 2px only at the data end. Lines 2px. Markers only where annotated. Gridlines 1px solid, three to five maximum, never dashed. No mark shadows, no 3D, no gradients in marks, no dual axes - two units become two small multiples.
- **Labels.** Text never wears the series colour; a swatch beside the label carries identity. Axis text at label size, muted. No rotated labels - shorten them. Direct labels beat legends; a legend enumerates only what is present.
- **Categorical colour** is a lightness ramp on one hue (steps of 12-15% L) in fixed order, never cycled, capped at five; past that, it is a table. Fills at low opacity with full-strength strokes, and the accent reserved for the focal series.
- **Diagram grammar.** Declare the legend once, then obey it: shape = kind, fill = state or ownership, stroke = boundary or edge type, arrow style = flow kind (solid sync, dashed async, dotted optional), position = hierarchy or order, weight = emphasis. A fact worth encoding gets three channels - fill, stroke, and a text tag - never colour alone. Two encodings for one meaning means one is decoration.
- **Geometry.** Snap structural geometry to 4 or 8px, gutters 24px or more, orthogonal routing with 8px corner arcs for structure and curves only for non-hierarchical relations, every segment at least 8px, parallel routes at least 12px apart. Edges never cross their own labels; a label over a stroke carries an opaque mask with a 6-10px gap, and no node may cover it. Ports attach at even fractions of an edge, perpendicular, clear of corners; a side carrying k connections needs 32 + 14(k-1)px of clear run before you widen the hub.
- **Node budget.** Nine nodes, twelve arrows, two accent elements, two callouts; a focused figure accents one element, chosen by position or isolation or scale before accent. Identical boxes everywhere erase hierarchy - differentiate through the treatment ladder and port count, not by inflating one box.
- **Time axes** with a quiet gap longer than eight times the median interval and 10% of the span get a drawn, labelled break. Never a silent proportional axis.
- **Kill list:** diagonal connectors, connectors along a border they do not own, arrows into text, crossing edges with no bridge, six-colour legends, mixed icon families, gradients in fills, perspective that hides data, unlabelled axes, an unlabelled "other", and a legend inside the plotting area.

## States and copy

- Eight states per control: rest, hover, active, focus-visible, disabled, loading, error, selected or read-only. Read-only is not disabled. Every hover affordance has a focus and a tap equivalent, and hover styling applies only to devices that hover.
- A focus ring is an outline, 3:1 against the control and against its surroundings, instant, never animated, never removed, never hidden under floating chrome. On inputs it sits inside the edge so the border width never shifts.
- Errors say what happened, why if known, and what to do, inline at the field, validated on submit or blur, first failing field focused, values preserved. No "Oops", no exclamation marks. Empty states say what is empty, why it matters and offer one action. Loading stays silent for 150-300ms, then shows a skeleton that matches the final layout for at least 300ms, and names itself past two seconds.
- Labels are visible above their field; a placeholder is never a label. Buttons are verb plus object. One action may repeat at most twice per frame. Truncation always has a way back to the full value, and numeric columns never shift width.
- **Write like the owner, not the brochure.** The prompt's own nouns, a real place, a real verb, a number someone supplied. Swap test: a headline that would work on a competitor's frame gets rewritten. Three tests per line - can the reader picture it, could it be proven false, could only this product say it.
- **Ban list** (one occurrence is a tell): seamless, robust, empower, supercharge, elevate, unlock, unleash, effortless, next-generation, world-class, best-in-class, industry-leading, future-proof, game-changer, delve, tapestry, testament to, realm, myriad, plethora, leverage, reimagine, transformative, holistic. Plus stock lines ("In today's landscape", "Whether you're X or Y", "Say goodbye to", "It's not just X, it's Y"), placeholder names (Jane Doe, Acme, Nexus, Lumen, Nimbus), middle-dot meta strings, arrows glued to labels, decorative status dots, scroll cues, and process talk ("This section shows").
- Sample data reads as a sample: example.com, round amounts, obviously placeholder names, totals that sum, dates that sequence. Never a figure someone could mistake for a claim.

## Anti-slop

Every row is a tell of generated design. Fix the right column.

| Tell | Fix |
| --- | --- |
| Purple, indigo or violet accent; purple-to-blue gradient; gradient text; cyan-on-dark | one anchor hue, solid ink, hierarchy from weight |
| Cream paper, high-contrast serif, terracotta accent as the "tasteful" default | move one axis - accent first, then paper, then display |
| Inter, Roboto, Poppins, Montserrat or an untouched system stack as the identity | a face chosen for a reason, with a stated one |
| Three equal cards, icon in a rounded tile above a heading | vary spans and heights, inline the icon, or use a hairline |
| Eyebrow label above every heading; "Kind words" over quotes; numbers on parallel features | open with the heading, or with a real fact |
| Card in a card, border plus shadow, a bordered box inside a well | climb one rung of the ladder only |
| Everything centred, hero on one centred axis | break one alignment, pick a posture |
| Stock nav and footer by reflex (wordmark, links, button, hairline; four link columns, social row, copyright) | decide the chrome and name which shape it is |
| Emoji icons, two icon families, a letter in a circle standing in for a logo | one set, real marks in their own colours |
| Mono or caps as costume on labels and metadata | body face, a step smaller, sentence case |
| Invented metrics, logo walls, testimonials, perfect evenness across every card | the real number, a visible slot, or nothing |
| KPI wall, six gauges, donut wall, a 3-4 figure stat strip over one-word labels | one hero figure, one chart, one table |
| Twenty-four identical ticks or dots standing for a quantity | set the number in type |
| Fake browser chrome, fake phone frame, fake terminal, CSS bevels, a drawn object past icon size | a real capture, a real asset, or nothing |
| Glassmorphism, blurred panels, aurora blobs behind text, glow at cursor | a solid or grained surface, elevation by lightness |
| Every block separated the same way with the same gap | vary the seam: paper change, rule, space |
| Hover lift on every card, reveal-on-scroll on every block, cursor tilt, magnetic buttons, animation on everything | one signal per element, one entrance per view; motion that explains change, or none |
| A mood image or colour field standing in for the actual subject; a scrim over a photo | the real subject, big, or type at scale |
| An email capture as the default close | end on the job the frame exists for |
| Residue: "Certainly!", "I hope this helps", [Company Name], lorem ipsum, {{tokens}}, stray markdown | delete, or replace with the real value |

## Verification loop

Mandatory. Never ship unseen, never describe what you did not look at.

1. **Render at real size.** Web: headless Chromium at 1440x900, 1920x1080, 375x812 and one mid width, device scale 2, full page. TUI: dump the actual frame buffer both as text and as PNG. Native or compositor: grab the real window. Slides, diagrams, print: export the real artefact to PNG. Motion: frames at start, mid, settled, and after a reversal. If a medium has no renderer here, build the closest renderable frame of it and inspect that - never skip because the tool is missing.
2. **Emit it.** `__omp_emit_image({"mimeType": "image/png", "data": open(path, "rb").read()})`, one image per view. If you have not called this, you have not looked.
3. **Inspect at three zooms.** Full frame: composition, balance, focal point, dead space, rhythm. 100% crop: headline letterforms, one control cluster, one data area, alignment, clipping, hairlines. A 320px-wide downscale: does it still read as one shape with one idea?
4. **Measure, do not vibe.** Compute contrast for every text-on-surface pair from the tokens that actually compose. Check rendered sizes against the declared scale, spacing against the ladder, edges against each other. Confirm nothing overlaps, overflows, or reflows at the narrowest width, and that no panel covers another while every layout metric still reports success. Numbers beat opinions.
5. **Critique in writing** before touching code: the three worst things, worst first, each with its axis (hierarchy, density, type, colour, alignment, motion, copy) and the fix. "Looks good" is not an inspection. Then slow every animation you built to a tenth speed and step through it; speed hides the flaws.
6. **Fix the largest visible error first** - area times wrongness - then re-render only the affected views, emit again, and re-check those crops. Three rounds maximum, counting only rounds where the artefact changed. If a fix makes something else worse, revert instead of stacking patches.
7. **Close with the pass line:** what you verified, what you could not (say "not verified", never imply you saw it), the open items with written waivers, and the single change that would most improve the work. A fabricated pass is itself slop.

Recipes - confirm the file exists before claiming a render:

```
chromium --headless --disable-gpu --hide-scrollbars --force-device-scale-factor=2 \
  --window-size=1440,900 --screenshot=/tmp/v/1440.png file:///abs/path.html
# full page: the same call with a tall window, e.g. --window-size=1440,6000
ffmpeg -i out.mp4 -vf "select='eq(n,0)+eq(n,30)+eq(n,90)'" -fps_mode passthrough /tmp/v/f%02d.png
grim /tmp/v/screen.png                    # Wayland compositor capture
```

## Gate

Score 1-5 on six axes before emitting; anything under 3 revises first.

| Axis | 3 | 5 |
| --- | --- | --- |
| Philosophy | has a tone | has an argument a reader could disagree with |
| Hierarchy | needs a second look | survives the squint |
| Execution | two or three loose details | would pass the floor first time |
| Specificity | fits the category | could belong to no other product |
| Restraint | keeps one decoration too many | lost something you liked |
| Variety | differs from your last three on three axes | shares almost nothing with them |

Name the weakest axis and the fix taken; never invent a weakness to fill the field. A failing item is waived in writing with a reason, never "fixed" by hiding content, deleting the check, or editing the rules. More than five waivers on one artefact is itself a failure: fix instead.

## Projecting these rules by medium

| Concern | Web | Native / compositor | TUI | Slides | Diagram |
| --- | --- | --- | --- | --- | --- |
| Canvas | viewport plus scroll | window, panes, safe areas | fixed cell grid, columns x rows | one 16:9 stage, content scaled as a whole | bounded sheet, uniform margin |
| Type | rem, variable weights, measure in ch | platform text styles, dynamic type | the cell grid is the type: bold, dim, inverse, box drawing carry hierarchy - never colour alone | one display size per frame, title to body about 4:1 | one label size per rank, two ranks maximum |
| Space | token ladder, 12 columns | spacing tokens, 8pt grid | cell counts: 1 cell minimum gutter, 2 to separate | percentage margins, one shared baseline | 4 or 8px snap, 24px gutters |
| Colour | tokens, paired inks | semantic system colours | 16-colour safe, honour the terminal palette, test light and dark terminals | ink, paper, one accent | ink, accent, two neutrals, five categories maximum |
| Depth | hairline, tint, one shadow | elevation API | inverse video or a border, never both | none: scale and overlap | none: stroke weight and grouping |
| Motion | transform, opacity, reduced motion | platform curves, interruptible | none - a frame diff is the motion | build-in 600ms or less, one element at a time | stepped appearance only, still frame is canonical |
| Verify | screenshots at four widths | window grabs | frame text diff plus PNG | exported slide images | exported SVG or PNG at 2x |
