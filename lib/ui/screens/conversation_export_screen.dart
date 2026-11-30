import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../domain/conversation_text_export.dart';
import '../../domain/models.dart';
import '../../domain/server_gateway.dart';
import '../../domain/session_history.dart';
import '../../l10n/app_localizations.dart';
import '../../state/connection.dart';
import '../app_theme.dart';
import '../kit/kit.dart';
import 'session_export_screen.dart' show SaveSessionExport;
import 'package:file_picker/file_picker.dart';

Future<Uri?> _saveText(String name, Uint8List bytes, String mime) =>
    FilePicker.saveFile(fileName: name, bytes: bytes, mimeType: mime);

class ConversationExportScreen extends StatefulWidget {
  const ConversationExportScreen({
    super.key,
    required this.controller,
    required this.sessionID,
    this.saveFile = _saveText,
  });

  final ConnectionController controller;
  final String sessionID;
  final SaveSessionExport saveFile;

  @override
  State<ConversationExportScreen> createState() =>
      _ConversationExportScreenState();
}

class _ConversationExportScreenState extends State<ConversationExportScreen> {
  late final int _location;
  List<MessageWithParts> _messages = const [];
  final Set<String> _excluded = {};
  bool _loading = true;
  bool _saving = false;
  bool _assistantOnly = false;
  bool _process = false;
  bool _saved = false;
  Object? _error;
  bool get _current =>
      mounted && _location == widget.controller.locationRevision;
  AppLocalizations get _l10n =>
      lookupAppLocalizations(Localizations.localeOf(context));
  List<MessageWithParts> get _choices => _messages
      .where(
        (m) =>
            (!_assistantOnly || m.info.role == 'assistant') &&
            conversationMessageText(m, includeProcess: _process).isNotEmpty,
      )
      .toList();
  List<MessageWithParts> get _selected =>
      _choices.where((m) => !_excluded.contains(m.info.id)).toList();

  @override
  void initState() {
    super.initState();
    _location = widget.controller.locationRevision;
    widget.controller.addListener(_changed);
    unawaited(_load());
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = await widget.controller.prepareActionTransport();
      if (!_current) return;
      if (api == null) throw ProductException(_l10n.exportFailed);
      final boundary = widget
          .controller
          .sessionsById[widget.sessionID]
          ?.stagedRevert
          ?.messageID;
      final first = await api.messagePage(widget.sessionID);
      final messages = await collectSessionHistoryPages(
        firstPage: first,
        readPage: (cursor) => api.messagePage(widget.sessionID, cursor: cursor),
        isCurrent: () => _current,
        boundary: boundary,
      );
      if (_current) setState(() => _messages = messages);
    } catch (error) {
      if (_current) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save() async {
    if (!_current || _loading || _saving || _selected.isEmpty) return;
    final l10n = _l10n;
    final title =
        widget.controller.sessionsById[widget.sessionID]?.title ??
        l10n.exportTitle;
    final text = conversationTextExport(
      title: title,
      messages: _selected,
      userLabel: l10n.chatUiUser,
      assistantLabel: l10n.chatUiAssistant,
      includeProcess: _process,
    );
    setState(() {
      _saving = true;
      _saved = false;
      _error = null;
    });
    try {
      final id = widget.sessionID.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      final saved = await widget.saveFile(
        'opencode-$id.txt',
        Uint8List.fromList(utf8.encode(text)),
        'text/plain',
      );
      if (_current) setState(() => _saved = saved != null);
    } catch (_) {
      if (_current) {
        setState(() => _error = ProductException(l10n.sessionExportSaveFailed));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = _l10n;
    final tokens = KitTokens.of(context);
    final choices = _choices;
    final selected = _selected.length;
    final disabled = !_current
        ? l10n.exportChanged
        : _loading
        ? l10n.exportDownloading
        : selected == 0
        ? l10n.conversationExportEmpty
        : null;
    return PopScope(
      canPop: !_saving,
      child: KitScreen(
        topBar: KitTopBar(title: l10n.exportTitle),
        loading: _loading,
        loadingLabel: l10n.exportDownloading,
        bottom: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!_current) KitNotice(message: l10n.exportChanged),
            if (_error != null)
              KitNotice.error(
                message: _loading ? l10n.exportDownloading : l10n.exportFailed,
                retry: !_saving && _current
                    ? KitAction(label: l10n.refreshRetry, onPressed: _load)
                    : null,
              ),
            if (_saved)
              KitNotice(tone: AppStatusTone.ok, message: l10n.exportSaved),
            KitActionBlock(
              primary: KitAction(
                key: const ValueKey('conversation-export-save'),
                label: l10n.conversationExportSave(selected),
                icon: AppIconography.download,
                working: _saving,
                disabledReason: disabled,
                onPressed: disabled == null && !_saving ? _save : null,
              ),
            ),
          ],
        ),
        body: ListView.builder(
          padding: KitScreen.padding(context),
          itemCount: choices.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: EdgeInsets.symmetric(vertical: tokens.space2),
                    child: KitText(l10n.conversationExportDescription),
                  ),
                  KitSwitchRow(
                    key: const ValueKey('conversation-export-assistant-only'),
                    title: l10n.conversationExportAssistantOnly,
                    value: _assistantOnly,
                    onChanged: _saving
                        ? null
                        : (value) => setState(() {
                            _assistantOnly = value;
                            _saved = false;
                          }),
                  ),
                  KitSwitchRow(
                    title: l10n.conversationExportProcess,
                    value: _process,
                    onChanged: _saving
                        ? null
                        : (value) => setState(() {
                            _process = value;
                            _saved = false;
                          }),
                  ),
                  Row(
                    children: [
                      KitButton.tertiary(
                        label: l10n.conversationExportSelectAll,
                        onPressed: _saving
                            ? null
                            : () => setState(() {
                                _excluded.clear();
                                _saved = false;
                              }),
                      ),
                      KitButton.tertiary(
                        label: l10n.conversationExportSelectNone,
                        onPressed: _saving
                            ? null
                            : () => setState(() {
                                _excluded.addAll(
                                  _messages.map((m) => m.info.id),
                                );
                                _saved = false;
                              }),
                      ),
                    ],
                  ),
                  KitText(
                    l10n.conversationExportPrivacy,
                    role: KitTextRole.caption,
                  ),
                ],
              );
            }
            final message = choices[index - 1];
            final text = conversationMessageText(
              message,
              includeProcess: _process,
            );
            return CheckboxListTile(
              key: ValueKey('export-message-${message.info.id}'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: !_excluded.contains(message.info.id),
              title: KitText(
                message.info.role == 'assistant'
                    ? l10n.chatUiAssistant
                    : l10n.chatUiUser,
                role: KitTextRole.label,
              ),
              subtitle: KitText(
                text,
                role: KitTextRole.secondary,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
              onChanged: _saving
                  ? null
                  : (value) => setState(() {
                      value == true
                          ? _excluded.remove(message.info.id)
                          : _excluded.add(message.info.id);
                      _saved = false;
                    }),
            );
          },
        ),
      ),
    );
  }
}
