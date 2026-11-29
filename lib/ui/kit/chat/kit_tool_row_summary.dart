part of 'kit_tool_row.dart';

/// The conversation step is an excerpt, not a second reader. Only its title
/// and the separate Copy button are controls; the excerpt never scrolls.
extension _ToolRowSummary on _KitToolRowState {
  Widget _buildSummaryStep(BuildContext context) {
    final tokens = KitTokens.of(context);
    final l10n = lookupAppLocalizations(Localizations.localeOf(context));
    final row = widget;
    final status = row.status;
    final link = row.onOpen;
    final command = row.command;
    final word = KitToolRow.wordFor(context, status);
    final duration = _finished(status)
        ? _durationWords(l10n, row.duration)
        : null;
    final heading = row.path ?? row.detail;
    final title = heading == null ? row.title : '${row.title}: $heading';
    final firstLine = MediaQuery.textScalerOf(context).scale(20);
    final lineHeight = KitStepTimeline.stepLineHeight(context);
    final words = [
      if (status != KitToolStatus.done) word,
      ?duration,
    ].join(' · ');
    final started = row.startedAt;
    Widget trailing(String label, {Key? key}) => KitText(
      label,
      key: key,
      role: KitTextRole.caption,
      tone: KitTextTone.secondary,
      tabular: true,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
    final line = Padding(
      padding: EdgeInsetsDirectional.symmetric(
        vertical: (lineHeight - firstLine) / 2,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: KitText(
                title,
                key: const ValueKey('kit-step-summary-title'),
                role: KitTextRole.secondary,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (words.isNotEmpty || started != null) ...[
              SizedBox(width: tokens.space2),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: constraints.maxWidth * .28,
                ),
                child: started == null
                    ? trailing(words)
                    : KitSince(
                        since: started,
                        ticks: KitSinceTicks.seconds,
                        builder: (context, since) => trailing(
                          KitTurnLive.elapsedText(l10n, since.elapsed),
                          key: const ValueKey('kit-step-counter'),
                        ),
                      ),
              ),
            ],
            if (link != null) ...[
              SizedBox(width: tokens.space1),
              const _ForwardChevron(),
            ],
          ],
        ),
      ),
    );
    final label = _labelOf(l10n, row, word, duration);
    final header = link == null
        ? Semantics(
            key: row.rowKey,
            label: label,
            excludeSemantics: true,
            child: line,
          )
        : Semantics(
            hint: l10n.kitToolOpenDetails,
            child: KitTappable(
              tappableKey: row.rowKey ?? const ValueKey('kit-step-open-detail'),
              onTap: link,
              label: label,
              shape: KitShape.tile,
              surface: KitSurfaceLevel.surface1,
              child: line,
            ),
          );
    final preview = row.preview;
    final content = Column(
      key: const ValueKey('kit-operation-card'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: header),
            if (command != null)
              KitIconButton.copy(
                key: const ValueKey('kit-step-command-copy'),
                size: 20,
                text: () => KitRedact.text(command.command),
                tooltip: command.copyLabel,
              ),
          ],
        ),
        if (row.added != null || row.removed != null)
          Padding(
            padding: EdgeInsets.only(bottom: tokens.space1),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: _Counts(row.added, row.removed),
            ),
          ),
        ?row.summary,
        if (preview != null && link != null)
          KitStepTimeline.previewCard(
            context,
            preview: preview,
            onOpen: link,
            label: heading ?? row.title,
            key: const ValueKey('kit-step-preview'),
          ),
        if (preview != null || row.summary != null)
          SizedBox(height: tokens.space2),
      ],
    );
    return KitStepTimeline.node(
      context,
      boxHeight: lineHeight,
      icon: _glyphFor(row.kind),
      mark: status == KitToolStatus.failed ? _stepMark(status) : null,
      state: switch (status) {
        KitToolStatus.running => KitStepNodeState.running,
        KitToolStatus.background => KitStepNodeState.background,
        KitToolStatus.waitingForYou => KitStepNodeState.waiting,
        KitToolStatus.pending ||
        KitToolStatus.notRun => KitStepNodeState.queued,
        KitToolStatus.done => KitStepNodeState.done,
        KitToolStatus.failed => KitStepNodeState.failed,
        KitToolStatus.stopped => KitStepNodeState.stopped,
        _ => KitStepNodeState.none,
      },
      child: content,
    );
  }
}

/// Short, read-only command output or written text on the card face.
class KitToolExcerpt extends StatelessWidget {
  const KitToolExcerpt({super.key, required this.text, required this.lines});

  final String text;
  final int lines;

  @override
  Widget build(BuildContext context) {
    final tokens = KitTokens.of(context);
    final safe = KitRedact.text(text).trimRight();
    if (safe.isEmpty) return const SizedBox.shrink();
    final words = safe.split('\n').take(lines).join('\n');
    final chars = words.characters;
    final excerpt = chars.length > 1600 ? '${chars.take(1600)}…' : words;
    return KitSurface(
      level: KitSurfaceLevel.ground,
      shape: KitShape.code,
      padding: KitSurfacePadding.none,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: tokens.space2,
          vertical: tokens.space1,
        ),
        child: KitText.mono(excerpt, cut: KitMonoCut.end, maxLines: lines),
      ),
    );
  }
}
