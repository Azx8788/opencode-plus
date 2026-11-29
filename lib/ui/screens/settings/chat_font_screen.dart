import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../../l10n/app_localizations.dart';
import '../../../state/chat_font.dart';
import '../../app_theme.dart' show AppStatusTone;
import '../../kit/kit.dart';

Future<ChatFontFile?> _pickFont() async {
  // Some Android document providers advertise fonts as generic binary files.
  // Accept those too, then check the extension and bytes before importing.
  final file = await FilePicker.pickFile();
  return file == null
      ? null
      : (name: file.name, length: file.length, read: file.readAsByteStream);
}

class ChatFontScreen extends StatefulWidget {
  const ChatFontScreen({
    super.key,
    required this.store,
    this.pickFont = _pickFont,
  });

  final ChatFontStore store;
  final Future<ChatFontFile?> Function() pickFont;

  @override
  State<ChatFontScreen> createState() => _ChatFontScreenState();
}

class _ChatFontScreenState extends State<ChatFontScreen> {
  bool _busy = false;
  bool _picking = false;
  String? _error;

  Future<void> _run(
    Future<void> Function() action, {
    bool picking = false,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _picking = picking;
      _error = null;
    });
    String? error;
    try {
      await action();
    } catch (failure) {
      if (!mounted) return;
      final copy = AppLocalizations.of(context);
      error = switch (failure) {
        ChatFontFailure.invalidFile => copy.chatFontInvalid,
        ChatFontFailure.tooLarge => copy.chatFontTooLarge,
        ChatFontFailure.saveFailed => copy.chatFontSaveFailed,
        _ => picking ? copy.chatFontImportFailed : copy.chatFontSaveFailed,
      };
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _picking = false;
          _error = error;
        });
      }
    }
  }

  void _pick() => unawaited(
    _run(() async {
      final file = await widget.pickFont();
      if (mounted && file != null) await widget.store.importFont(file);
    }, picking: true),
  );

  void _select(ChatFontMode mode) {
    final font = widget.store.value;
    if (mode == ChatFontMode.custom &&
        (font.customName == null || font.customUnavailable)) {
      _pick();
    } else {
      unawaited(_run(() => widget.store.select(mode)));
    }
  }

  static String _label(AppLocalizations copy, ChatFontMode mode) =>
      switch (mode) {
        ChatFontMode.defaultFont => copy.chatFontDefault,
        ChatFontMode.serif => copy.chatFontSerif,
        ChatFontMode.monospace => copy.chatFontMonospace,
        ChatFontMode.custom => copy.chatFontCustom,
      };

  @override
  Widget build(BuildContext context) {
    final copy = AppLocalizations.of(context);
    final tokens = KitTokens.of(context);
    return KitScreen(
      topBar: KitTopBar(title: copy.chatFontTitle),
      width: KitScreenWidth.reading,
      body: ValueListenableBuilder<ChatFontSelection>(
        valueListenable: widget.store,
        builder: (context, font, _) => ListView(
          padding: KitScreen.padding(context),
          children: [
            KitText(copy.chatFontDescription),
            SizedBox(height: tokens.space4),
            IgnorePointer(
              ignoring: _busy,
              child: KitChoiceList<ChatFontMode>.single(
                semanticsLabel: copy.chatFontTitle,
                choices: [
                  for (final mode in ChatFontMode.values)
                    KitChoice(
                      key: ValueKey('chat-font-${mode.name}'),
                      value: mode,
                      title: _label(copy, mode),
                    ),
                ],
                selected: font.mode,
                onSelected: _select,
              ),
            ),
            SizedBox(height: tokens.space4),
            KitText(copy.chatFontFileHelp, role: KitTextRole.secondary),
            if (font.customName case final name?) ...[
              SizedBox(height: tokens.space2),
              KitText(
                KitBidi.auto(name),
                key: const ValueKey('chat-font-file-name'),
                role: KitTextRole.rowTitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            SizedBox(height: tokens.space2),
            Wrap(
              spacing: tokens.space2,
              runSpacing: tokens.space2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                KitButton.secondary(
                  key: const ValueKey('chat-font-import'),
                  label: font.customName == null
                      ? copy.chatFontImport
                      : copy.chatFontReplace,
                  onPressed: _busy ? null : _pick,
                  working: _picking,
                  expand: false,
                ),
                if (font.customName != null)
                  KitButton.tertiary(
                    key: const ValueKey('chat-font-remove'),
                    label: copy.chatFontRemove,
                    onPressed: _busy
                        ? null
                        : () => unawaited(_run(widget.store.removeCustom)),
                  ),
              ],
            ),
            if ((_error ??
                    (font.customUnavailable ? copy.chatFontUnavailable : null))
                case final message?) ...[
              SizedBox(height: tokens.space3),
              KitNotice(message: message, tone: AppStatusTone.failure),
            ],
            SizedBox(height: tokens.space6),
            KitSectionLabel(copy.chatFontPreviewTitle),
            KitChatFont(
              family: font.family,
              child: KitMarkdown(
                copy.chatFontPreview,
                useChatFont: true,
                selectable: false,
                interactive: false,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
