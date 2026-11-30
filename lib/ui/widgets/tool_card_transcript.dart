part of 'tool_card.dart';

extension _TranscriptToolStep on _ToolCardState {
  KitToolRow _transcriptStep({
    required _ToolContract contract,
    required String title,
    required KitToolStatus status,
    required KitStepCommand? command,
    required String? path,
    required KitMarkdown? note,
    required _ToolBody? body,
    required KitStepPreview? preview,
    required Key? rowKey,
  }) {
    final l10n = _chatL10n(context);
    final state = widget.state;
    final shell = command != null;
    final String? place = switch (contract.kind) {
      _ToolKind.read ||
      _ToolKind.edit ||
      _ToolKind.write => _inputPath(state.input) ?? contract.subtitle,
      _ => path ?? contract.subtitle,
    };
    final safePath = shell
        ? _shortCommand(command.command)
        : place == null
        ? null
        : KitRedact.text(place);
    final exitCode = contract.exitCode;
    final outcome = exitCode == null
        ? command?.caption
        : l10n.workExitCode(exitCode);
    final written =
        status == KitToolStatus.done && contract.kind == _ToolKind.write
        ? _rawString(state.input['content'])
        : null;
    final canOpen = shell || note != null || body != null;
    void open() {
      if (command != null) {
        final rerun = state.executed && !state.inFlight
            ? widget.onRerunCommand
            : null;
        unawaited(
          showKitFramedSheet<void>(
            context,
            sheetKey: const ValueKey('kit-tool-detail-sheet'),
            useSafeArea: true,
            builder: (_) =>
                _ShellDetail(command: command, outcome: outcome, rerun: rerun),
          ),
        );
      } else {
        unawaited(
          showKitSheet<void>(
            context,
            title: title,
            subtitle: safePath,
            height: KitSheetHeight.full,
            sheetKey: const ValueKey('kit-tool-detail-sheet'),
            body: (_) => _Stack(children: [?note, ?body]),
          ),
        );
      }
    }

    final diff = status == KitToolStatus.done ? preview : null;
    return KitToolRow(
      rowKey: rowKey,
      title: title,
      path: safePath,
      kind: contract.rowKind,
      status: status,
      duration: state.duration,
      startedAt: status == KitToolStatus.running ? state.startedAt : null,
      added: contract.added ?? _previewCount(diff, KitDiffLineKind.added),
      removed: contract.removed ?? _previewCount(diff, KitDiffLineKind.removed),
      command: command,
      preview: diff,
      onOpen: canOpen ? open : null,
      summaryOnly: true,
      summary: command != null && (outcome != null || command.output.isNotEmpty)
          ? _Stack(
              children: [
                if (outcome != null)
                  KitText(
                    outcome,
                    role: KitTextRole.caption,
                    tone: KitTextTone.secondary,
                  ),
                if (command.output.isNotEmpty)
                  KitToolExcerpt(
                    key: const ValueKey('kit-step-shell-preview'),
                    text: command.output,
                    lines: 8,
                  ),
              ],
            )
          : written == null
          ? null
          : KitToolExcerpt(
              key: const ValueKey('kit-step-written-preview'),
              text: written,
              lines: 10,
            ),
    );
  }

  static String _shortCommand(String command) {
    final words = KitRedact.text(
      command,
    ).replaceAll(RegExp(r'\s+'), ' ').trim();
    final chars = words.characters;
    return chars.length > 40 ? '${chars.take(40)}…' : words;
  }

  static int? _previewCount(KitStepPreview? diff, KitDiffLineKind kind) =>
      diff == null || diff.more
      ? null
      : diff.lines.where((line) => line.kind == kind).length;
}

/// Command and output are separate readings in the same sheet. The viewer
/// virtualises long files and copies the selected text in full.
class _ShellDetail extends StatefulWidget {
  const _ShellDetail({required this.command, this.outcome, this.rerun});

  final KitStepCommand command;
  final String? outcome;
  final ValueChanged<String>? rerun;

  @override
  State<_ShellDetail> createState() => _ShellDetailState();
}

enum _ShellSection { command, output }

class _ShellDetailState extends State<_ShellDetail> {
  late final _command = KitViewerSource(
    KitViewerContent.code(
      KitRedact.text(widget.command.command),
      language: 'bash',
    ),
  );
  late final _output = KitViewerSource(
    KitViewerContent.text(
      KitRedact.text(widget.command.fullOutput ?? widget.command.output),
    ),
  );
  late var _section = widget.command.output.isEmpty
      ? _ShellSection.command
      : _ShellSection.output;
  bool _wrap = false;

  @override
  Widget build(BuildContext context) {
    final tokens = KitTokens.of(context);
    final l10n = _chatL10n(context);
    final isOutput = _section == _ShellSection.output;
    final rerun = widget.rerun;
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * KitLayout.sheetFullHeight,
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                tokens.space3,
                tokens.space2,
                tokens.space3,
                0,
              ),
              child: KitSegmented<_ShellSection>(
                semanticsLabel: l10n.activeContextShell,
                selected: _section,
                onChanged: (section) => setState(() => _section = section),
                segments: [
                  KitSegment(
                    value: _ShellSection.command,
                    label: l10n.chatRunShellLabel,
                    key: const ValueKey('kit-shell-detail-command-tab'),
                  ),
                  KitSegment(
                    value: _ShellSection.output,
                    label: l10n.workOutput,
                    key: const ValueKey('kit-shell-detail-output-tab'),
                  ),
                ],
              ),
            ),
            if (widget.outcome case final outcome?)
              Padding(
                padding: EdgeInsets.only(top: tokens.space1),
                child: KitText(outcome, role: KitTextRole.caption),
              ),
            Expanded(
              child: KitViewer(
                key: ValueKey(_section),
                name: isOutput ? l10n.workOutput : l10n.chatRunShellLabel,
                source: isOutput ? _output : _command,
                onClose: () => Navigator.of(context).pop(),
                wrap: _wrap,
                onWrapChanged: (wrap) => setState(() => _wrap = wrap),
                reader: true,
                more: [
                  if (rerun != null)
                    KitMenuItem(
                      label: l10n.toolCardRunCommandAgain,
                      icon: AppIconography.retry,
                      onSelected: () {
                        Navigator.of(context).pop();
                        rerun(widget.command.command);
                      },
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
