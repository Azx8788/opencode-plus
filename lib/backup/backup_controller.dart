// Drives one backup from the page: read, stage, ask where, stream. Every step
// is visible because a backup that sits on "working" for a minute is a backup
// people cancel.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../builtin/project_export.dart'
    show
        ProjectExportFailure,
        ProjectExportPlatform,
        ProjectExportResult,
        writeExportPlan;
import 'app_backup.dart';
import 'backup_chat_reader.dart';
import 'backup_server_files.dart';
import 'backup_staging.dart';

enum BackupPhase { idle, collecting, staging, picking, writing, done, failed }

/// One backup's state while the page is open. Nothing here runs in the
/// background: closing the page stops it.
class BackupController extends ChangeNotifier {
  BackupController({
    required this.platform,
    required this.readSettings,
    required this.readSecrets,
    required this.readChats,
    required this.stagingDirectory,
    this.readServerFiles,
    this.loadChatChoices,
    this.appVersion,
    this.serverLabel,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final ProjectExportPlatform platform;
  final Future<Map<String, Object?>> Function() readSettings;
  final Future<Map<String, String>> Function() readSecrets;
  final Future<BackupChatRead> Function(
    BackupOptions options,
    DateTime now,
    BackupChatProgress onProgress,
  )
  readChats;
  final Future<Directory> Function() stagingDirectory;

  /// Provider configuration and its key files from the in-app server. Null
  /// when the connected server is not this phone's in-app one: those files are
  /// on the remote host and not this app's to copy.
  final Future<List<ServerFile>> Function()? readServerFiles;
  final Future<BackupChatCatalog> Function()? loadChatChoices;
  final String? appVersion;

  /// Where the conversations came from, for the manifest ("this phone").
  final String? serverLabel;
  final DateTime Function() _now;

  BackupOptions options = const BackupOptions();

  BackupPhase phase = BackupPhase.idle;
  BackupBundle? bundle;
  ProjectExportResult? result;

  /// Conversations read so far, and how many the window selected.
  int chatsDone = 0;
  int chatsTotal = 0;
  int bytesDone = 0;
  int bytesTotal = 0;

  /// Conversations whose messages could not be read.
  int skipped = 0;
  int transcriptOnly = 0;
  List<BackupChatSummary> chatChoices = const [];
  bool chatChoicesLoading = false;
  bool chatChoicesLoaded = false;
  bool chatChoicesTruncated = false;
  String? chatChoicesError;

  /// Set when the chat half was skipped: no server, or nothing to read.
  String? chatNote;

  /// A user-facing reason for an early failure, kept separate from platform
  /// details so the page can explain why nothing was exported.
  String? failureKind;

  Future<void> loadChoices() async {
    final load = loadChatChoices;
    if (load == null || chatChoicesLoading || chatChoicesLoaded) return;
    chatChoicesLoading = true;
    chatChoicesError = null;
    _changed();
    try {
      final catalog = await load();
      chatChoices = catalog.sessions;
      chatChoicesTruncated = catalog.truncated;
      chatChoicesError = catalog.unsupported ? 'unsupported' : catalog.error;
      chatChoicesLoaded = true;
    } on Object {
      chatChoicesError = 'unreadable';
    } finally {
      chatChoicesLoading = false;
      _changed();
    }
  }

  bool _disposed = false;
  bool _stopRequested = false;

  bool get busy =>
      phase == BackupPhase.collecting ||
      phase == BackupPhase.staging ||
      phase == BackupPhase.picking ||
      phase == BackupPhase.writing;

  double get progress {
    if (phase == BackupPhase.collecting && chatsTotal > 0) {
      return chatsDone / chatsTotal;
    }
    if (bytesTotal <= 0) return 0;
    return (bytesDone / bytesTotal).clamp(0, 1).toDouble();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  void setOptions(BackupOptions next) {
    if (busy) return;
    options = next;
    _changed();
  }

  bool chatSelected(BackupChatSummary chat) =>
      sessionSelectedInWindow(chat, options, _now());

  void setChatSelected(BackupChatSummary chat, bool selected) {
    if (busy) return;
    final include = {...options.includeSessionIDs};
    final exclude = {...options.excludeSessionIDs};
    final baseline = sessionSelectedInWindow(
      chat,
      BackupOptions(
        days: options.days,
        customStart: options.customStart,
        customEnd: options.customEnd,
      ),
      _now(),
    );
    if (selected == baseline) {
      include.remove(chat.id);
      exclude.remove(chat.id);
    } else if (selected) {
      exclude.remove(chat.id);
      include.add(chat.id);
    } else {
      include.remove(chat.id);
      exclude.add(chat.id);
    }
    setOptions(
      options.copyWith(includeSessionIDs: include, excludeSessionIDs: exclude),
    );
  }

  /// Runs one backup. Returns when it finished, failed, or the person backed
  /// out of the picker.
  Future<void> export() async {
    if (busy) return;
    final at = _now();
    final chosen = options;
    _stopRequested = false;
    result = null;
    bundle = null;
    skipped = 0;
    chatNote = null;
    failureKind = null;
    bytesDone = 0;
    bytesTotal = 0;
    chatsDone = 0;
    chatsTotal = 0;
    transcriptOnly = 0;
    phase = BackupPhase.collecting;
    _changed();

    var settings = <String, Object?>{};
    try {
      settings = await readSettings();
    } on Object catch (error) {
      failureKind = 'settings';
      _fail(ProjectExportFailure.source, 'settings: $error');
      return;
    }

    var secrets = <String, String>{};
    if (chosen.includeSecrets) {
      try {
        secrets = await readSecrets();
      } on Object catch (error) {
        // Never claim a complete backup when a requested part could not be
        // read. The caller can unlock the device and retry.
        failureKind = 'credentials';
        _fail(ProjectExportFailure.source, 'credentials: ${error.runtimeType}');
        return;
      }
    }

    var serverFiles = <ServerFile>[];
    if (chosen.includeSecrets) {
      final readFiles = readServerFiles;
      if (readFiles != null) {
        try {
          serverFiles = await readFiles();
        } on Object catch (error) {
          // Provider keys live in the server's home, not the keystore. A
          // backup that silently leaves them out would restore providers that
          // cannot answer, so this fails like a locked keystore.
          failureKind = 'server-files';
          _fail(
            ProjectExportFailure.source,
            'server files: ${error.runtimeType}',
          );
          return;
        }
      }
    }

    var chats = <BackupChat>[];
    if (chosen.includeChat) {
      try {
        final read = await readChats(chosen, at, (done, total) {
          chatsDone = done;
          chatsTotal = total;
          _changed();
        });
        skipped = read.skipped;
        transcriptOnly = read.transcriptOnly;
        if (read.unsupported) {
          chatNote = 'unsupported';
        } else if (!read.ok) {
          chatNote = 'unreadable';
        } else if (read.skipped > 0) {
          chatNote = 'partial';
        }
        chats = read.chats;
      } on Object {
        chatNote = 'unreadable';
      }
    }
    if (_stopRequested) {
      _finishStopped();
      return;
    }

    phase = BackupPhase.staging;
    _changed();
    Directory? staging;
    var failure = ProjectExportFailure.source;
    try {
      staging = await stagingDirectory();
      final staged = await writeBackup(
        staging: staging,
        options: chosen,
        settings: settings,
        secrets: secrets,
        chats: chats,
        serverFiles: serverFiles,
        now: at,
        appVersion: appVersion,
        server: serverLabel,
      );
      bundle = staged;
      if (staged.isEmpty) {
        failureKind = 'empty';
        _fail(ProjectExportFailure.source, 'empty backup');
        return;
      }
      if (staged.bytes > maxBackupBytes) {
        failureKind = 'too-large';
        _fail(ProjectExportFailure.source, 'backup exceeds import limit');
        return;
      }
      bytesTotal = staged.bytes;
      final expectedFiles = staged.entries.length;
      final plan = await writeExportPlan(staging, staged.entries);
      if (_stopRequested) {
        _finishStopped();
        return;
      }

      phase = BackupPhase.picking;
      failure = ProjectExportFailure.destination;
      _changed();
      final destination = await platform.pickDestination(
        suggestedBackupName(at, chosen),
      );
      if (destination == null || _stopRequested) {
        _finishStopped();
        return;
      }

      phase = BackupPhase.writing;
      failure = ProjectExportFailure.failed;
      _changed();
      final written = await platform.export(
        destination: destination,
        planPath: plan.path,
        expectedFiles: expectedFiles,
        expectedBytes: bytesTotal,
        onProgress: (bytes) {
          bytesDone = bytes;
          _changed();
        },
      );
      final outcome = written.checked(
        expectedFiles: expectedFiles,
        expectedBytes: bytesTotal,
      );
      result = outcome;
      phase = outcome.ok ? BackupPhase.done : BackupPhase.failed;
      if (outcome.ok) bytesDone = outcome.bytes;
    } on Object catch (error) {
      _fail(failure, '${phase.name}: ${error.runtimeType}');
      return;
    } finally {
      // Includes the plan and any partially written plaintext credentials.
      if (staging != null) await discardBackupStaging(staging);
    }
    _changed();
  }

  Future<void> cancel() async {
    if (!busy) return;
    _stopRequested = true;
    try {
      await platform.cancel();
    } on Object {
      // Nothing to do: the loop checks _stopRequested anyway.
    }
  }

  void _finishStopped() {
    phase = BackupPhase.idle;
    _changed();
  }

  void _fail(ProjectExportFailure failure, String detail) {
    result = ProjectExportResult.failed(failure, detail);
    phase = BackupPhase.failed;
    _changed();
  }

  @override
  void dispose() {
    _disposed = true;
    _stopRequested = true;
    super.dispose();
  }
}
