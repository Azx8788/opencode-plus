part of '../chat_screen.dart';

// The one status line under the top bar: what this conversation says
// about itself, most important first.

extension _ChatStatusLine on _ChatScreenState {
  /// Whether two error texts are the same problem: the same words, or the
  /// same recognised cause (a banner from a session event and the reply's
  /// own error often differ by a prefix or a trailing sentence).
  static bool _sameError(String? a, String b) {
    if (a == null) return false;
    if (a.trim() == b.trim()) return true;
    final cause = classifyAgentError(a);
    return cause != null && cause == classifyAgentError(b);
  }

  KitStatus? _chatStatusLine(
    BuildContext context, {
    required Session? session,
    required String? shareUrl,
    required String? parentID,
    required List<Session> siblings,
    required int siblingIndex,
  }) {
    final forkOrigin = session?.forkedFromID;
    final forkBackup = forkOrigin == null
        ? null
        : _conn.compactionBackups.recordForBackup(
            _conn.profile?.id ?? '',
            widget.sessionID,
          );
    final forkRestored =
        forkBackup?.status == CompactionBackupStatus.rolledBack;
    return _chatStatus([
      // The front door's own Back: the first press says what the second one
      // does (the shell's guard, now that a conversation is where the app
      // opens).
      if (_backExitAt != null)
        _ChatStatus(
          id: 'back-exit',
          message: _chatL10n(context).e7WorkspaceBackExit,
          icon: AppIconography.back,
        ),
      if (widget.watch case final watch?) _watchingStatus(watch),
      if (!_watching) ...[
        if (_sendError case final error?)
          _sendErrorStatus(
            context,
            error: error,
            onDismiss: () => _setChatState(() => _sendError = null),
            onSignIn: switch (agentRunFailureOf(error)) {
              final run? => _agentSignIn(run),
              null => null,
            },
            onChooseModel: _chooseAnotherModel(),
            onTryAgain: () => unawaited((_retrySend ?? _send)()),
            onContinueElsewhere: _conn.isIsolated
                ? null
                : () => unawaited(_continueWithAnotherAgent()),
            accountNeeded: switch (agentRunFailureOf(error)) {
              final run? => _accountNeeded(run),
              null => false,
            },
          ),
        if (_promptError case final promptError?
            when !_messages.any(
              (message) => _sameError(message.info.errorText, promptError),
            ))
          _promptErrorStatus(
            context,
            message: promptError,
            onDismiss: () => _setChatState(() => _promptError = null),
            agentRun: _agentRunForError(promptError),
            onSignIn: switch (_agentRunForError(promptError)) {
              final run? => _agentSignIn(run),
              null => null,
            },
            onChooseModel: _conn.isIsolated
                ? null
                : () => showModelPicker(
                    context,
                    applyScope: _modelApplyScope,
                    sessionID: widget.sessionID,
                  ),
            onResend: _unansweredWords == null
                ? null
                : () => unawaited(_resendUnanswered()),
            suggestion: switch (_suggestedModelFor(promptError)) {
              final model? when _unansweredWords != null => _modelName(model),
              _ => null,
            },
            onUseSuggestion: switch (_suggestedModelFor(promptError)) {
              final model? when _unansweredWords != null => () => unawaited(
                _resendUnanswered(model: model),
              ),
              _ => null,
            },
            previousModel: switch (_previousModel) {
              final model? => presentedModelLabel(
                model.providerID,
                model.modelID,
              ),
              _ => null,
            },
            onSwitchBack: _previousModel == null
                ? null
                : () => unawaited(_switchBackAndResend()),
          ),
        _queuedDraftsStatus(
          context,
          _conn,
          onMove: (source) => unawaited(
            showQueuedPromptMoveSheet(
              context,
              connection: _conn,
              source: source,
              onProblem: (message, {details}) => _showComposerNote(message),
            ),
          ),
        ),
        if (!_conn.isIsolated &&
            _conn.supportsStagedRevert &&
            session?.reverted == true)
          _stagedRevertStatus(
            context,
            onReview: () => unawaited(_reviewStagedRevert()),
          )
        else if (!_conn.isIsolated &&
            _conn.capabilities.sessionRevert &&
            session?.reverted == true)
          _undoneStatus(context, onPutBack: () => unawaited(_restore())),
        if (!_conn.isIsolated && parentID != null)
          _subagentStatus(
            context,
            position: siblingIndex < 0 ? null : siblingIndex + 1,
            total: siblings.isEmpty ? null : siblings.length,
            onParent: _openParentSession,
            onAll: _showSubagents,
            // The one line cannot carry both: this conversation's parent
            // link keeps it, and says that approvals are automatic.
            supporting: _autoApproveStatus(context)?.message,
          ),
        if (!_conn.isIsolated && shareUrl != null)
          _sharedStatus(context, url: shareUrl, onStop: _stopSharing),
        // Before the first send with nothing signed in: why a send cannot
        // work. It outranks the Auto-approve note.
        ?_noModelStatus(context),
        // The copy made just before a compaction stays reachable here, not
        // only inside a summary's own menu. Shown while the primary has a
        // record, whether the compaction is still running, finished or
        // failed: the copy is valid in all three states.
        if (!_conn.isIsolated && !_watching)
          ?_compactionBackupStatus(context),
        // A completed rollback says so even on a phone, where the ordinary
        // fork-origin line lives in the menu.
        if (forkOrigin case final origin?
            when forkRestored && !_conn.isIsolated)
          _forkedFromStatus(context, origin: origin),
        // Replies here come from OpenCode's free model because no provider
        // is signed in: one quiet caption in the status slot (the reply at
        // the bottom never moves), dismissed once per conversation. Above
        // Auto-approve so only one quiet note shows; "No model signed in"
        // and every real status line outrank it.
        if (!_freeModelNoteDismissed &&
            freeModelNoteDue(_conn, widget.sessionID) &&
            _noteShown(_freeModelNoteShown))
          _ChatStatus(
            id: 'free-model',
            icon: AppIconography.speed,
            quiet: true,
            message: _chatL10n(context).chatFreeModelNote,
            action: KitAction(
              key: const ValueKey('chat-free-model-sign-in'),
              label: _chatL10n(context).chatFreeModelAddKey,
              onPressed: () => unawaited(_signInToProvider()),
            ),
            onDismiss: _dismissFreeModelNote,
          ),
        // The one standing line while approvals are automatic: muted, not a
        // warning, and the way out is one tap on it.
        ?_autoApproveStatus(context),
        // Below every real status line: first run's one notification
        // question (and what went wrong turning it on).
        _notifyOfferStatus(context),
        // A model just switched to that cannot take what the history holds:
        // said now, before the next prompt fails at the provider.
        if (_switchCaveats.isNotEmpty) _switchCaveatStatus(context),
        // Quiet and last: a fork says where it came from, never in place of
        // something the conversation needs to say.
        if (!_conn.isIsolated &&
            forkOrigin != null &&
            !forkRestored &&
            KitLayout.windowOf(context) != KitWindow.compact)
          _forkedFromStatus(context, origin: forkOrigin),
      ],
    ]);
  }

  /// "{model} may not take this conversation as it is": the switch already
  /// happened, so the line says what the new model cannot take and offers
  /// the way back, instead of waiting for the provider to refuse a request.
  _ChatStatus? _switchCaveatStatus(BuildContext context) {
    if (_switchCaveats.isEmpty) return null;
    final l10n = _chatL10n(context);
    final selection = _conn.selectionForSession(widget.sessionID);
    final model = selection.model;
    final name = model == null
        ? ''
        : presentedModelLabel(model.providerID, model.modelID);
    final lines = [
      for (final caveat in _switchCaveats)
        switch (caveat.kind) {
          SwitchCaveatKind.images => l10n.chatSwitchCaveatImages(caveat.count),
          SwitchCaveatKind.tools => l10n.chatSwitchCaveatTools(caveat.count),
          SwitchCaveatKind.context => l10n.chatSwitchCaveatContext(
            caveat.tokens,
            caveat.limit,
          ),
        },
    ];
    final previous = _previousModel;
    return _ChatStatus(
      id: 'model-switch-caveat',
      icon: AppIconography.warning,
      tone: AppStatusTone.attention,
      message: l10n.chatSwitchCaveatTitle(name),
      supporting: lines.join(' · '),
      action: previous == null
          ? null
          : KitAction(
              key: const ValueKey('model-switch-caveat-back'),
              label: l10n.chatErrorSwitchBackTo(
                presentedModelLabel(previous.providerID, previous.modelID),
              ),
              onPressed: () => unawaited(_switchBackModel()),
            ),
      onDismiss: () => _setChatState(() => _switchCaveats = const []),
    );
  }

  /// "A copy from before this compaction is saved · Continue from the copy":
  /// the standing way back when a compaction does not suit. Its action is
  /// absent while the conversation runs, with the reason in the supporting
  /// line; the conversation menu carries the same act with a disabled reason.
  _ChatStatus? _compactionBackupStatus(BuildContext context) {
    final profileID = _conn.profile?.id ?? '';
    if (profileID.isEmpty) return null;
    final record = _conn.compactionBackups.latestFor(
      profileID,
      widget.sessionID,
    );
    if (record == null || record.status == CompactionBackupStatus.rolledBack) {
      return null;
    }
    final l10n = _chatL10n(context);
    final busy = _conn.busySessions.contains(widget.sessionID);
    return _ChatStatus(
      id: 'compaction-backup',
      icon: AppIconography.history,
      quiet: true,
      message: l10n.chatCompactionBackupSaved,
      supporting: busy
          ? l10n.chatCompactionBackupBusy
          : record.status == CompactionBackupStatus.failed
          ? l10n.chatCompactionBackupFailedNote
          : null,
      action: busy
          ? null
          : KitAction(
              key: const ValueKey('chat-compaction-backup-resume'),
              label: l10n.chatCompactionBackupResume,
              onPressed: () => unawaited(_resumeCompactionBackup()),
            ),
    );
  }

  /// "Branched from “X” · Open": the copy keeps the server's link to the
  /// conversation it was cut from. Without that conversation loaded here
  /// (another device, or deleted since) the line still says it is a copy,
  /// and offers no door to nowhere.
  _ChatStatus _forkedFromStatus(
    BuildContext context, {
    required String origin,
  }) {
    final l10n = _chatL10n(context);
    final parent = _conn.sessionsById[origin];
    final title = parent == null
        ? null
        : presentedSessionTitleText(parent.title, l10n: l10n);
    final backup = _conn.compactionBackups.recordForBackup(
      _conn.profile?.id ?? '',
      widget.sessionID,
    );
    if (backup?.status == CompactionBackupStatus.rolledBack) {
      return _ChatStatus(
        id: 'fork-origin',
        icon: AppIconography.restore,
        quiet: true,
        message: l10n.chatCompactionBackupRestored,
      );
    }
    final isCompactionBackup = backup != null && backup.primaryID == origin;
    final message = isCompactionBackup
        ? (title == null
              ? l10n.chatCompactionBackupFromUnknown
              : l10n.chatCompactionBackupFrom(title))
        : (title == null
              ? l10n.chatForkedFromUnknown
              : l10n.chatForkedFrom(title));
    return _ChatStatus(
      id: 'fork-origin',
      icon: AppIconography.branch,
      quiet: true,
      message: message,
      action: parent == null
          ? null
          : KitAction(
              key: const ValueKey('chat-fork-origin-open'),
              label: isCompactionBackup
                  ? l10n.chatCompactionBackupOpenCompacted
                  : l10n.chatForkedOpen,
              onPressed: () => unawaited(_openForkOrigin(origin)),
            ),
    );
  }

  /// "Auto-approve is on · Turn off" (owner decision 4): shown only while
  /// the agent works and this conversation approves automatically, in a window
  /// too short for the Auto-approve chip over the composer (the risky-switch
  /// rule). Where the chip shows, it says it, so the line does not. Paused
  /// (disconnected), it says so and offers nothing: nothing is being
  /// approved.
  ///
  /// It says its piece once per conversation (owner, 2026-10-27): it folds
  /// away by itself after a few seconds, or on Dismiss, and stays away; the
  /// chip over the composer (idle) and the + sheet keep the state.
  _ChatStatus? _autoApproveStatus(BuildContext context) {
    if (!_approvalModeOffered(_conn) || !_agentWorking) return null;
    // The chip over the composer stays while the agent works and says it.
    if (!_conn.isIsolated && _bodyHeightSeen >= 480) return null;
    final effective = _conn.autoApprovalFor(widget.sessionID);
    if (!effective.automatic || _autoApproveNoteSaid) return null;
    _noteShown(_autoApproveNoteShown);
    final strings = _chatL10n(context);
    final paused = !_conn.isConnected && !_conn.connectionStarting;
    return _ChatStatus(
      id: 'auto-approve',
      icon: paused ? AppIconography.pause : AppIconography.shield,
      quiet: true,
      onDismiss: _dismissAutoApproveNote,
      message: paused
          ? strings.chatStripAutoApprovePaused
          : strings.chatAutoApproveOn,
      action: paused
          ? null
          : KitAction(
              key: const ValueKey('chat-auto-approve-off'),
              label: strings.chatAutoApproveTurnOff,
              onPressed: () =>
                  unawaited(_chooseApprovalMode(_ApprovalChoice.ask)),
            ),
    );
  }

  /// Starts a standing note's own clock after this frame (never during the
  /// build); true, so it can sit in a collection-if.
  bool _noteShown(VoidCallback start) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) start();
    });
    return true;
  }

  /// "No model signed in · Sign in", quiet, in the status slot; never while a
  /// model answers (the Model row of the + sheet says the same).
  _ChatStatus? _noModelStatus(BuildContext context) {
    if (_conn.isIsolated || !_modelChipWidget().signInNeeded) return null;
    final strings = _chatL10n(context);
    return _ChatStatus(
      id: 'no-model',
      icon: AppIconography.model,
      quiet: true,
      message: strings.chatNoModelSignedIn,
      action: KitAction(
        key: const ValueKey('chat-no-model-sign-in'),
        label: strings.chatNoModelSignIn,
        onPressed: () => unawaited(_signInToProvider()),
      ),
    );
  }
}
