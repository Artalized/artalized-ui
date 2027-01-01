# Artalized house style

The colours, type, spacing and icons of the Artalized products, as one source file and the files
generated from it. The Artalized client owns the style; the website and add-ons use a pinned
version of these files instead of copying values.

## Files

| File | Holds |
|---|---|
| `tokens.json` | The source: every token, with what it is for |
| `artalized-house-style.css` | CSS custom properties for the dark and the light theme |
| `artalized_house_style-<version>.tar.gz` | A Flutter package with the same values as Dart constants |
| `CHANGELOG.md` | The tokens each version changed |
| `SHA256SUMS` | The checksum of every file |

## Get a version

Each version has its own directory, which never changes after it is published:

```text
https://artalized.com/downloads/house-style/v<version>/
```

Set the version in one place, download the files you use with `SHA256SUMS`, and verify them:

```bash
version=0.1.0
base="https://artalized.com/downloads/house-style/v${version}"
curl -fsSO "${base}/artalized-house-style.css" -fsSO "${base}/SHA256SUMS"
sha256sum --check --ignore-missing SHA256SUMS
```

## CSS

```css
.panel {
  background: var(--art-surface);
  color: var(--art-text);
  border-radius: var(--art-radius-card);
  font-family: var(--art-font-sans);
}
```

| Properties | Tokens |
|---|---|
| `--art-<name>` | Surfaces, text and accent: `--art-canvas`, `--art-text-muted`, `--art-accent` |
| `--art-status-<state>` | Run states; `--art-status-<state>-text` is the tint for words |
| `--art-kind-<kind>` | Node kinds |
| `--art-code-<part>` | Syntax colours |
| `--art-model-<1-6>-<kind of token>` | Token-usage charts |
| `--art-font-sans`, `--art-font-mono` | Font stacks |
| `--art-type-<style>-<property>` | Type scale: `family`, `size`, `weight`, `line-height`, `letter-spacing`, `transform` |
| `--art-space-*`, `--art-radius-*`, `--art-stroke-*`, `--art-icon-size-*`, `--art-breakpoint-*` | Sizes in pixels |
| `--art-motion-*`, `--art-opacity-*`, `--art-elevation-*`, `--art-brand-*` | Durations, opacities, elevation levels and the wordmark |

Dark is the default, and light follows the reader's system setting. Set `data-theme="dark"` or
`data-theme="light"` on the root, or on any element, to fix the theme from there down. CSS does not
allow a custom property in a media query, so copy a breakpoint into the query. Icon names are only in
`tokens.json` and the Dart package.

## Flutter

Extract the package, add it as a path dependency and import it:

```dart
import 'package:artalized_house_style/artalized_house_style.dart';

final color = AppColorRamp.dark.accent;
const gap = AppSpacing.md;
```

Its classes are `AppColorRamp`, `StatusPalette`, `NodeKindPalette` and `CodePalette`, each with a
`dark` and a `light` value, and the constants of `AppTypeScale`, `AppTypeFaces`, `AppSpacing`,
`AppRadius`, `AppElevation`, `AppStroke`, `AppOpacity`, `AppMotion`, `AppIconSize`,
`AppBreakpointWidths`, `AppIcons`, `AppStatusIcons`, `AppBrandScale`, `AppModelHues`,
`AppSwatchColors` and `AppQrColors`.

## Public surface and versions

The public surface is every token path in `tokens.json`, every `--art-` property and every public
Dart name. Versions follow Semantic Versioning: a major version removes or renames one of these, a
minor version adds one or changes a value, and a patch version changes only text. Before 1.0.0 a
minor version may also remove or rename.

## Licence

The tokens and every file here are Copyright 2026 Dennis Logghe, licensed under Apache-2.0; see
`LICENSE`.

The type faces are not part of these files. Each has its own open licence, the SIL Open Font
License 1.1 (OFL-1.1), and you install them yourself:

- [IBM Plex Sans](https://github.com/IBM/plex), OFL-1.1
- [JetBrains Mono](https://github.com/JetBrains/JetBrainsMono), OFL-1.1
- [Noto Emoji](https://github.com/googlefonts/noto-emoji), OFL-1.1
