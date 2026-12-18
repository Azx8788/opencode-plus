// Drives one restore from the page: choose a file, unpack it, say what is in
// it, put back the parts the person kept, and stop.
//
// The unpacked folder lives in the cache and is deleted as soon as the page is
// done with it (or closes), because it holds credentials in plain text.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../builtin/project_export.dart'
    show ProjectExportFailure, ProjectExportResult, ProjectImportPlatform;
import '../domain/models.dart' show Session;
import '../domain/session_import.dart';
import 'app_restore.dart';
import 'backup_server_files.dart';

enum RestorePhase {
  idle,
  picking,
  reading,
  inspecting,
  applying,
  done,
  partial,
  failed,
}

enum RestorePart {
  settings,
  credentials,
  providerFiles,
  conversations,
  general,
}

/// One restore's state while the page is open. Nothing runs in the
/// background: closing the page stops it.
class RestoreController extends ChangeNotifier {
  RestoreController({
    required this.platform,
    required this.stagingDirectory,
    required this.readSettings,
    required this.writeSettings,
    required this.readSecrets,
    required this.writeSecrets,
    required this.restoredChatsDirectory,
    this.serverFiles,
    this.initialDestination,
    this.importSession,
    this.onSessionsImported,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now,
       destination = initialDestination;

  final ProjectImportPlatform platform;
  final Future<Map<String, Object?>> Function() readSettings;
  final Future<void> Function(Map<String, Object?> values) writeSettings;
  final Future<Map<String, String>> Function() readSecrets;
  final Future<void> Function(Map<String, String> values) writeSecrets;
  final Future<Directory> Function() restoredChatsDirectory;

  /// The in-app server's provider files; null when this build has no bridge.
  /// Archived provider files then fail as a reported part instead of being
  /// silently dropped.
  final ServerFileGateway? serverFiles;
  final SessionImportDestination? initialDestination;
  final Future<Session> Function(
    SessionImportDocument document,
    SessionImportDestination destination,
  )?
  importSession;
  final Future<void> Function()? onSessionsImported;

  /// A fresh folder in the cache for one unpacked archive.
  final Future<Directory> Function() stagingDirectory;
  final DateTime Function() _now;

  RestorePhase phase = RestorePhase.idle;

  /// What the chosen file holds, once it has been read.
  BackupArchive? archive;

  /// Why the file could not be read, when it could not.
  BackupReadFailure? readFailure;

  /// Why the unpacking failed (a different kind of wrong).
  ProjectExportFailure? transferFailure;

  /// Technical text for Details only.
  String detail = '';

  /// Bytes unpacked so far, for the progress line.
  int bytesDone = 0;

  /// What to put back. All on, for a file that holds each.
  bool includeSettings = true;
  bool includeSecrets = true;
  bool includeChats = true;
  SessionImportDestination? destination;
  Map<String, Object?> currentSettings = const {};
  Map<String, String> currentSecrets = const {};
  String? settingsReadError;
  String? secretsReadError;
  final Map<String, bool?> settingConflictChoices = {};
  final Map<String, bool?> secretConflictChoices = {};

  /// Provider files on this phone, by server-relative path: what a conflict
  /// is decided against. Empty when the archive carries none.
  Map<String, ServerFile> currentServerFiles = const {};
  String? serverFilesReadError;

  /// Per-file choice: all conflicting provider IDs for a mergeable config,
  /// or the whole file when provider-level merging is not safe.
  final Map<String, bool?> serverFileConflictChoices = {};

  /// What the last restore actually wrote.
  SettingsMerge? settingsResult;
  SecretsMerge? secretsResult;
  int chatsRestored = 0;
  int chatsImported = 0;
  int chatsReadOnly = 0;

  /// What the provider files part did: written, unchanged, and kept local.
  int serverFilesWritten = 0;
  int serverFilesUnchanged = 0;
  int serverFilesKept = 0;

  /// Provider definitions kept local while their config file was still merged.
  int serverProviderConflictsKept = 0;
  final Set<RestorePart> restoredParts = {};
  final Map<RestorePart, String> restoreErrors = {};
  final List<String> restoreWarnings = [];

  /// Archives already on the shelf, newest first.
  List<RestoredArchive> restored = const [];

  Directory? _staging;
  bool _disposed = false;
  bool _extracting = false;
  bool _applying = false;
  bool _cancelRequested = false;

  bool get busy =>
      phase == RestorePhase.picking ||
      phase == RestorePhase.reading ||
      phase == RestorePhase.applying;

  bool get inspecting => phase == RestorePhase.inspecting && archive != null;

  List<String> get settingConflicts => [
    for (final entry
        in archive?.settings.entries ?? const <MapEntry<String, Object?>>[])
      if (currentSettings.containsKey(entry.key) &&
          _restoreValueSupported(entry.value) &&
          !_restoreValueEquals(currentSettings[entry.key], entry.value))
        entry.key,
  ];

  List<String> get secretConflicts => [
    for (final entry
        in archive?.secrets.entries ?? const <MapEntry<String, Object?>>[])
      if (currentSecrets.containsKey(entry.key) &&
          entry.value is String &&
          currentSecrets[entry.key] != entry.value)
        entry.key,
  ];

  /// Files requiring a choice rather than just adding new provider IDs.
  List<String> get serverFileConflicts => [
    for (final file in archive?.serverFiles ?? const <ServerFile>[])
      if (currentServerFiles.containsKey(file.path) &&
          serverFileHasConflict(currentServerFiles[file.path]!, file))
        file.path,
  ];

  /// Whether this file's choice applies only to conflicting provider IDs.
  bool serverFileUsesProviderMerge(String path) {
    final current = currentServerFiles[path];
    if (current == null) return false;
    for (final file in archive?.serverFiles ?? const <ServerFile>[]) {
      if (file.path == path) {
        return mergeServerProviderConfig(current: current, backup: file) !=
            null;
      }
    }
    return false;
  }

  void chooseServerFileConflict(String path, bool useBackup) {
    if (busy) return;
    serverFileConflictChoices[path] = useBackup;
    _changed();
  }

  bool get canRestore =>
      (!includeSettings ||
          (settingsReadError == null &&
              settingConflicts.every(
                (key) => settingConflictChoices[key] != null,
              ))) &&
      (!includeSecrets ||
          ((secretsReadError == null || !(archive?.hasSecrets ?? false)) &&
              secretConflicts.every(
                (key) => secretConflictChoices[key] != null,
              ) &&
              serverFileConflicts.every(
                (path) => serverFileConflictChoices[path] != null,
              )));

  void chooseSettingConflict(String key, bool useBackup) {
    if (busy) return;
    settingConflictChoices[key] = useBackup;
    _changed();
  }

  void chooseSecretConflict(String key, bool useBackup) {
    if (busy) return;
    secretConflictChoices[key] = useBackup;
    _changed();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  /// Reads the shelf so the page can offer it before anything is imported.
  Future<void> refreshRestored() async {
    try {
      final root = await restoredChatsDirectory();
      restored = await listRestoredArchives(root);
    } on Object {
      restored = const [];
    }
    _changed();
  }

  void setIncludeSettings(bool value) {
    if (busy) return;
    includeSettings = value;
    _changed();
  }

  void setIncludeSecrets(bool value) {
    if (busy) return;
    includeSecrets = value;
    _changed();
  }

  void setIncludeChats(bool value) {
    if (busy) return;
    includeChats = value;
    _changed();
  }

  /// Chooses a file, unpacks it and reads what is inside. Ends at
  /// [RestorePhase.inspecting] with the contents, or at [RestorePhase.idle]
  /// when the person backed out of the picker.
  Future<void> choose() async {
    if (busy) return;
    await _discardStaging();
    _cancelRequested = false;
    archive = null;
    readFailure = null;
    transferFailure = null;
    detail = '';
    bytesDone = 0;
    settingsResult = null;
    secretsResult = null;
    chatsRestored = 0;
    chatsImported = 0;
    chatsReadOnly = 0;
    serverFilesWritten = 0;
    serverFilesUnchanged = 0;
    serverFilesKept = 0;
    serverProviderConflictsKept = 0;
    currentServerFiles = const {};
    settingConflictChoices.clear();
    secretConflictChoices.clear();
    serverFileConflictChoices.clear();
    settingsReadError = null;
    secretsReadError = null;
    serverFilesReadError = null;

    phase = RestorePhase.picking;
    _changed();
    final String? uri;
    try {
      uri = await platform.pickSource();
    } on Object catch (error) {
      _failTransfer(ProjectExportFailure.destination, 'picker: $error');
      return;
    }
    if (uri == null) {
      phase = RestorePhase.idle;
      _changed();
      return;
    }
    if (_disposed) return;

    phase = RestorePhase.reading;
    _changed();
    final Directory staging;
    try {
      staging = await stagingDirectory();
      await staging.create(recursive: true);
    } on Object catch (error) {
      _failTransfer(ProjectExportFailure.source, 'staging: $error');
      return;
    }
    _staging = staging;
    if (_disposed) {
      await _discardStaging();
      return;
    }

    final ProjectExportResult unpacked;
    _extracting = true;
    try {
      unpacked = await platform.extract(
        uri: uri,
        directory: staging.path,
        onProgress: (bytes) {
          bytesDone = bytes;
          _changed();
        },
      );
    } on Object catch (error) {
      _extracting = false;
      await _discardStaging();
      if (_cancelRequested) {
        phase = RestorePhase.idle;
        _changed();
        return;
      }
      _failTransfer(ProjectExportFailure.source, 'extract: $error');
      return;
    }
    _extracting = false;
    if (_disposed || _cancelRequested) {
      await _discardStaging();
      phase = RestorePhase.idle;
      _changed();
      return;
    }
    if (!unpacked.ok) {
      await _discardStaging();
      if (unpacked.failure == ProjectExportFailure.cancelled) {
        phase = RestorePhase.idle;
        _changed();
        return;
      }
      _failTransfer(
        unpacked.failure ?? ProjectExportFailure.failed,
        unpacked.detail,
      );
      return;
    }

    try {
      archive = await readBackupArchive(staging);
    } on BackupFormatException catch (error) {
      await _discardStaging();
      readFailure = error.failure;
      detail = error.detail;
      phase = RestorePhase.failed;
      _changed();
      return;
    } on Object catch (error) {
      await _discardStaging();
      _failTransfer(ProjectExportFailure.source, 'read: $error');
      return;
    }
    if (_disposed) {
      await _discardStaging();
      return;
    }

    // Only offer what the file actually holds.
    final read = archive!;
    try {
      currentSettings = await readSettings();
    } on Object catch (error) {
      settingsReadError = error.runtimeType.toString();
      currentSettings = const {};
    }
    try {
      currentSecrets = await readSecrets();
    } on Object catch (error) {
      secretsReadError = error.runtimeType.toString();
      currentSecrets = const {};
    }
    for (final key in settingConflicts) {
      settingConflictChoices[key] = false;
    }
    for (final key in secretConflicts) {
      secretConflictChoices[key] = false;
    }
    if (read.hasServerFiles) {
      final gateway = serverFiles;
      if (gateway == null) {
        serverFilesReadError = 'unsupported';
      } else {
        try {
          if (await gateway.available) {
            currentServerFiles = {
              for (final file in await gateway.read()) file.path: file,
            };
          } else {
            serverFilesReadError = 'unavailable';
          }
        } on Object catch (error) {
          serverFilesReadError = error.runtimeType.toString();
        }
      }
      for (final path in serverFileConflicts) {
        serverFileConflictChoices[path] = false;
      }
    }
    if (_disposed) {
      await _discardStaging();
      return;
    }
    includeSettings = read.hasSettings;
    includeSecrets = read.hasSecrets || read.hasServerFiles;
    includeChats = read.hasChats;
    phase = RestorePhase.inspecting;
    _changed();
  }

  /// Puts the chosen parts back. Settings and credentials go where they came
  /// from; conversations go onto this app's read-only shelf.
  Future<void> restore() async {
    final read = archive;
    final staging = _staging;
    if (busy || read == null || staging == null || !canRestore) return;
    phase = RestorePhase.applying;
    detail = '';
    restoredParts.clear();
    restoreErrors.clear();
    restoreWarnings.clear();
    chatsImported = 0;
    chatsReadOnly = 0;
    chatsRestored = 0;
    serverFilesWritten = 0;
    serverFilesUnchanged = 0;
    serverFilesKept = 0;
    serverProviderConflictsKept = 0;
    _applying = true;
    _changed();
    try {
      if (includeSettings && read.hasSettings) {
        await _applyPart(RestorePart.settings, () async {
          final current = await readSettings();
          final incoming = _applyConflictChoices(
            current,
            read.settings,
            settingConflictChoices,
          );
          final merge = mergeSettings(current: current, incoming: incoming);
          settingsResult = merge;
          if (merge.skipped > 0) {
            restoreErrors[RestorePart.settings] = 'unsupported values skipped';
          }
          if (merge.write.isNotEmpty) {
            await writeSettings(merge.write);
            final persisted = await readSettings();
            if (!_containsValues(persisted, merge.write)) {
              throw StateError('Settings write verification failed');
            }
          }
        });
      }
      if (includeSecrets && read.hasSecrets) {
        await _applyPart(RestorePart.credentials, () async {
          final current = await readSecrets();
          final incoming = _applyConflictChoices(
            Map<String, Object?>.from(current),
            read.secrets,
            secretConflictChoices,
          );
          final merge = mergeSecrets(current: current, incoming: incoming);
          secretsResult = merge;
          if (merge.skipped > 0) {
            restoreErrors[RestorePart.credentials] =
                'unsupported values skipped';
          }
          if (merge.write.isNotEmpty) {
            await writeSecrets(merge.write);
            final persisted = await readSecrets();
            if (!_containsValues(persisted, merge.write)) {
              throw StateError('Credential write verification failed');
            }
          }
        });
      }
      if (includeSecrets && read.hasServerFiles) {
        await _applyPart(
          RestorePart.providerFiles,
          () => _applyServerFiles(read),
        );
      }
      if (includeChats && read.hasChats) {
        await _applyPart(
          RestorePart.conversations,
          () => _restoreConversationChats(read, staging),
        );
      }
    } on Object catch (error) {
      restoreErrors[RestorePart.general] = error.runtimeType.toString();
    } finally {
      // A closing page must not delete the source while an apply is in flight.
      _applying = false;
      await _discardStaging();
      await refreshRestored();
      phase = restoreErrors.isEmpty
          ? RestorePhase.done
          : restoredParts.isEmpty
          ? RestorePhase.failed
          : RestorePhase.partial;
      _changed();
    }
  }

  Future<void> _restoreConversationChats(
    BackupArchive read,
    Directory staging,
  ) async {
    final fallback = <RestoredChat>[];
    final importCandidates =
        <({RestoredChat chat, SessionImportDocument document})>[];
    final target = destination;
    var importerUnavailable = importSession == null || target == null;
    for (final chat in read.chats) {
      if (!chat.importable) {
        fallback.add(chat);
        continue;
      }
      try {
        final document = await SessionImportDocument.read(
          File('${staging.path}/chat/${chat.file}').openRead(),
        );
        if (document.id != chat.id) {
          throw const SessionImportInvalid();
        }
        importCandidates.add((chat: chat, document: document));
      } on Object {
        fallback.add(chat);
        restoreErrors[RestorePart.conversations] = 'invalid session document';
        restoreWarnings.add('session-import-invalid');
      }
    }
    for (final candidate in _parentFirst(importCandidates)) {
      final chat = candidate.chat;
      if (importerUnavailable) {
        fallback.add(chat);
        continue;
      }
      try {
        final session = await importSession!(candidate.document, target!);
        if (session.id != chat.id ||
            session.directory != target.directory ||
            session.workspaceID != target.workspaceID) {
          throw StateError('Imported session does not match destination');
        }
        chatsImported++;
      } on SessionImportUnsupported {
        importerUnavailable = true;
        fallback.add(chat);
        restoreWarnings.add('session-import-unsupported');
      } on Object catch (error) {
        fallback.add(chat);
        restoreErrors[RestorePart.conversations] = error.runtimeType.toString();
        restoreWarnings.add('session-import-failed');
      }
    }
    if (importerUnavailable) {
      restoreWarnings.add(
        target == null ? 'session-destination-missing' : 'read-only-fallback',
      );
    }
    if (fallback.isNotEmpty) {
      final root = await restoredChatsDirectory();
      await root.create(recursive: true);
      chatsReadOnly = await restoreChats(
        root: root,
        archive: read,
        source: staging,
        chats: fallback,
        now: _now(),
      );
      if (chatsReadOnly != fallback.length) {
        throw StateError('Read-only conversation count verification failed');
      }
    }
    chatsRestored = chatsImported + chatsReadOnly;
    if (chatsImported > 0) {
      try {
        await onSessionsImported?.call();
      } on Object {
        restoreWarnings.add('session-list-refresh-failed');
      }
    }
    if (chatsRestored > 0) restoredParts.add(RestorePart.conversations);
  }

  List<({RestoredChat chat, SessionImportDocument document})> _parentFirst(
    List<({RestoredChat chat, SessionImportDocument document})> candidates,
  ) {
    final remaining = [...candidates];
    final ids = {for (final candidate in remaining) candidate.document.id};
    final ordered = <({RestoredChat chat, SessionImportDocument document})>[];
    final emitted = <String>{};
    while (remaining.isNotEmpty) {
      final index = remaining.indexWhere((candidate) {
        final parent = candidate.document.parentID;
        return parent == null ||
            !ids.contains(parent) ||
            emitted.contains(parent);
      });
      // A cycle or malformed parent graph should not block the rest. Let the
      // server reject the affected session and preserve it as a transcript.
      final next = remaining.removeAt(index < 0 ? 0 : index);
      ordered.add(next);
      emitted.add(next.document.id);
    }
    return ordered;
  }

  Future<void> _applyPart(
    RestorePart part,
    Future<void> Function() action,
  ) async {
    try {
      await action();
      restoredParts.add(part);
    } on Object catch (error) {
      restoreErrors[part] = error.runtimeType.toString();
    }
    _changed();
  }

  Map<String, Object?> _applyConflictChoices(
    Map<String, Object?> current,
    Map<String, Object?> incoming,
    Map<String, bool?> choices,
  ) {
    final selected = <String, Object?>{};
    for (final entry in incoming.entries) {
      if (_restoreValueSupported(entry.value) &&
          current.containsKey(entry.key) &&
          !_restoreValueEquals(current[entry.key], entry.value)) {
        final useBackup = choices[entry.key];
        if (useBackup == null) {
          throw StateError('Unresolved restore conflict');
        }
        if (!useBackup) continue;
      }
      selected[entry.key] = entry.value;
    }
    return selected;
  }

  /// Puts the provider files back into the in-app server, keeping a file the
  /// person chose to keep, and reading every written file back to prove it
  /// landed. A missing bridge fails this part instead of pretending.
  Future<void> _applyServerFiles(BackupArchive read) async {
    final gateway = serverFiles;
    if (gateway == null || !await gateway.available) {
      throw const ServerFilesUnavailable();
    }
    final current = await gateway.read(
      read.serverFiles.map((file) => file.path),
    );
    final currentByPath = {for (final file in current) file.path: file};
    final write = <ServerFile>[];
    for (final file in read.serverFiles) {
      final existing = currentByPath[file.path];
      if (existing != null && existing.sameAs(file)) {
        serverFilesUnchanged++;
        continue;
      }
      if (existing != null) {
        final providerMerge = mergeServerProviderConfig(
          current: existing,
          backup: file,
          useBackupForConflicts: serverFileConflictChoices[file.path] ?? false,
        );
        if (providerMerge != null) {
          if (providerMerge.conflicts > 0 &&
              serverFileConflictChoices[file.path] == null) {
            throw StateError('Unresolved provider definition conflict');
          }
          if (providerMerge.keptConflicts > 0) {
            serverProviderConflictsKept += providerMerge.keptConflicts;
          }
          if (!providerMerge.changed) {
            serverFilesUnchanged++;
            continue;
          }
          write.add(ServerFile(path: file.path, bytes: providerMerge.bytes));
          continue;
        }
      }
      if (existing != null) {
        final useBackup = serverFileConflictChoices[file.path];
        if (useBackup == null) {
          throw StateError('Unresolved provider file conflict');
        }
        if (!useBackup) {
          serverFilesKept++;
          continue;
        }
      }
      write.add(file);
    }
    if (write.isEmpty) return;
    // A config can activate providers that reference these files. Put keys in
    // place first, and publish the config last so a mid-write failure cannot
    // leave newly active providers pointing at missing keys.
    write.sort((a, b) {
      final aIsConfig = serverProviderConfigPaths.contains(a.path);
      final bIsConfig = serverProviderConfigPaths.contains(b.path);
      if (aIsConfig != bIsConfig) return aIsConfig ? 1 : -1;
      return a.path.compareTo(b.path);
    });
    await gateway.write(write);
    final persisted = {
      for (final file in await gateway.read(write.map((file) => file.path)))
        file.path: file,
    };
    for (final file in write) {
      final saved = persisted[file.path];
      if (saved == null || !saved.sameAs(file)) {
        throw StateError('Provider file write verification failed');
      }
    }
    serverFilesWritten = write.length;
  }

  Future<void> cancel() async {
    // Applying settings/credentials is not safely interruptible. The page
    // offers Stop only while the native ZIP reader is working.
    if (phase != RestorePhase.reading) return;
    _cancelRequested = true;
    try {
      await platform.cancel();
    } on Object {
      // The worker checks its own flag; nothing else to do.
    }
  }

  /// Forgets the inspected file without putting anything back.
  Future<void> discard() async {
    if (busy) return;
    await _discardStaging();
    archive = null;
    readFailure = null;
    transferFailure = null;
    detail = '';
    settingConflictChoices.clear();
    secretConflictChoices.clear();
    serverFileConflictChoices.clear();
    currentServerFiles = const {};
    serverFilesReadError = null;
    restoreWarnings.clear();
    phase = RestorePhase.idle;
    _changed();
  }

  void _failTransfer(ProjectExportFailure failure, String text) {
    transferFailure = failure;
    detail = text;
    phase = RestorePhase.failed;
    _changed();
  }

  Future<void> _discardStaging() async {
    final staging = _staging;
    _staging = null;
    if (staging == null) return;
    try {
      if (staging.existsSync()) await staging.delete(recursive: true);
    } on Object {
      // The cache is the system's to clear; a leftover costs room, not data.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    if (_extracting) {
      _cancelRequested = true;
      unawaited(_cancelQuietly(platform));
    }
    if (_extracting || _applying) {
      super.dispose();
      return;
    }
    final staging = _staging;
    _staging = null;
    try {
      if (staging != null && staging.existsSync()) {
        staging.deleteSync(recursive: true);
      }
    } on Object {
      // See above.
    }
    super.dispose();
  }
}

Future<void> _cancelQuietly(ProjectImportPlatform platform) async {
  try {
    await platform.cancel();
  } on Object {
    // The active extraction cleans its staging directory when it returns.
  }
}

bool _containsValues(
  Map<String, Object?> actual,
  Map<String, Object?> expected,
) {
  for (final entry in expected.entries) {
    if (!actual.containsKey(entry.key) ||
        !_restoreValueEquals(actual[entry.key], entry.value)) {
      return false;
    }
  }
  return true;
}

bool _restoreValueEquals(Object? actual, Object? expected) {
  if (actual is List && expected is List) {
    if (actual.length != expected.length) return false;
    for (var index = 0; index < actual.length; index++) {
      if (actual[index] != expected[index]) return false;
    }
    return true;
  }
  return actual == expected;
}

bool _restoreValueSupported(Object? value) =>
    value is String ||
    value is num ||
    value is bool ||
    (value is List && value.every((item) => item is String));
