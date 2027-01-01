# House style

The authoritative visual style for the first-party Flutter client's **layout and chrome**:
accent, surfaces, type, density, status and icons, and the brand lockup. Every client UI
requirement reads its values from here rather than inventing its own.

## Where the values live

**[`house-style/tokens.json`](../house-style/tokens.json) is the one source of every value, and it
wins** over this document, the specimen page and any Dart file. From it
[`tools/house_style.py`](../tools/house_style.py) generates:

| Output | Used by |
|---|---|
| `lib/src/theme/house_style.g.dart` | the client's theme |
| `house-style/artalized-house-style.css` | the specimen page, and web pages outside this repository |
| the marked tables in this file and in the specimen page | readers |

To change a value:

1. Edit `house-style/tokens.json`.
2. Run `python3 tools/house_style.py generate`.
3. Update what `python3 tools/house_style.py check` still reports: a sentence below that states the
   old value.
4. Raise `version` in `tokens.json` if that version is already released, and name the token in
   [`house-style/CHANGELOG.md`](../house-style/CHANGELOG.md).
5. Accept the new value in the recorded baseline:
   `UPDATE_HOUSE_STYLE_BASELINE=1 flutter test test/house_style_baseline_test.dart`.

`scripts/check.sh` fails when a generated file is stale or a documented value differs from the
source. The values are also published for the website and add-ons:
[client-release.md](client-release.md#publishing-the-house-style).

This file holds the rules for using the values. The rendered companion is
**[assets/house-style.html](assets/house-style.html)**: the same decisions applied to live components
in both themes, with an accent switcher that re-renders every specimen. Open it in a browser from a
checkout, because it loads the generated CSS file.

The specimen page was originally authored as a design canvas outside the repository. It is
committed here so the house style is versioned with the code it governs.

---

## The rule everything follows

**Colour carries meaning, so chrome must carry none.**

In this product a hue is a claim. Green says a node succeeded, red says it failed, amber says a
person is needed, blue says it is running. Each node kind then carries its own identity hue on
top of that (one per kind -- see "Node kinds" below). That leaves the accent a hard job: it marks
selection, focus and the primary action on the same screen as all of that, and must never be
mistaken for state.

Hues already spoken for:

| Hue | Means |
|---|---|
| Green | succeeded |
| Red | failed |
| Amber | waiting for a person, paused |
| Blue | running |
| Orange | recovering: a failed node the Agent Watchdog is working on (REQ-UI-114) |
| Grey | skipped, cancelled, pending outline |
| Per-kind identity hues | node outline, icon chip and kind label only; see "Node kinds" below |

The accent therefore has to be warm -- a region nothing else claims -- or no hue at all.

---

## Accent

**Warm sand.** Decided 2026-09-12, replacing the periwinkle `#8B93FF` that REQ-UI-081 shipped.
Purple is rejected outright. Sand is distinct from the waiting amber by lightness and saturation
rather than hue, and reads strongly on the near-black canvas.

<!-- house-style:accent -->

| Token | Dark | Light |
|---|---|---|
| `accent` (fill) | `#DBCB9F` | `#DBCB9F` |
| `accentText` (links, active labels) | `#DBCB9F` | `#6B5A22` |
| `onAccent` (text over a fill) | `#0E1014` | `#14171C` |

<!-- /house-style -->

Nearest semantic colour: waiting-for-human, at a Lab distance of 45.

Two candidates were measured and rejected: **bone** (`#DCD3C8`, only Lab distance 12 from body
text) and **monochrome** (`#E7E9EE` dark / `#14171C` light -- strongest for a supervision tool,
weakest for brand recall).

**The accent paints exactly three things: selected, focused, and the primary action, plus links
and active labels in `accentText` and the brand lockup.** Hover uses the `raised` surface. Pressed
uses a 24 percent accent tint. Notifications, info toasts, version labels, breadcrumbs and the
connection URL never use it, and neither do YAML/JSON keys, info-severity chips, informational
icons or unread counts -- all of those stay muted, faint, or in the code palette below. If
everything is highlighted, nothing is.

---

## Surfaces and text

The five-step surface ramp is what makes a dark workbench readable. It does not change; the accent
has to earn its place on these grounds.

<!-- house-style:ramp -->

| Token | Dark | Light |
|---|---|---|
| `chrome` (rail, status bar) | `#0B0D11` | `#F6F7F9` |
| `canvas` (page) | `#0E1014` | `#F6F7F9` |
| `surface` (panels) | `#111418` | `#FFFFFF` |
| `card` (tiles) | `#161A20` | `#FFFFFF` |
| `raised` (menus, hover) | `#1A1E25` | `#F2F3F6` |
| `line` | `#1E222B` | `#E2E5EA` |
| `lineStrong` | `#2A2F3A` | `#C9CED8` |
| `text` | `#E7E9EE` | `#14171C` |
| `textMuted` | `#A3ABB8` | `#4D5563` |
| `textFaint` | `#7F889A` | `#646E82` |

<!-- /house-style -->

Every text token holds a 4.5:1 floor against its surface in both themes.

**Ramp-step assignment.** Every region of the shell renders on exactly one step:

| Step | Regions |
|---|---|
| `chrome` | rail, status bar |
| `canvas` | page background |
| `surface` | sidebar, panels (bottom panel, inspector, right panels) |
| `card` | tiles (cards, run cards, start-page tiles) |
| `raised` | menus, hover |

`AppTokens` maps every `ColorScheme.surfaceContainer*` slot onto this same ramp, so a bare
`Material()` or a direct `colorScheme.surfaceContainer*` read resolves to the ramp step below
rather than Material's own default tint:

| `ColorScheme` slot | Ramp step |
|---|---|
| `surfaceContainerLowest` | `canvas` |
| `surfaceContainerLow` | `surface` |
| `surfaceContainer` | `surface` |
| `surfaceContainerHigh` | `card` |
| `surfaceContainerHighest` | `raised` |

---

## Status palette

It is the vocabulary the whole product speaks, and it was derived with light-theme text tints that
clear AA on a white card. `recovering` (REQ-UI-114) is the one addition: orange, a hue no other
state claims, kept apart from running blue and from the REQ-UI-078 outcome badges.

<!-- house-style:status -->

| State | Dark fill | On card | Dark text tint | Light fill | On card | Light text tint |
|---|---|---|---|---|---|---|
| running | `#58A6FF` | 6.9 | `#8CC4FF` | `#0969DA` | 5.2 | `#0861C9` |
| succeeded | `#3FB950` | 6.9 | `#6FD88A` | `#1A7F37` | 5.1 | `#177231` |
| failed | `#F85149` | 5.2 | `#FF8F88` | `#CF222E` | 5.4 | `#BE1F2A` |
| waiting, paused | `#D29922` | 6.9 | `#E8B955` | `#9A6700` | 4.9 | `#845B00` |
| skipped, cancelled | `#6E7681`, `#484F58` | 3.8 | `textMuted` | `#6E7681`, `#57606A` | 4.6 | `textMuted` |
| recovering | `#DB6D28` | 5.2 | `#F0883E` | `#BC4C00` | 5.0 | `#A84300` |

<!-- /house-style -->

---

## Code and syntax

`CodePalette` is the colour set the YAML/JSON highlighters paint from -- a fifth vocabulary,
distinct from the accent, the status palette and the node-kind palette.

<!-- house-style:code -->

| Token | Dark | Light |
|---|---|---|
| `key` (mapping/object keys) | `#E7E9EE` | `#14171C` |
| `string` | `#5FB8AD` | `#1E7C71` |
| `number` (numbers, booleans, null, YAML anchors/aliases) | `#C9849A` | `#A04D68` |
| `comment` | `#7F889A` | `#646E82` |
| `punctuation` (dashes, block markers, braces) | `#A3ABB8` | `#4D5563` |

<!-- /house-style -->

Syntax never borrows the status hues or the accent -- a highlighted key is not a warning and a
string is not a running node. Gutter markers are the one exception in the other direction: they
reuse the status colours, so a warning in the YAML looks like a warning on the canvas.

---

## Node kinds: one hue per kind

Node kinds previously took one raw Material swatch each, applied as icon tint, border and
solid card fill all at once. Nobody holds that many hues apart, and the palette was measurably wrong: the agent
blue sat a Lab distance of 7.7 from the running blue, so an idle agent read as a running node,
and the watch, merge and pipeline icons fell below the 3:1 non-text floor on the dark card.

What shipped instead is not a collapse to families but the opposite: each of the ten kinds
(agent, script, pipeline, human-in-the-loop, review, start, watch, logic,
fan-out, merge) keeps its own distinct hue, per theme. The rules that make ten hues legible:

- rendered as a 2px full outline, a solid icon chip and the coloured kind label;
- status is carried only by the labelled status badge, never the outline or the card, so kind
  hues never compete with status;
- selection is the accent outline, drawn outside the kind outline, independent of kind;
- contrast: every kind colour clears >= 3:1 on `card` as a non-text colour and >= 4.5:1 as label
  text, in both themes, enforced by `theme_contrast_test.dart`.

<!-- house-style:kind -->

| Kind | Dark | Light |
|---|---|---|
| agent | `#2EC4B6` | `#0F7F76` |
| script | `#9AA7FF` | `#4B57C4` |
| pipeline | `#C9A2F0` | `#7B4BB0` |
| human-in-the-loop | `#F07FB4` | `#B23A78` |
| review | `#E7A0E0` | `#9A3E93` |
| start | `#B8C96A` | `#5F7020` |
| watch | `#E0A37A` | `#9A5426` |
| logic | `#D8C58E` | `#7A6726` |
| fan-out | `#A6B8C8` | `#4A6278` |
| merge | `#C4AE9C` | `#6E5646` |

<!-- /house-style -->

---

## Run graph edges

The run monitor's canvas tells the kinds of edge apart by stroke pattern, so the difference never
rests on colour. The styles live in `lib/src/widgets/canvas_dag_edges.dart`.

| Edge | Stroke | Route | On hover (long press on touch) |
|---|---|---|---|
| data | solid, `lineStrong` | source card down to target card | nothing |
| conditional | dashed 8 / 5, `textMuted` | as a data edge | the `when` condition |
| retry | dotted 2 / 4, `textMuted` | back to the re-entry node, in a lane beside the cards | the number of retries and the re-entry node |

A retry edge takes no part in the layout: the cards sit where the forward graph puts them, and each
retry edge widens the canvas by one lane.

---

## Type and density

<!-- house-style:type -->

| Role | Face and size |
|---|---|
| narration | IBM Plex Sans 600 / 14 |
| body | IBM Plex Sans 400 / 13 |
| label (tabs, buttons, breadcrumbs) | IBM Plex Sans 400 / 12 |
| sectionLabel | IBM Plex Sans 600 / 10.5, tracked 0.8, uppercase |
| identifier | JetBrains Mono / 11.5 |
| caption (badges, metadata, timestamps) | IBM Plex Sans 400 / 11 |
| code (multi-line code blocks) | JetBrains Mono 400 / 12, 1.5 line height |

<!-- /house-style -->

**Identifiers render only through `AppTypeScale.identifier`; code renders only through
`AppTypeScale.code`. No `fontFamily` outside `lib/src/theme/`.**

<!-- house-style:density -->

| Token | Value |
|---|---|
| Spacing scale | 2, 4, 8, 12, 16, 24, 32 |
| Rail, sidebar | 64, 256 |
| Tab bar, toolbar, status bar | 36, 40, 26 |
| Row and control height (desktop / phone) | 28 and 52, 28 and 44 |
| Radius: badge, control, card, phone card | 4, 6, 8, 12 |
| Elevation: flat, raised, overlay, dialog | 0, 1, 3, 6 |

<!-- /house-style -->

**The workbench rail is a slim labelled strip** (REQ-UI-130): exactly the rail width, minimum and
maximum alike. From the expanded breakpoint up each destination carries a single-line `caption`
label under its icon; below it the rail is icon-only with tooltips. The endpoint chip is the colour
swatch at every width, badge counts stop at `99+`, and under a larger system text scale the strip
widens with the text rather than truncating a label.

**Literal-to-token snapping.** A literal that falls between two scale steps snaps to the nearest
one; a tie rounds **down** (a dense workbench, and rounding down never introduces overflow):
3 -> `xs`, 5 -> `xs`, 6 -> `xs`, 10 -> `sm`, 14 -> `md`. Font sizes snap the same way: 10 / 11 ->
`caption`, 10.5 -> `sectionLabel`, 11.5 -> `identifier`, 12 -> `label` (or `code` for a multi-line
block), 13 -> `body`, 14 -> `narration`, 15 / 64 -> `AppBrandScale`. A radius
of 3 snaps to `badge` and 10 to `card`. Enforced by `test/design_token_scan_test.dart`.

### Icons

One canonical icon variant per concept -- the same idea never reads as two different glyphs on
two screens. `AppIcons` holds the canonical table:

<!-- house-style:icon -->

| Concept | Icon |
|---|---|
| pipeline / DAG | `Icons.account_tree_outlined` |
| failed / cancel | `Icons.cancel` |
| thread (chat bubble) | `Icons.chat_bubble_outline` |
| succeeded / done | `Icons.check_circle` |
| pending | `Icons.circle_outlined` |
| script / code | `Icons.code` |
| reply | `Icons.reply_outlined` |
| save | `Icons.save_outlined` |
| settings | `Icons.settings_outlined` |
| hidden / visibility-off | `Icons.visibility_off_outlined` |
| warning | `Icons.warning_amber_outlined` |

<!-- /house-style -->

Icons are outlined by default; ties between a filled and an outlined variant go to outlined.
Status glyphs are the one exception -- they follow `StatusPalette.iconForState`, which already
had a single answer per state. Icon sizes are 16 in rows, tabs and badges; 20 in the rail and node
headers; 24 only in empty states.

Motion: 120 ms for hover and pressed, 200 ms for panels and tab switches, both ease-out; skeleton
shimmer at 1.2 s. All of it off under reduced motion.

---

## Brand

The lockup uses the app's own identifier face, so it drops into the token system unchanged.

- **Wordmark** -- `artalized` in JetBrains Mono, with the `A` and the `I` set as capitals in
  rounded squares, so the name reads as art-AI-zed. The `A` is reversed out of an accent-filled
  square (`onAccent` letterform). The `I` is the inverse: an `onAccent` square with an accent
  outline and an accent letterform. Square size is 1.12 em, corner radius 0.14 em, outline 0.08 em.
- **Tagline** -- `Deterministic orchestration, non-deterministic intelligence`, split at the comma:
  first half `textMuted`, second half `accentText`. Rendered **uppercase** (`.toUpperCase()` at the
  display layer only -- the underlying copy stays the mixed-case string above).
- **Icon** -- the split tile: one rounded square cut down the middle into the wordmark's two boxes.
  The left half is accent with an `onAccent` capital `A`; the right half is `onAccent` with an
  accent capital `I`; an accent outline (16 of 1024 units) frames both. Cap height is 33 percent
  of the tile (the maskable variant 31 percent, pulled toward the centre to stay inside the safe
  zone); corner radius 21 percent. It holds at 56, 32 and 16 pixels.

### Sign-in screen (`lib/src/screens/login_screen.dart`)

The sign-in lockup is deliberately larger than the base 44px wordmark above -- tuned live against
the running app (REQ-UI-088 bug-004/bug-005), not derived from a formula. The values below are
`AppBrandScale`:

| Element | Value |
|---|---|
| Wordmark | `BrandWordmark(fontSize: 64)`, wrapped in `FittedBox(fit: BoxFit.scaleDown)` inside a 560px-max-width `ConstrainedBox` -- renders at the full 64px whenever there's room and shrinks only as needed at the 360px minimum supported width (REQ-UI-087 AC-001) |
| Wordmark -> tagline gap | 12px |
| Tagline | JetBrains Mono, 15px, 0.14em letter-spacing, 1.5 line-height, uppercase (see above) |
| Tagline -> sign-in button gap | 64px -- pulls the lockup up and away from the button rather than crowding it |
| Sign-in button / version label column | unchanged, capped at 320px |

Committed assets, generated by [`tools/brand/generate_brand_assets.py`](../tools/brand/generate_brand_assets.py):

| File | Use |
|---|---|
| `assets/brand/artalized-icon.svg` | rounded, standard |
| `assets/brand/artalized-icon-maskable.svg` | full-bleed, Android adaptive and web `purpose: maskable` |
| `assets/brand/artalized-icon-1024.png` | raster master |
| `assets/brand/artalized-icon-maskable-1024.png` | raster master, maskable |
| `assets/brand/artalized-wordmark-on-dark.svg` | full wordmark, light text for dark pages (also copied to the platform README) |
| `assets/brand/artalized-wordmark-on-light.svg` | full wordmark, dark text for light pages (also copied to the platform README) |

The generator draws the `A` and the `I` as vector geometry rather than as JetBrains Mono text, so
the assets are reproducible without the font installed and the `A`'s counter stays open at favicon
size. The `I` is the font's slab capital reduced to a serif, a stem and a serif. The wordmark files
are the exception: every letter is converted from the shipped JetBrains Mono outlines to a vector
path (fontTools), mirroring `BrandWordmark`'s em-relative sizes, so a README image needs no font.
Re-run it after any
accent change; it takes its colours and proportions from `house-style/tokens.json`. The Linux
desktop-entry icon (`linux/icons/artalized_ui.png`) is a 256 px resize of the PNG master, and the
other platform icons come from `flutter_launcher_icons` (`dart run flutter_launcher_icons` at the repository root).

---

## Standing rules

- **One selection model.** Selected, focused and primary are painted with the accent and nothing
  else is.
- **A visible focus ring.** A 2 px accent outline at 2 px offset, on `focus-visible` only, on every
  control including canvas nodes and sidebar rows.
- **Neutral information.** The accent is a claim on attention, so it must not carry information
  that needs none.
- **Keep the contrast gate.** A permanent test asserts every text token clears 4.5:1 on its own
  ground, every node-kind colour clears 3:1 as a non-text colour and 4.5:1 as label text, and
  every code token clears 4.5:1, so a future ramp change cannot quietly move the floor.
- **Tokens, not literals.** Enforced by `test/design_token_scan_test.dart`.
