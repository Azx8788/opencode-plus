import 'dart:async';

import 'package:flutter/material.dart';

import '../../domain/models.dart';
import '../../domain/server_gateway.dart';
import '../../domain/session_history.dart';
import '../../l10n/app_localizations.dart';
import '../../state/connection.dart';
import '../app_theme.dart';
import '../kit/kit.dart';
import '../widgets/android_scroll_capture.dart';
import '../widgets/product_states.dart' show productErrorText;
import 'chat_screen.dart' show conversationTranscriptDocument;

/// The whole conversation in chronological order, made for reading and for
/// Android's "scroll capture" long screenshot. The live chat is a reversed
/// list (newest at the bottom), so its downward scroll capture stops at once;
/// this document starts at the oldest message and continues downward.
class ConversationDocumentScreen extends StatefulWidget {
  const ConversationDocumentScreen({
    super.key,
    required this.controller,
    required this.sessionID,
  });

  final ConnectionController controller;
  final String sessionID;

  @override
  State<ConversationDocumentScreen> createState() =>
      _ConversationDocumentScreenState();
}

class _ConversationDocumentScreenState
    extends State<ConversationDocumentScreen> {
  late final int _location;
  List<MessageWithParts> _messages = const [];
  bool _loading = true;
  Object? _error;

  AppLocalizations get _l10n =>
      lookupAppLocalizations(Localizations.localeOf(context));
  bool get _current =>
      mounted && widget.controller.locationRevision == _location;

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

  @override
  Widget build(BuildContext context) {
    final l10n = _l10n;
    final tokens = KitTokens.of(context);
    return KitScreen(
      topBar: KitTopBar(title: l10n.conversationDocumentTitle),
      loading: _loading,
      loadingLabel: l10n.exportDownloading,
      body: _error != null
          ? KitStateView.error(
              title: l10n.exportFailed,
              body: productErrorText(_error!),
              retry: KitAction(label: l10n.refreshRetry, onPressed: _load),
            )
          : _loading
          ? ListView(
              padding: KitScreen.padding(context),
              children: const [KitSkeletonRows(count: 8)],
            )
          : AndroidScrollCapture(
              topInset: 0,
              bottomInset: 0,
              startAtOldest: true,
              onActive: (_) {},
              child: SingleChildScrollView(
                key: const ValueKey('conversation-document-scroll'),
                padding: KitScreen.padding(context),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    KitNotice(
                      icon: AppIconography.text,
                      message: l10n.conversationDocumentHint,
                    ),
                    SizedBox(height: tokens.space3),
                    conversationTranscriptDocument(messages: _messages),
                  ],
                ),
              ),
            ),
    );
  }
}
