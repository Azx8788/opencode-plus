// The manage-space entrypoint (ManageSpaceActivity → manageSpaceMain in
// main.dart): its own small app, not the whole one. It reads no profiles'
// secrets, connects to nothing and starts nothing; it only measures the
// app's files and offers export, cache clearing and delete. It reads the
// saved appearance and theme (plain preferences) so it looks like the app.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'builtin/project_export.dart';
import 'builtin/project_export_controller.dart';
import 'l10n/app_localizations.dart';
import 'state/app_locale.dart' show resolveAppLocales;
import 'state/app_preferences.dart';
import 'state/effects.dart';
import 'state/profiles.dart' show AppAppearance, ProfileStore, ThemePackId;
import 'ui/app_visuals.dart';
import 'ui/screens/manage_space_screen.dart';

void runManageSpaceApp() {
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(_start());
}

Future<void> _start() async {
  var appearance = AppAppearance.dark;
  var themePack = ThemePackId.opencode;
  String? fontFamily;
  AppPreferencesSnapshot? preferences;
  try {
    // Only the plain display preferences; no secure storage is touched.
    final store = ProfileStore(prefs: await SharedPreferences.getInstance());
    appearance = store.appearance;
    themePack = store.themePack;
    preferences = store.appPreferences.value;
    if (!preferences.applicationTheme.enabled) {
      await store.appFonts.ready;
      fontFamily = store.appFonts.value.family;
    }
  } on Object {
    // Unreadable preferences: the app's defaults (dark, OpenCode).
  }
  runApp(
    ManageSpaceApp(
      controller: ProjectExportController(
        platform: MethodChannelProjectExport(),
      ),
      appearance: appearance,
      themePack: themePack,
      fontFamily: fontFamily,
      preferences: preferences,
    ),
  );
}

class ManageSpaceApp extends StatelessWidget {
  const ManageSpaceApp({
    super.key,
    required this.controller,
    this.onClose,
    this.appearance = AppAppearance.dark,
    this.themePack = ThemePackId.opencode,
    this.fontFamily,
    this.preferences,
  });

  final ProjectExportController controller;
  final VoidCallback? onClose;

  /// Settings › Appearance, as the app saved it (dark when never chosen,
  /// like the app), so the page follows the app and the device setting.
  final AppAppearance appearance;
  final ThemePackId themePack;
  final String? fontFamily;
  final AppPreferencesSnapshot? preferences;

  @override
  Widget build(BuildContext context) {
    final visuals = AppVisuals.resolve(
      preferences ??
          AppPreferencesSnapshot(
            appearance: appearance,
            themePack: themePack,
            locale: null,
            effects: KitEffects.defaults,
            reasoningExpanded: false,
            timestampsVisible: false,
          ),
      fontFamily,
    );
    return MaterialApp(
      title: 'OpenCode Plus',
      debugShowCheckedModeBanner: false,
      themeMode: visuals.mode,
      theme: visuals.light,
      darkTheme: visuals.dark,
      locale: preferences?.locale,
      builder: (context, child) => AppVisualScope(
        visuals: visuals,
        child: child ?? const SizedBox.shrink(),
      ),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      localeListResolutionCallback: resolveAppLocales,
      home: ManageSpaceScreen(controller: controller, onClose: onClose),
    );
  }
}
