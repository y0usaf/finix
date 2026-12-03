---
name: visual-design
description: Design, redesign, review or debug anything visual - web pages, native and compositor UIs, TUIs, slides, diagrams, motion pieces. Enforces a declared token system, reference dissection before code, anti-slop gates, and a mandatory render-screenshot-inspect loop. Use whenever a task touches layout, typography, colour, spacing, surfaces, motion, charts, diagrams, or how something looks and feels.
---

# Visual Design

A design is an argument made of space. Three laws sit above every rule below; when a rule and the work disagree, the law wins and the rule gets waived in writing.

1. **One idea per frame.** A frame is a viewport, a window, a slide, a diagram sheet, a TUI pane. Each has one thing it is about, and that thing is the biggest thing there. If you cannot name it in five words, the frame is unfinished.
2. **Hierarchy is scale, weight, space and one colour.** Never decoration, never effects, never more boxes. When two elements compete, one of them loses.
3. **Nothing ships unseen.** No visual output is done until it has been rendered, screenshotted, emitted as an image and inspected at full size, by you, in this session.

## Floor

Binds every output in every medium. Not waivable, not stylistic, not a matter of taste.

1. Every colour, face, size, space, radius, duration and easing comes from a token set declared at the top of the work. No literals downstream. Optical nudges off the scale: three maximum, each named.
2. Body text 16px-equivalent or larger at reading distance, leading 1.5-1.65, measure 45-75 characters. Inputs never below 16px.
3. Contrast: body 4.5:1 (target 7:1); large text, icons, rules that carry meaning, control edges and focus rings 3:1. Every dark surface swaps its text colour in the same declaration. Grey text never sits on a saturated fill.
4. Two families maximum, plus one outlier with exactly one role (wordmark, a single figure, code). Three weights maximum, picked as extremes: 300 beside 800, or 400 beside 700. Extra hierarchy comes from weight, colour and space, not from extra sizes.
5. Heading levels descend. A subordinate heading never outranks its parent, and no heading is smaller than body text except a deliberate overline.
6. One accent, used as a signal, under roughly 5% of the frame by default. Never as decoration, never as a gradient stop.
7. Depth is a ladder: space, then a hairline, then a tinted well, then a card. A card takes a border or a shadow, never both. Never a card in a card, never a bordered box inside a well, never a glow.
8. Motion is transform and opacity only. Arrivals ease out, exits ease in, exits run at 60-75% of the enter. No bounce or overshoot on UI state. Every animation has a reduced-motion end state, and content is visible at rest without scripts.
9. Every interactive element carries focus-visible (instant, never faded in), hover, active and disabled. Disabled uses three channels: opacity, cursor, and the platform's own disabled state.
10. Never invent data. No invented metric, testimonial, logo, count, user or success state. A missing fact is a visible slot or nothing, never a plausible number.
11. Labels, captions, table heads, tags and nav items are the body face, one step smaller, sentence case, untracked. Capitals belong to a wordmark, or to a design whose display voice is already uppercase.
12. No emoji as icons, no mixed icon families. One set, stroked and sized to the type, aligned to cap height.
13. One primary action per frame. Secondary actions are outlined or typographic and never louder than the primary.
14. One entrance per view, 800ms at most including stagger, once. Nothing loops except a loader or a declared ambient loop, and anything moving past five seconds can be paused.

## Reference first

When a reference exists - an image, a video, a live product, a brand, a competitor - dissect it before writing a line. Never eyeball the vibe. Six passes, in this order, written down:

1. **Argument.** What is this frame for? What do you look at first, second, third? Name the focal object and the reading path. If the path is not deliberate, that is the first thing you fix.
2. **Palette roles.** Count, do not sample: paper (background), ink (text), one accent, the neutrals between them, any second hue with a job. Record in OKLCH: hue angle, chroma, lightness. Note that the neutrals are tinted toward the anchor hue, not neutral grey.
3. **Type.** Measure rendered sizes for display, section head, item title, lead, body, label. Divide consecutive pairs to get the real ratio (1.2, 1.25, 1.333, 1.5). Record families, the weight pairs, tracking (negative at display, zero at body) and leading per role.
4. **Geometry.** Container cap, gutter, column count and gap, section padding, the spacing step (4 or 8), radius per nesting level, hairline widths, media aspect ratios.
5. **Surfaces.** How many elevation rungs exist, and what separates them - space, hairline, tint, or shadow. Which rung is used where. Whether depth comes from lightness or from shadow.
6. **Motion.** For each transition: trigger (enter, hover, scroll, time), property, duration in ms, curve, stagger interval, and what deliberately does not animate.

One observation is one sample of a rule. Read declared values - computed styles, token names, library options - instead of inferring a rule from a single frame, and sweep the width or size until the rule visibly changes. A scaled-down desktop reference is not a mobile reference.

Write a one-screen brief before coding: roles, scale ratio, spacing ladder, elevation rungs, motion table, and the one thing the frame is about. An empty row means you do not understand the reference yet.

## The system

Declare once, then never improvise:

- **Colour.** One anchor hue. Paper, ink, five to nine tinted neutrals, accent, accent-ink, focus.
- **Type.** Roles, not sizes: display, display-s, section, title, lead, body, label, on one ratio - 1.2 for dense UI, 1.25 from a 16px body as the safe default, 1.333-1.5 for posters, slides and statements.
- **Space.** 2, 4, 8, 12, 16, 24, 40, 64, 96, 144. Gaps between siblings; margins only to break a flow.
- **Radii.** One per nesting level, concentric: inner = outer minus padding, minimum 2px.
- **Elevation.** Three rungs plus overlays. Z or layer order fixed once: base, raised, dropdown, sticky, modal, toast, tooltip.
- **Motion.** 120ms state, 220ms hover and menus, 420ms modal and reveal, and one ease-out, one ease-in, one ease-in-out shared by everything.

Name tokens by role (`surface-raised`, `text-muted`, `accent-ink`) and never by appearance (`blue-500`). Everything on screen is a surface, text, rule, control, media, or data. If it is none of those, delete it.

## Typography

- **Pair for contrast.** A serif display over a grotesk body reads as a decision; two near-identical sans faces read as a mistake. Weight 400 or heavier below 18px; 100-300 belongs at 28px and up.
- **Scale relations matter more than sizes.** Display about 1.5x the section head, section head about 2x the item title, body at 16, labels at 14, 13 in dense UI, 11 as the functional floor. A section head under 40px at 1440 is the most common reason a piece looks unfinished.
- **Tracking by size.** -0.02 to -0.04em at display sizes on a normal-width face, 0 to -0.015em on a condensed or very heavy one (two letters touching is a fault). Zero for body. Positive tracking only where the design's voice is uppercase, and there at 0.04em or less. Never tracked caps on labels.
- **Leading by role.** Display 0.95-1.15, tighter as it grows; an uppercase head that can wrap never under 1.0. Headings 1.2-1.3. Body 1.5-1.65; prose pages 1.65-1.75. Anything wrapping to three lines or more takes 1.4 at minimum.
- **Multiply, do not add.** Unitless leading, `em` tracking, `rem` or platform-relative sizes, so type responds to the reader's settings.
- **Break at sense.** No widowed head, no paragraph ending on one word, no hyphen stacks. Balance heads, pretty-set body. Headline length discipline: seven words or fewer for a hero head, six or fewer for a section head; past 50 characters, rewrite instead of shrinking.
- **Numbers align.** Tabular figures in tables, timers, prices, counters and axes; proportional in prose.
- **Punctuation is design.** Curly quotes, a true ellipsis, an en dash only for ranges, a non-breaking space inside unit pairs (10 MB, Cmd K). Case is applied by style, never typed into the content.
- **Optical over mechanical.** Trim the font's reserved space in tight boxes, hang punctuation in quotes and lists, and align icons to cap height rather than to the baseline box.

## Space, grid, composition

- **One container, capped and centred.** At 1920 the gutters grow; the measure and the column count do not. Twelve columns with a 32px gap at 1440 gives 80, 416, 640 and 864px for one, four, six and eight columns; every left edge lines up from the nav to the footer.
- **Rhythm between sections** (1440 reference): 120, 144, 176px, mixed. A single repeated gap is what makes a piece read as a template. Space is earned by mass: a 144px gap frames a 700px section and is a hole under a 200px one.
- **Proximity is hierarchy.** Space above a heading at least twice the space below it. Head and its line 16-24px apart; head block to body 48-64px.
- **A section has mass:** a visual 360px tall or more, or three or four items across, or a list or table of three or more rows, or a statement at section scale. A head and a paragraph is a head block, never a section.
- **Three to six distinct compositions**, never two neighbours with the same skeleton, never a mirrored zigzag of splits. Vary ratios instead of repeating them.
- **Alignment.** Every element aligns to something else. At most two centred blocks per frame and never more centred than left-aligned. Centre-bias is a default, not a decision - pick a posture (left, right, top, bottom heavy) and hold it.
- **Content sets height.** Never pad to reach a target height, and never shrink a gap to hide emptiness. Grow the type, grow the visual, or merge the section.
- **Density alternates.** Six to nine sections including the first and last frame; roughly 80 words visible per 900px window and 450 per page. Fullness comes from scale and imagery, never from more words.
- **The first frame** holds a headline of seven words or fewer, one sentence of twelve words or fewer and one or two actions, all visible at 1280x800 without scrolling. Spare height goes to the visual or the type, never to copy.
- **Responsive logic is a rule change, not a scale.** Stack in reading order, let body-adjacent UI grow on small screens, collapse sidebars into a disclosure, keep column counts after the cap, and never scroll sideways except an intentional rail.
- **Squint.** Blur the frame: it still needs a shape, and the sequence needs a rhythm of heavy and light. If it flattens to grey, the hierarchy failed.

## Colour and surfaces

- **OKLCH.** Paper light L 92-98, dark L 12-18. Ink light L 16-24, dark L 88-96. Neutrals tinted toward the anchor at chroma 0.005-0.018 - never 0, and never pure black or white as a surface. Accent chroma 0.12-0.22 with a paired `accent-ink`.
- **The accent is a signal.** Under 5% of the frame by default: the primary action, the active nav item, the focus ring, the one series a chart argues from. A surface that carries a colour is a field, not the accent - say so and keep the accent a signal on top of it.
- **Contrast pairs ship together.** Every surface token declares the ink that sits on it. Dark surface, swapped text, same declaration. Seven to one body, three to one for large text, icons, rings and control edges.
- **Depth from lightness first.** One shadow at most, small and tinted, or a 1px inset ring. An elevated surface is never darker than its canvas. In dark mode elevation gets lighter, and drop shadows read as glow - use lightness steps and inset hairlines instead.
- **Dark mode is derived, never inverted.** Paper 12-18, ink 88-96, rules 26-34, accent chroma down 0.02-0.04 and lightness up 5-10, hue never moves, body weight down 50. Re-verify every pairing; never filter, never flip greys.
- **Texture is a surface decision**, 2-4% grain at most, never behind body text where it costs contrast.
- **Bans:** gradients past three stops; gradient text; glow, halo or spotlight behind content; alpha used as a colour's definition (alpha is for overlays and shadows); red and green as the only signal.

## Motion

- **Motion explains change:** where something came from, what it relates to, what just happened. Motion that explains nothing is deleted, not slowed down.
- **Durations.** 80-120ms for state and press, 160-240ms for hover, tooltips and menus, 320-420ms for modals, drawers and reveals, 400-800ms for a whole staged entrance. Exits at 60-75% of the enter.
- **Curves.** One ease-out (the `cubic-bezier(0.16, 1, 0.3, 1)` family) for arrivals, ease-in for exits, ease-in-out for toggles. Linear only for progress and scrubbing. No overshoot on controls; springs only where the design declares play as its voice.
- **Stagger** 30-50ms between rows, 60-100ms between blocks, 800ms ceiling for the whole entrance, once.
- **Never animate layout.** Transform and opacity only; never width, height, top, left, margin or padding; never `transition: all`.
- **Interruptible.** A state change mid-flight retargets, never restarts. Hover is one signal per element, applied to the container, never a lift and a scale and a colour at once.
- **Scroll.** Reveal on threshold. Scrub only when the piece is about scrubbing. Pin one thing at a time. Parallax under 15%, and never on text.
- **Reduced motion** shows every end state instantly, and the verification screenshots are taken that way. Loaders and unavoidable fades keep a declared exception.
- **Never:** cursor followers, mouse parallax on text, auto-rotating carousels, marquees that do not pause on hover and focus, pulsing status dots, backdrops filters on scrolling surfaces, infinite loops except a loader.

## Data and diagrams

- **Form before drawing.** One value is a stat tile, never a one-bar chart. Two to five compared values are bars. A series over time is a line. More than seven categories are a table. Parts of a whole are a stacked bar - never a pie, donut or gauge. Structure or relationship is a node-link diagram; an interaction sequence is a sequence or swimlane.
- **One chart, one argument.** One accent series, everything else muted. If every series is loud, none is. A dashboard shows one hero figure, one supporting chart and one table - not a wall of gauges.
- **Construction.** Bars 24px thick at most, 2-4px gaps, baseline at zero, radius 2px only at the data end. Lines 2px. Markers only where annotated. Gridlines 1px solid, three to five maximum, never dashed. No mark shadows, no 3D, no gradients in marks.
- **Never dual axes** - it manufactures correlation. Two units become two small multiples.
- **Labels.** Text never wears the series colour; a swatch beside the label carries the identity. Axis text at label size in muted ink. No rotated labels - shorten them. Tabular numerals everywhere numeric.
- **Categorical colour** is a lightness ramp on one hue (steps of 12-15% L) in a fixed order, never cycled, capped at five to seven; past that it is a table.
- **Diagram grammar.** Declare the legend once, then obey it: shape = kind, fill = state or ownership, stroke = boundary or edge type, arrow style = flow kind (solid sync, dashed async, dotted optional), position = hierarchy or order, weight = emphasis. Two encodings for one meaning means one is decoration.
- **Geometry.** Snap to an 8px grid, gutters of 24px or more, orthogonal routing for structure and curves only for non-hierarchical relations, edges that never cross their own labels, labels outside nodes under 48px tall, and at least one label line per node.
- **One focal node.** The thing the diagram argues wears the accent; the rest is neutral. Three accented nodes means none is.
- **Kill list:** crossing edges with no bridge, arrows pointing into text, six-colour legends, mixed icon families, gradients in fills, perspective that hides data, unlabelled axes, an unlabelled "other".

## States and interface polish

- Eight states per control: rest, hover, active, focus-visible, disabled, loading, error, selected or filled.
- Hit targets 44px or more (48 on coarse pointers); app controls may draw at 32-40 with an expanded hit area.
- A focus ring is an outline, 3:1 against the control and against its surroundings, instant, never animated, never removed. On inputs it sits inside the edge so the border width never shifts.
- Errors say what happened, why if known, and what to do, inline at the field. No "Oops", no exclamation marks. Empty states say what is empty, why it matters and offer one action. Loading shows nothing before 150-300ms, then a spinner for at least 300ms, then a label past 2s.
- Truncation always has a way back to the full value. Numeric columns never shift width when the value changes.
- Sample data reads as a sample: example.com, round amounts, names that are obviously placeholders, and never a figure a reader could mistake for a claim.

## Anti-slop

Every row is a tell of generated design. Fix the right column.

| Tell | Fix |
| --- | --- |
| Purple-to-blue, purple-to-pink or cyan-on-dark gradient; gradient text | one anchor hue, solid ink, hierarchy from weight |
| Cream paper, high-contrast serif and terracotta accent as the "tasteful" default | move one axis - accent first, then paper, then the display |
| Three equal cards with an icon in a rounded tile above a heading | vary spans and heights, inline the icon, use a hairline or nothing |
| Tracked caps label above every heading | open with the heading, or with a real fact |
| Card in a card, border plus shadow, a bordered box inside a well | climb one rung of the ladder only |
| Everything centred, hero on one centred axis | break one alignment; pick a posture |
| Stock nav and footer decided by reflex (wordmark, links, button, hairline; four link columns, social row, copyright) | decide the chrome deliberately and say which shape it is |
| Emoji icons, two icon families | one set, sized and stroked to the type |
| Middle-dot meta strings, arrows glued to labels, decorative status dots | line breaks, columns, hairlines, a verb as the label |
| Mono or caps as costume on labels and metadata | body face, a step smaller, sentence case |
| Invented metrics, logo walls, testimonials, a success message with nothing behind it | the real number, a visible slot, or nothing |
| KPI wall, six gauges, donut wall | one hero figure, one chart, one table |
| Twenty-four identical ticks or dots standing for a quantity | set the number in type |
| Fake browser chrome, fake phone frame, fake terminal, CSS bevels | a real capture, a real asset, or nothing |
| Glassmorphism, blurred panels, aurora blobs behind text | a solid or grained surface, elevation by lightness |
| Every section separated the same way with the same gap | vary the seam: paper change, rule, space |
| Hover lift on every card; animation on everything | one signal per element, one entrance per view |
| Placeholder names and buzzwords (Jane Doe, Acme, seamless, elevate, unlock, next-generation) | the product's own nouns, a real place, a real verb |
| An email capture as the default close | end on the job the frame exists for |

## Verification loop

Mandatory. Never ship unseen, never describe what you did not look at.

1. **Render at real size.** Web: headless Chromium at 1440x900, 1920x1080, 375x812 and one mid width, device scale 2. TUI: dump the actual frame buffer to text and to PNG. Native or compositor: grab the real window. Slides, diagrams, print: export the real artifact to PNG. Motion: frames at start, mid and settled, plus reverse.
2. **Emit it.** `__omp_emit_image({"mimeType": "image/png", "data": open(path, "rb").read()})` - one image per view. If you have not called this, you have not looked.
3. **Inspect at three zooms.** Full frame: composition, balance, focal point, dead space. 100% crop: headline letterforms, one control cluster, one data area, alignment and clipping. A 320px-wide downscale: does it still read as a shape with one idea?
4. **Measure, do not vibe.** Compute contrast for every text-on-surface pair from the actual tokens. Check the rendered type sizes against the declared scale. Check spacing against the ladder. Check that edges align and nothing overlaps, overflows or reflows at the narrowest width. Numbers beat opinions.
5. **Critique in writing** before touching code: the three worst things, worst first, each with its axis (hierarchy, density, type, colour, alignment, motion, copy) and the fix. "Looks good" is not an inspection.
6. **Fix the largest visible error first** (area x wrongness), re-render only the affected views, emit again, re-check those crops. Three rounds maximum. If a fix makes something else worse, revert instead of stacking patches.
7. **Close with the pass line:** what you verified, what you could not (say "not verified"), and the single change that would most improve it. A fabricated pass is itself slop.

Recipes - confirm the file exists before claiming a render:

```
chromium --headless --disable-gpu --hide-scrollbars --force-device-scale-factor=2 \
  --window-size=1440,900 --screenshot=/tmp/v/1440.png file:///abs/path.html
ffmpeg -i out.mp4 -vf "select='eq(n,0)+eq(n,30)+eq(n,90)'" -vsync 0 /tmp/v/f%02d.png
grim -g "$(slurp)" /tmp/v/window.png     # compositor / native window
```

## Self-critique gate

Score 1-5 on six axes before emitting; anything under 3 revises first.

| Axis | 3 | 5 |
| --- | --- | --- |
| Philosophy | has a tone | has an argument a reader could disagree with |
| Hierarchy | needs a second look | survives the squint |
| Execution | two or three loose details | would pass the floor first time |
| Specificity | fits the category | could belong to no other product |
| Restraint | keeps one decoration too many | lost something you liked |
| Variety | differs from your last three on three axes | shares almost nothing with them |

Name the weakest axis and the fix taken. Never invent a weakness to fill the field.

## Projecting these rules by medium

| Concern | Web | Native / compositor | TUI | Slides | Diagram |
| --- | --- | --- | --- | --- | --- |
| Canvas | viewport plus scroll | window, panes, safe areas | fixed cell grid, cols x rows | one 16:9 frame, margins 5% or more | bounded sheet, 24px outer margin |
| Type | rem, variable weights, measure in ch | platform text styles and dynamic type | the cell grid is the type: hierarchy via bold, dim, inverse, box drawing, never colour alone | one display size per frame, minimum 20pt on screen | one label size per rank, two ranks maximum |
| Space | token ladder, 12 columns | spacing tokens, 8pt grid | cell counts: 1 cell minimum gutter, 2 to separate | 12-column grid, 40-64px gutters | 8px snap, 24px gutters |
| Colour | tokens, contrast pairs | semantic system colours | 16-colour safe, honour the terminal palette, test light and dark terminals | ink, paper, one accent | ink, accent, two neutrals, five categories maximum |
| Depth | hairline, tint, one shadow | elevation API | inverse video or a border, never both | none: use scale and overlap | none: use stroke weight and grouping |
| Motion | transform, opacity, reduced motion | platform curves, interruptible | none - a frame diff is the motion | build-in 600ms or less, one element | stepped appearance only |
| Verify | browser screenshots at four widths | window grabs | frame text diff plus PNG | exported slide images | exported SVG or PNG at 2x |
