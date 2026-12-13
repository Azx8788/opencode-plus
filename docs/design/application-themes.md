# Application themes

Settings → This app → App theme (应用主题) selects one rendering owner:

- **Appearance** uses the existing colour pack, accent, material, corners,
  density, background, glow, glass, text size and imported app font.
- **Claude theme / Claude主题** uses its complete palette, type and component
  geometry. Its light/dark/system, text size, calm/off motion and haptics are
  saved independently. Selecting it does not rewrite Appearance or font files.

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
captures go to `build/qa/application-theme-*.png` and CI artifacts. The existing
app-font regression suite checks the Appearance path still honors its fonts.
