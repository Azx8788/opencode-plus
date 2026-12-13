# Application themes

Settings → This app → App theme (应用主题) selects one rendering owner:

- **Appearance** uses the existing colour pack, accent, material, corners,
  density, background, glow, glass, text size and imported app font.
- **Claude theme / Claude主题** uses its complete palette, type and component
  geometry. Its light/dark/system, text size, calm/off motion and haptics are
  saved independently. Selecting it does not rewrite Appearance or font files.
- **Lucent / 澄光** uses a cool luminous ground, ink actions, sans type and
  rounded groups. Switching between complete themes retains the same comfort
  choices. The separate Appearance profile is restored only on explicit return.

`oc.applicationTheme` is one acknowledged JSON preference. Missing, malformed
or unknown theme records keep Appearance. Failed writes do not activate a theme.
Both editors show a paused explanation and an explicit return to Appearance
while the application theme is enabled, including when reached through search.

`AppVisuals.resolve` is the rendering boundary for the main app, manage-space
and widget-overlay engines. Only the selected owner's inputs enter ThemeData,
KitEffects and the text scaler. ApplicationThemeDesign also guards the style,
geometry, glass, background and composer glow against a nested legacy scope.
The phone's accessibility text scaling and reduced-motion preferences still
apply. The theme is independent of the selected coding agent or model.

## Design source and adaptation

### Lucent

Read in full with curl and inspected at original size on 2026-12-13:

- https://stringers.io/brands/md/apple.md
- https://stringers.io/brands/refs-zh/apple.jpg (four mobile screens)

The reference is a guide to scale and density only. This is an independent
OpenCode Plus design. No source marks, proprietary type, icons, illustrations,
screenshots, sample data or business copy are included.

| Source | App role | Light / dark |
| --- | --- | --- |
| Air | ground | #F3F4F6 / #14161A, still ice, silver and mint light at the edges |
| Air accents | static background | #E4ECF4, #F1EEEA, #E3F0EA / #1B2330, #211F20, #172622 |
| Surface | groups, panels, sheets | #FFFFFF / #21242A; grouped content 92% opaque |
| Tile | wells, prompt | #F4F4F6 / #30343C |
| Ink | primary words, actions, working, keywords | #111114 / #F4F5F8 |
| Titanium | supporting, metadata | #606067, #64646B / #C6CAD2, #B0B6C1 |
| Hair | inset divider | ink 7% / 12% |
| Jade | completed work only | #09664B / #75D8B3 |

The reference's paler tertiary and jade are darkened for small text even on
the ice edge. Requests and failures use ink with words and glyphs. Dark is a
new graphite adaptation. Offline variable Noto Sans SC replaces platform-only
faces; tabular numerals and zero tracking keep mixed scripts aligned. Type
(size/line): large title 32/40 bold, bar title 26/34 semibold, section 22/30
semibold, card 17/24 semibold, row 16/23, body 16/24 (answer 16/26),
supporting 14/20, label 15/21, caption 13/18 medium, button 17/23 semibold,
code 14/21 AppMono.

Aim for two-thirds useful content: 16 side gutters, 20 free-text rails, 28
between sections, 12 between cards. Groups r26 with 14 padding, r12 wells,
32 × 32 icon wells r9, rows ≥56. Prompts r22, up to 75% of the column.
Controls only: bounded Flutter backdrop blur, bright lens edges, ink selection
and capsule actions; 44 visual circles inside ≥48 touch targets. The existing
phone shell uses top controls rather than tabs. Conversations scroll under the
measured header; keep the draft's opaque safety band and send control together
so code never shows through the field. Reduced motion and high contrast use
solid controls. No dependency on Appearance's glass or live background choice.

### Claude theme

Read in full with curl on 2026-12-13:

- https://stringers.io/brands/md/claude.md (v2, iter3)
- https://stringers.io/brands/refs-zh/claude.jpg (four-screen mobile reference)

The theme borrows the language, not the source product: no Claude logo, radial
spark, illustrations, example products, concert content or screenshots ship.
The app keeps OpenCode Plus's identity. The requested name identifies the theme,
not an affiliation. A plain clay square is the preview's only decorative accent.

Light: canvas #FAF9F5, interactive surfaces #FFFFFF, sunk surface #F0EEE6,
ink #141413, secondary #5E5D59, hairline #E6E3DA. The reference's decorative
tertiary grey is deepened to #6B6961 for small-label contrast. Primary actions
and links are ink, never clay. Status meaning continues through words and icons.
Dark is an original warm-charcoal adaptation; the source defines only light.

Bundled Noto Serif SC provides Chinese and Latin titles and answer prose without
network requests or reliance on Android having Songti. Regular display 34/44,
bold title 25/34, answer 17/27; controls remain sans, code mono. The font's source,
hash and unmodified OFL licence are committed with the asset. App-imported fonts
are not passed into this theme. User prompts are sans on a right-aligned sunk
bubble (75% width), answers are unboxed serif prose. Cards/groups r18, composer
r28, icon tiles r10, margins 20, sections 32, settings rows at least 54. System
touch targets stay at least 48. Composer underlay is opaque and its measured
clearance prevents text from showing through the bottom controls.

## Verification

`test/application_theme_test.dart` exercises storage refusal, restart, profile
restoration, inactive writes, contrast, actual transcript typography, legacy
editor entry points, Chinese 390×844 layouts and 320-wide 250% text. Four layout
captures per theme go to `build/qa/application-theme-*.png` and CI artifacts:
`lucent-{settings,theme,conversation,dark}.png` for 澄光 and the unprefixed set
for the Claude theme. The existing app-font regression suite checks the
Appearance path still honors its fonts.
