part of '../gateway_operations.dart';

mixin _Api2SessionOps on _Api2Core {
  // ---------------- Session operations ----------------

  @override
  Future<Session> getSessionDetails(String id) => _guard(
    'Could not load the session',
    () async => mapApi2Session(await client.session(id)),
  );

  @override
  Future<List<Session>> listSessionChildren(String id) =>
      _guard('Could not load subagent sessions', () async {
        final page = await client.sessions(parentID: id, limit: 200);
        return page.data.map(mapApi2Session).toList();
      });

  @override
  Future<String?> shareSession(String id) => Future.error(
    const ProductException('Session sharing is unavailable on this server'),
  );

  @override
  Future<void> unshareSession(String id) => Future.error(
    const ProductException('Session sharing is unavailable on this server'),
  );

  @override
  Future<void> archiveSession(String id) => Future.error(
    const ProductException('Session archiving is unavailable on this server'),
  );

  @override
  Future<String> forkSession(String id, {String? messageID}) =>
      _guard('Could not fork the session', () async {
        // Lossy: v1 forked "at" a message. The v2 boundary union offers
        // {type: "before", messageID} (exclusive) or {type: "through"}
        // (everything); an anchored fork therefore excludes the anchor
        // message itself.
        final json = await _transport.postJson(
          '/session/$id/fork',
          body: {
            'boundary': messageID != null && messageID.isNotEmpty
                ? {'type': 'before', 'messageID': messageID}
                : {'type': 'through'},
          },
        );
        final forked = Api2Session.fromJson(_dataMap(json));
        if (forked == null) {
          throw const ProductException('OpenCode returned no forked session');
        }
        // Give the copy a plain name (best effort; see the v1 client).
        try {
          final original = await client.session(id);
          final title = forkedSessionTitle(original.title);
          if (title != null) await client.renameSession(forked.id, title);
        } on Object {
          // Leave the server's title; the display layer hides its stamp.
        }
        return forked.id;
      });

  @override
  Future<void> revertSession(String id, String messageID) async {
    await stageSessionRevert(id, messageID, applyFiles: true);
  }

  @override
  Future<void> restoreSession(String id) => clearSessionRevert(id);

  @override
  Future<void> viewSession(String sessionID, int idle) =>
      _guard('Could not synchronize read state', () async {
        await _transport.postJson(
          '/session/${Uri.encodeComponent(sessionID)}/view',
          query: _loc(),
          body: {'idle': idle},
        );
      });

  @override
  Future<String?> sessionRevertPrompt(String sessionID, String messageID) =>
      _guard('Could not load the prompt', () async {
        final message = await client.message(sessionID, messageID);
        if (message.id != messageID || message is! Api2UserMessage) return null;
        return message.text.isNotEmpty
            ? message.text
            : message.files
                  .map((file) => file.name ?? '')
                  .where((name) => name.isNotEmpty)
                  .join(', ');
      });

  @override
  Future<SessionRevert> stageSessionRevert(
    String sessionID,
    String messageID, {
    required bool applyFiles,
  }) => _guard('Could not stage the revert', () async {
    final json = await _transport.postJson(
      '/session/${Uri.encodeComponent(sessionID)}/revert/stage',
      body: {'messageID': messageID, 'files': applyFiles},
    );
    final revert = Api2SessionRevert.fromJson(_dataMap(json));
    if (revert == null) {
      throw const ProductException('OpenCode returned no staged boundary.');
    }
    return mapApi2Revert(revert);
  });

  @override
  Future<void> clearSessionRevert(String sessionID) => _guard(
    'Could not clear the staged revert',
    () => _transport.postJson(
      '/session/${Uri.encodeComponent(sessionID)}/revert/clear',
    ),
  );

  @override
  Future<void> commitSessionRevert(String sessionID) => _guard(
    'Could not commit the staged revert',
    () => _transport.postJson(
      '/session/${Uri.encodeComponent(sessionID)}/revert/commit',
    ),
  );

  @override
  Future<void> compactSession(
    String id, {
    required String providerID,
    required String modelID,
    CompactionOptions? options,
  }) => _guard('Could not compact the session', () async {
    final sessionPath = '/session/${Uri.encodeComponent(id)}';
    final location = _loc();
    if (options == null) {
      await _transport.postJson(
        '$sessionPath/compact',
        body: const {},
        query: location,
      );
      return;
    }
    final instructions = options.instructions.trim();
    if (options.retainTurns < 0 ||
        options.retainTurns > CompactionOptions.maxRetainTurns ||
        instructions.length > CompactionOptions.maxInstructionsLength ||
        !options.requestID.startsWith('msg_')) {
      throw const ProductException('Invalid compaction options');
    }
    final support = await _readCompactionState(id, location);
    if (support == null || options.retainTurns > support.maxRetainTurns) {
      throw const ProductException(
        'This server does not support these compaction options',
      );
    }
    if (location['location[directory]'] != client.directory ||
        location['location[workspace]'] != client.workspace) {
      throw const ProductException('The session location changed');
    }
    final Map<String, dynamic> data;
    try {
      data = _dataMap(
        await _transport.postJson(
          '$sessionPath/compaction',
          query: location,
          body: {
            'id': options.requestID,
            if (instructions.isNotEmpty) 'instructions': instructions,
            'retain': {'mode': 'turn', 'turns': options.retainTurns},
          },
        ),
      );
    } on Api2Error catch (error) {
      final failure = switch ((error.tag, error.body?['kind'])) {
        ('InvalidRequestError', 'nothing_to_compact') =>
          CompactionStartFailure.noEarlierTurns,
        ('InvalidRequestError', 'staged_revert') =>
          CompactionStartFailure.stagedRevert,
        ('SessionBusyError', _) => CompactionStartFailure.busy,
        ('ConflictError', _) => CompactionStartFailure.conflict,
        _ when _noCompactionRoute(error) => CompactionStartFailure.unsupported,
        _ => null,
      };
      if (failure == null) rethrow;
      throw CompactionStartException(failure, cause: error);
    }
    final payload = data['payload'];
    final retain = payload is Map ? payload['retain'] : null;
    if (data['id'] != options.requestID ||
        data['type'] != 'compaction' ||
        data['sessionID'] != id ||
        retain is! Map ||
        retain['mode'] != 'turn' ||
        retain['turns'] != options.retainTurns ||
        (payload['instructions'] ?? '') != instructions) {
      throw const ProductException(
        'Could not verify that the server accepted the compaction options',
      );
    }
  });

  @override
  Future<CompactionState?> loadCompactionState(String sessionID) => _guard(
    'Could not check compaction support',
    () => _readCompactionState(sessionID, _loc()),
  );

  static bool _noCompactionRoute(Api2Error error) =>
      error.statusCode == 405 ||
      error.statusCode == 501 ||
      (error.statusCode == 404 && (error.tag ?? '').isEmpty);

  Future<CompactionState?> _readCompactionState(
    String sessionID,
    Map<String, dynamic> location,
  ) async {
    try {
      final body = _dataMap(
        await _transport.getJson(
          '/session/${Uri.encodeComponent(sessionID)}/compaction',
          query: location,
        ),
      );
      final max = body['maxRetainTurns'];
      final id = body['compactionID'];
      if (body['version'] != CompactionState.protocolVersion ||
          max is! int ||
          max < 1 ||
          (id != null && (id is! String || id.isEmpty))) {
        throw const ProductException(
          'Could not verify the server compaction protocol',
        );
      }
      return CompactionState(maxRetainTurns: max, compactionID: id as String?);
    } on Api2Error catch (error) {
      if (_noCompactionRoute(error)) return null;
      rethrow;
    }
  }

  @override
  Future<void> revertCompaction(String sessionID, String compactionID) async {
    if (sessionID.isEmpty || compactionID.isEmpty) {
      throw const CompactionRevertException(CompactionRevertFailure.stale);
    }
    try {
      final location = _loc();
      final state = await _readCompactionState(sessionID, location);
      if (state == null) {
        throw const CompactionRevertException(
          CompactionRevertFailure.unsupported,
        );
      }
      if (state.compactionID != compactionID ||
          location['location[directory]'] != client.directory ||
          location['location[workspace]'] != client.workspace) {
        throw const CompactionRevertException(CompactionRevertFailure.stale);
      }
      await _transport.postJson(
        '/session/${Uri.encodeComponent(sessionID)}/compaction/'
        '${Uri.encodeComponent(compactionID)}/revert',
        body: const {},
        query: location,
      );
      final after = await _readCompactionState(sessionID, location);
      if (after == null || after.compactionID == compactionID) {
        throw const CompactionRevertException(CompactionRevertFailure.failed);
      }
    } on Api2Error catch (error) {
      if (_noCompactionRoute(error)) {
        throw CompactionRevertException(
          CompactionRevertFailure.unsupported,
          cause: error,
        );
      }
      if (error.statusCode == 409) {
        throw CompactionRevertException(
          CompactionRevertFailure.busy,
          cause: error,
        );
      }
      if (error.statusCode == 404) {
        throw CompactionRevertException(
          CompactionRevertFailure.stale,
          cause: error,
        );
      }
      throw CompactionRevertException(
        CompactionRevertFailure.failed,
        cause: error,
      );
    } on ProductException catch (error) {
      throw CompactionRevertException(
        CompactionRevertFailure.failed,
        cause: error,
      );
    }
  }

  @override
  Future<void> addSessionLocationReminder(String sessionID, String directory) =>
      _guard('Could not update the session location context', () async {
        await _transport.postJson(
          '/session/$sessionID/synthetic',
          body: {
            'text':
                '<system-reminder>The user has changed the current working '
                'directory to "$directory". This is still the same project '
                'but at a possibly new location; take this into account when '
                'working with any files from now on.</system-reminder>',
            'resume': false,
          },
        );
      });

  // ---------------- Requests (questions & saved permissions) ----------------

  @override
  Future<List<PendingQuestion>> listQuestions() async =>
      // Questions were replaced by forms (capability legacyQuestionRequests:
      // false); the forms UI wires in a later slice.
      const [];

  @override
  Future<void> answerQuestion(String id, List<List<String>> answers) =>
      Future.error(
        const ProductException(
          'Question dialogs are unavailable on this server',
        ),
      );

  @override
  Future<void> rejectQuestion(String id) => Future.error(
    const ProductException('Question dialogs are unavailable on this server'),
  );

  @override
  Future<List<SavedPermission>> listSavedPermissions() =>
      _guard('Could not load always allowed actions', () async {
        final project = await loadCurrentProject();
        final projectID = project?.id ?? '';
        final json = await _transport.getJson(
          '/permission/saved',
          query: {'projectID': ?(projectID.isEmpty ? null : projectID)},
        );
        return [
          for (final item in _dataMaps(json))
            if ((item['id'] ?? '').toString().isNotEmpty)
              SavedPermission(
                id: item['id'].toString(),
                projectID: (item['projectID'] ?? '').toString(),
                action: (item['action'] ?? '').toString(),
                resource: (item['resource'] ?? '').toString(),
              ),
        ];
      });

  @override
  Future<void> removeSavedPermission(String id) =>
      _guard('Could not revoke the always allowed action', () async {
        if (id.trim().isEmpty) {
          throw const ProductException('Saved permission ID is missing');
        }
        await _transport.deleteJson(
          '/permission/saved/${Uri.encodeComponent(id)}',
        );
      });
}
