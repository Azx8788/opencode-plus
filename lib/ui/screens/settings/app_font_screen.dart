import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../../l10n/app_localizations.dart';
import '../../../state/app_fonts.dart';
import '../../app_theme.dart' show AppStatusTone;
import '../../kit/kit.dart';

Future<List<AppFontFile>> _pickFonts() async {
  // Some providers label fonts as generic binary. Validate the selected
  // documents ourselves rather than hiding those fonts in the system picker.
  final files = await FilePicker.pickFiles();
  return [
    for (final file in files)
      (name: file.name, length: file.length, read: file.readAsByteStream),
  ];
}

typedef _Feedback = ({String text, AppStatusTone tone});

class AppFontScreen extends StatefulWidget {
  const AppFontScreen({
    super.key,
    required this.store,
    this.pickFonts = _pickFonts,
  });

  final AppFontStore store;
  final Future<List<AppFontFile>> Function() pickFonts;

  @override
  State<AppFontScreen> createState() => _AppFontScreenState();
}

class _AppFontScreenState extends State<AppFontScreen> {
  bool _busy = false;
  bool _importing = false;
  _Feedback? _feedback;

  static String _error(AppLocalizations copy, AppFontFailure failure) =>
      switch (failure) {
        AppFontFailure.invalidFile => copy.appFontInvalid,
        AppFontFailure.tooLarge => copy.appFontTooLarge,
        AppFontFailure.libraryFull => copy.appFontLibraryFull,
        AppFontFailure.importFailed => copy.appFontImportFailed,
        AppFontFailure.unavailable => copy.appFontUnavailable,
        AppFontFailure.saveFailed => copy.appFontSaveFailed,
      };

  Future<void> _run(
    Future<_Feedback?> Function(AppLocalizations) action, {
    bool importing = false,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _importing = importing;
      _feedback = null;
    });
    final copy = AppLocalizations.of(context);
    _Feedback? feedback;
    try {
      feedback = await action(copy);
    } catch (failure) {
      final reason = failure is AppFontFailure
          ? failure
          : importing
          ? AppFontFailure.importFailed
          : AppFontFailure.saveFailed;
      feedback = (text: _error(copy, reason), tone: AppStatusTone.failure);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _importing = false;
          _feedback = feedback;
        });
      }
    }
  }

  void _import() => unawaited(
    _run((copy) async {
      final files = await widget.pickFonts();
      if (files.isEmpty || !mounted) return null;
      final result = await widget.store.importFonts(files);
      final errors = result.failures;
      if (errors.isEmpty) {
        return (
          text: copy.appFontImported(result.added),
          tone: AppStatusTone.ok,
        );
      }
      final text = result.added == 0
          ? _error(
              copy,
              errors.toSet().length == 1
                  ? errors.first
                  : AppFontFailure.importFailed,
            )
          : copy.appFontPartial(result.added, errors.length);
      return (text: text, tone: AppStatusTone.failure);
    }, importing: true),
  );

  void _select(String id) => unawaited(
    _run((_) async {
      await widget.store.select(id);
      return null;
    }),
  );

  Future<void> _remove(AppFontEntry font) async {
    if (_busy || !mounted) return;
    final copy = AppLocalizations.of(context);
    final confirmed = await showKitConfirm(
      context,
      title: copy.appFontRemove,
      body: copy.appFontRemoveBody(KitBidi.auto(font.name)),
      confirmLabel: copy.appFontRemoveAction,
      kind: KitConfirmKind.destructive,
    );
    if (!confirmed || !mounted) return;
    await _run((_) async {
      await widget.store.remove(font.id);
      return null;
    });
  }

  static String _label(AppLocalizations copy, AppFontPreset preset) =>
      switch (preset) {
        AppFontPreset.defaultFont => copy.appFontDefault,
        AppFontPreset.serif => copy.appFontSerif,
        AppFontPreset.monospace => copy.appFontMonospace,
      };

  @override
  Widget build(BuildContext context) {
    final copy = AppLocalizations.of(context);
    final tokens = KitTokens.of(context);
    return KitScreen(
      topBar: KitTopBar(title: copy.appFontTitle),
      width: KitScreenWidth.reading,
      body: ValueListenableBuilder<AppFontLibrary>(
        valueListenable: widget.store,
        builder: (context, library, _) {
          final full = library.fonts.length >= AppFontStore.maxFonts;
          final activeUnavailable = library.unavailable.contains(
            library.selected,
          );
          return ListView(
            padding: KitScreen.padding(context),
            children: [
              KitText(copy.appFontDescription),
              SizedBox(height: tokens.space4),
              KitSectionLabel(copy.appFontPreviewTitle),
              KitMarkdown(
                copy.appFontPreview,
                selectable: false,
                interactive: false,
              ),
              SizedBox(height: tokens.space5),
              // Faces differ in how large their glyphs are drawn inside the
              // same em; this is the one control that makes a face drawn small
              // read at the size the interface was designed around.
              KitSectionLabel(copy.appFontScaleTitle),
              SizedBox(height: tokens.space2),
              KitText(copy.appFontScaleBody, role: KitTextRole.secondary),
              SizedBox(height: tokens.space3),
              KitStepSlider<int>(
                key: const ValueKey('app-font-scale'),
                semanticsLabel: copy.appFontScaleTitle,
                steps: [
                  for (final percent in AppFontStore.scalePercents)
                    KitSliderStep(
                      key: ValueKey('app-font-scale-$percent'),
                      value: percent,
                      label: copy.appFontScalePercent('$percent'),
                    ),
                ],
                selected: (library.scale * 100).round(),
                onChanged: _busy
                    ? null
                    : (percent) => unawaited(
                        _run((_) async {
                          await widget.store.setScale(
                            library.selected,
                            percent / 100,
                          );
                          return null;
                        }),
                      ),
              ),
              SizedBox(height: tokens.space5),
              KitText(copy.appFontFileHelp, role: KitTextRole.secondary),
              SizedBox(height: tokens.space2),
              KitButton.secondary(
                key: const ValueKey('app-font-import'),
                label: copy.appFontImport,
                onPressed: _busy || full ? null : _import,
                working: _importing,
                expand: false,
              ),
              if (full)
                KitText(copy.appFontLibraryFull, role: KitTextRole.secondary),
              if (_feedback case final feedback?) ...[
                SizedBox(height: tokens.space3),
                KitNotice(message: feedback.text, tone: feedback.tone),
              ],
              if (activeUnavailable) ...[
                SizedBox(height: tokens.space3),
                KitNotice(
                  message: copy.appFontActiveUnavailable,
                  tone: AppStatusTone.failure,
                ),
              ],
              SizedBox(height: tokens.space4),
              IgnorePointer(
                ignoring: _busy,
                child: KitChoiceList<String>.single(
                  semanticsLabel: copy.appFontTitle,
                  selected: library.selected,
                  onSelected: _select,
                  choices: [
                    for (final preset in AppFontPreset.values)
                      KitChoice(
                        key: ValueKey('app-font-${preset.name}'),
                        value: preset.name,
                        title: _label(copy, preset),
                      ),
                    for (final font in library.fonts)
                      KitChoice(
                        key: ValueKey('app-font-${font.id}'),
                        value: font.id,
                        title: KitBidi.auto(font.name),
                        supporting: library.unavailable.contains(font.id)
                            ? copy.appFontUnavailable
                            : null,
                        menu: [
                          KitMenuItem(
                            label: copy.appFontRemove,
                            destructive: true,
                            onSelected: () => unawaited(_remove(font)),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
