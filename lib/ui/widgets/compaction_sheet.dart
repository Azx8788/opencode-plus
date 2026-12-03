import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:uuid/uuid.dart';

import '../../domain/product_repository.dart';
import '../../domain/server_gateway.dart';
import '../../l10n/app_localizations.dart';
import '../../state/connection.dart';
import '../app_theme.dart';
import '../kit/kit.dart';
import 'product_states.dart' show productErrorText;

/// One admission flow for `/compact`, the conversation menu, and both
/// context displays. An unavailable capability is never tried by a write.
Future<bool> showSessionCompaction(
  BuildContext context, {
  required ConnectionController controller,
  required String sessionID,
  required int knownTurns,
  required bool historyComplete,
  Key? confirmKey,
}) async {
  final copy = AppLocalizations.of(context);
  if (controller.isIsolated || !controller.capabilities.sessionCompact) {
    return false;
  }
  final location = controller.locationRevision;
  final profile = controller.profile?.id;
  final repository = await controller.prepareActionRepository();
  bool sameScope() =>
      controller.locationRevision == location &&
      controller.profile?.id == profile &&
      identical(controller.repository, repository);

  void guard() {
    if (!context.mounted || !sameScope()) {
      throw ProductException(copy.activeContextChanged);
    }
    if (repository == null) {
      throw ProductException(copy.e7SharedOpenCodeIsReconnectingTryAgain);
    }
    if (controller.busySessions.contains(sessionID) ||
        controller.inboxItemsFor(sessionID).isNotEmpty) {
      throw ProductException(copy.compactionWaitForQueue);
    }
    if (controller.sessionsById[sessionID]?.stagedRevert != null) {
      throw ProductException(copy.compactionStagedRevert);
    }
  }

  if (!context.mounted) return false;
  guard();
  final support = repository is CompactionGateway
      ? await (repository as CompactionGateway).loadCompactionState(sessionID)
      : null;
  if (!context.mounted) return false;
  guard();

  Future<void> send(CompactionOptions? options) async {
    guard();
    final model = controller.modelForSession(sessionID);
    if (model == null && !controller.serverOwnsSessionSelection) {
      throw ProductException(
        copy.chatUiSelectAModelBeforeCompactingThisSession,
      );
    }
    await repository!.compactSession(
      sessionID,
      providerID: model?.providerID ?? '',
      modelID: model?.modelID ?? '',
      options: options,
    );
  }

  if (support == null) {
    return showKitConfirm(
      context,
      title: copy.chatUiCompactConfirmTitle,
      body: copy.chatUiCompactConfirmBody,
      icon: AppIconography.collapse,
      confirmLabel: copy.chatUiCompactConfirmAction,
      confirmKey: confirmKey,
      action: () => send(null),
    );
  }
  return showCompactionOptionsSheet(
    context,
    maxTurns: math.min(
      support.maxRetainTurns,
      CompactionOptions.maxRetainTurns,
    ),
    knownTurns: knownTurns,
    historyComplete: historyComplete,
    confirmKey: confirmKey,
    submit: send,
  );
}

Future<bool> showCompactionOptionsSheet(
  BuildContext context, {
  required int maxTurns,
  required int knownTurns,
  required bool historyComplete,
  required Future<void> Function(CompactionOptions) submit,
  Key? confirmKey,
}) async {
  final result = await showKitFramedSheet<bool>(
    context,
    useSafeArea: true,
    sheetKey: const ValueKey('compaction-options'),
    builder: (_) => _CompactionSheet(
      maxTurns: maxTurns,
      knownTurns: knownTurns,
      historyComplete: historyComplete,
      confirmKey: confirmKey,
      submit: submit,
    ),
  );
  return result == true;
}

class _CompactionSheet extends StatefulWidget {
  const _CompactionSheet({
    required this.maxTurns,
    required this.knownTurns,
    required this.historyComplete,
    required this.confirmKey,
    required this.submit,
  });

  final int maxTurns;
  final int knownTurns;
  final bool historyComplete;
  final Key? confirmKey;
  final Future<void> Function(CompactionOptions) submit;

  @override
  State<_CompactionSheet> createState() => _CompactionSheetState();
}

class _CompactionSheetState extends State<_CompactionSheet> {
  final _turns = TextEditingController(text: '1');
  final _instructions = TextEditingController();
  CompactionOptions? _attempt;
  String? _error;
  bool _sending = false;

  @override
  void dispose() {
    _turns.dispose();
    _instructions.dispose();
    super.dispose();
  }

  int? get _keep => int.tryParse(_turns.text);

  String? _invalid(AppLocalizations copy) {
    final keep = _keep;
    if (keep == null || keep < 0 || keep > widget.maxTurns) {
      return copy.compactionKeepRange(widget.maxTurns);
    }
    if (widget.historyComplete && keep >= widget.knownTurns) {
      return copy.compactionNoEarlierTurns;
    }
    return null;
  }

  Future<void> _submit(AppLocalizations copy) async {
    if (_sending || _invalid(copy) != null) return;
    final keep = _keep!;
    final instructions = _instructions.text.trim();
    final old = _attempt;
    final options =
        old != null &&
            old.retainTurns == keep &&
            old.instructions == instructions
        ? old
        : CompactionOptions(
            retainTurns: keep,
            instructions: instructions,
            requestID: 'msg_${const Uuid().v4()}',
          );
    _attempt = options;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await widget.submit(options);
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (mounted) setState(() => _error = productErrorText(error, l10n: copy));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = AppLocalizations.of(context);
    final space = KitTokens.of(context).space3;
    final invalid = _invalid(copy);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: PopScope(
        canPop: !_sending,
        child: KitSheet(
          title: copy.chatUiCompactConfirmTitle,
          icon: AppIconography.collapse,
          handle: false,
          showClose: !_sending,
          primary: KitAction(
            key: widget.confirmKey ?? const ValueKey('compaction-start'),
            label: copy.chatUiCompactConfirmAction,
            working: _sending,
            disabledReason: invalid,
            onPressed: _sending || invalid != null ? null : () => _submit(copy),
          ),
          secondary: _sending
              ? null
              : KitAction(
                  key: const ValueKey('compaction-cancel'),
                  label: copy.kitConfirmCancel,
                  onPressed: () => Navigator.of(context).pop(false),
                ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              KitText(copy.compactionExactBody),
              SizedBox(height: space),
              Wrap(
                spacing: space,
                runSpacing: space,
                children: [
                  for (final turns in [
                    0,
                    1,
                    2,
                    5,
                  ].where((n) => n <= widget.maxTurns))
                    KitButton.secondary(
                      key: ValueKey('compaction-preset-$turns'),
                      label: copy.compactionKeepPreset(turns),
                      expand: false,
                      onPressed: _sending
                          ? null
                          : () => setState(() {
                              _turns.text = '$turns';
                              _error = null;
                            }),
                    ),
                ],
              ),
              SizedBox(height: space),
              KitField(
                fieldKey: const ValueKey('compaction-keep-turns'),
                label: copy.compactionKeepLabel,
                kind: KitFieldKind.number,
                controller: _turns,
                enabled: !_sending,
                disabledReason: copy.chatUiCompactingConversation,
                error: invalid,
                onChanged: (_) => setState(() => _error = null),
              ),
              SizedBox(height: space),
              KitField(
                fieldKey: const ValueKey('compaction-instructions'),
                label: copy.compactionInstructions,
                hint: copy.compactionInstructionsHint,
                optional: true,
                kind: KitFieldKind.multiline,
                controller: _instructions,
                maxLength: CompactionOptions.maxInstructionsLength,
                maxLines: 5,
                enabled: !_sending,
                disabledReason: copy.chatUiCompactingConversation,
              ),
              if (_error case final error?) ...[
                SizedBox(height: space),
                KitNotice(message: error, tone: AppStatusTone.failure),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
