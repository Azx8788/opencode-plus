import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'server_gateway.dart';

/// What happened to the copy a compaction was guarded by.
enum CompactionBackupStatus {
  /// The copy is saved and the compaction has not been admitted yet.
  prepared,

  /// The server accepted the compaction request.
  submitted,

  /// The compaction request failed. The copy is still a valid restore point.
  failed,
}

/// One "copy before compacting" record, kept on this device.
///
/// The server owns the forked session itself; this record only remembers why
/// it was made, so the app can offer "continue from the copy" without
/// guessing that any fork of this conversation was a compaction backup.
class CompactionBackup {
  const CompactionBackup({
    required this.primaryID,
    required this.backupID,
    required this.boundaryMessageID,
    required this.createdAt,
    this.requestID,
    this.retainTurns,
    this.instructions = '',
    this.status = CompactionBackupStatus.prepared,
  });

  final String primaryID;
  final String backupID;

  /// The primary conversation's newest message when the copy was cut. The
  /// server reports the same id on the fork, so a restore can prove the copy
  /// is the one this record names.
  final String boundaryMessageID;

  final int createdAt;

  /// The exact-compaction admission id, when the server supports it.
  final String? requestID;

  /// What the person asked the compaction to keep, for the record only.
  final int? retainTurns;
  final String instructions;

  final CompactionBackupStatus status;

  CompactionBackup copyWith({CompactionBackupStatus? status}) =>
      CompactionBackup(
        primaryID: primaryID,
        backupID: backupID,
        boundaryMessageID: boundaryMessageID,
        createdAt: createdAt,
        requestID: requestID,
        retainTurns: retainTurns,
        instructions: instructions,
        status: status ?? this.status,
      );

  Map<String, Object?> toJson() => {
    'primaryID': primaryID,
    'backupID': backupID,
    'boundaryMessageID': boundaryMessageID,
    'createdAt': createdAt,
    if (requestID != null) 'requestID': requestID,
    if (retainTurns != null) 'retainTurns': retainTurns,
    if (instructions.isNotEmpty) 'instructions': instructions,
    'status': status.name,
  };

  static CompactionBackup? fromJson(dynamic value) {
    if (value is! Map) return null;
    final primaryID = _text(value['primaryID']);
    final backupID = _text(value['backupID']);
    final boundaryMessageID = _text(value['boundaryMessageID']);
    final createdAt = value['createdAt'];
    if (primaryID == null ||
        backupID == null ||
        boundaryMessageID == null ||
        createdAt is! num ||
        createdAt <= 0) {
      return null;
    }
    final retain = value['retainTurns'];
    final status = switch (_text(value['status'])) {
      'submitted' => CompactionBackupStatus.submitted,
      'failed' => CompactionBackupStatus.failed,
      _ => CompactionBackupStatus.prepared,
    };
    return CompactionBackup(
      primaryID: primaryID,
      backupID: backupID,
      boundaryMessageID: boundaryMessageID,
      createdAt: createdAt.toInt(),
      requestID: _text(value['requestID']),
      retainTurns: retain is num && retain >= 0 ? retain.toInt() : null,
      instructions: value['instructions']?.toString() ?? '',
      status: status,
    );
  }

  static String? _text(dynamic value) {
    final text = value?.toString().trim();
    return text == null || text.isEmpty ? null : text;
  }
}

/// Device-local, per-profile records of copies made before compacting.
///
/// The list is tiny and must be readable synchronously while the chat page
/// builds (the status line decides whether to offer the copy). Writes are
/// serialized so two compactions on different conversations cannot lose one
/// another's record.
class CompactionBackupStore {
  CompactionBackupStore(this._preferences);

  final SharedPreferences _preferences;
  final _cache = <String, List<CompactionBackup>>{};
  final _writes = <String, Future<void>>{};

  static const _keyPrefix = 'oc.compactionBackups.v1.';
  static const _maxPerPrimary = 10;
  static const _maxRecords = 100;

  List<CompactionBackup> records(String profileID) {
    if (profileID.isEmpty) return const [];
    return _load(profileID);
  }

  /// The newest copy saved for [primaryID], or null.
  CompactionBackup? latestFor(String profileID, String primaryID) {
    for (final record in records(profileID)) {
      if (record.primaryID == primaryID) return record;
    }
    return null;
  }

  /// The record that says [backupID] is a copy of which conversation.
  CompactionBackup? recordForBackup(String profileID, String backupID) {
    for (final record in records(profileID)) {
      if (record.backupID == backupID) return record;
    }
    return null;
  }

  Future<void> save(String profileID, CompactionBackup record) {
    if (profileID.isEmpty) {
      return Future<void>.error(
        StateError('No profile to save the copy under'),
      );
    }
    return _write(profileID, (records) {
      final next = [
        record,
        ...records.where((existing) => existing.backupID != record.backupID),
      ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      final perPrimary = <String, int>{};
      final kept = <CompactionBackup>[];
      for (final item in next) {
        final count = perPrimary[item.primaryID] ?? 0;
        if (count >= _maxPerPrimary || kept.length >= _maxRecords) continue;
        perPrimary[item.primaryID] = count + 1;
        kept.add(item);
      }
      return kept;
    });
  }

  Future<void> markSubmitted(String profileID, String backupID) =>
      _setStatus(profileID, backupID, CompactionBackupStatus.submitted);

  Future<void> markFailed(String profileID, String backupID) =>
      _setStatus(profileID, backupID, CompactionBackupStatus.failed);

  /// Waits for a profile's queued record writes before its data is swept.
  Future<void> drain(String profileID) =>
      _writes[profileID] ?? Future<void>.value();

  Future<void> _setStatus(
    String profileID,
    String backupID,
    CompactionBackupStatus status,
  ) {
    final current = recordForBackup(profileID, backupID);
    if (current == null || current.status == status) {
      return Future<void>.value();
    }
    return save(profileID, current.copyWith(status: status));
  }

  Future<void> remove(String profileID, String backupID) {
    if (profileID.isEmpty) return Future<void>.value();
    return _write(
      profileID,
      (records) => records
          .where((record) => record.backupID != backupID)
          .toList(growable: false),
    );
  }

  /// Drops the cached parse for a profile whose data is being deleted.
  void forget(String profileID) {
    _cache.remove(profileID);
    _writes.remove(profileID);
  }

  List<CompactionBackup> _load(String profileID) => _cache.putIfAbsent(
    profileID,
    () {
      try {
        final raw = _preferences.getString('$_keyPrefix$profileID');
        if (raw == null || raw.isEmpty) return const [];
        final decoded = jsonDecode(raw);
        if (decoded is! Map) return const [];
        final rows = decoded['records'];
        if (rows is! List) return const [];
        final records = [
          for (final row in rows)
            if (CompactionBackup.fromJson(row) case final record?) record,
        ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        return List<CompactionBackup>.unmodifiable(records);
      } catch (_) {
        // A corrupt or half-written list must not break the chat page. It is
        // ignored; the next save replaces it.
        return const [];
      }
    },
  );

  Future<void> _write(
    String profileID,
    List<CompactionBackup> Function(List<CompactionBackup> records) change,
  ) {
    final previous = _writes[profileID] ?? Future<void>.value();
    final writing = previous.catchError((Object _) {}).then((_) async {
      final next = change(_load(profileID));
      final saved = await _preferences.setString(
        '$_keyPrefix$profileID',
        jsonEncode({
          'version': 1,
          'records': [for (final record in next) record.toJson()],
        }),
      );
      if (!saved) throw StateError('Could not save the compaction copy');
      _cache[profileID] = List<CompactionBackup>.unmodifiable(next);
    });
    _writes[profileID] = writing;
    return writing.whenComplete(() {
      if (identical(_writes[profileID], writing)) _writes.remove(profileID);
    });
  }
}

enum CompactionBackupFailure {
  forkFailed,
  linkMissing,
  notLinked,
  changed,
  notSaved,
}

class CompactionBackupException implements Exception {
  const CompactionBackupException(this.reason, [this.cause]);

  final CompactionBackupFailure reason;
  final Object? cause;

  @override
  String toString() => 'CompactionBackupException(${reason.name})';
}

/// Copies [sessionID] through its newest message and records the copy.
///
/// The copy is made before the compaction is admitted. A server that cannot
/// answer with a linked, complete fork is treated as "no backup": the caller
/// must not compact. [expectedBoundaryMessageID] is the message the person was
/// looking at when they confirmed; a different boundary means the
/// conversation moved, so the caller stops and asks again instead of
/// compacting under an old promise.
Future<CompactionBackup> createCompactionBackup({
  required ServerOperationsGateway repository,
  required CompactionBackupStore store,
  required String profileID,
  required String sessionID,
  String? expectedBoundaryMessageID,
  String? requestID,
  int? retainTurns,
  String instructions = '',
  DateTime? now,
}) async {
  if (profileID.isEmpty) {
    throw const CompactionBackupException(CompactionBackupFailure.notSaved);
  }
  final String backupID;
  try {
    backupID = await repository.forkSession(sessionID);
  } catch (error) {
    throw CompactionBackupException(CompactionBackupFailure.forkFailed, error);
  }
  if (backupID.isEmpty || backupID == sessionID) {
    throw const CompactionBackupException(CompactionBackupFailure.notLinked);
  }

  final Session backup;
  try {
    backup = await repository.getSessionDetails(backupID);
  } catch (error) {
    throw CompactionBackupException(CompactionBackupFailure.linkMissing, error);
  }
  final boundaryID = backup.forkBoundaryMessageID;
  if (backup.forkedFromID != sessionID ||
      boundaryID == null ||
      boundaryID.isEmpty ||
      backup.forkBoundaryType != 'through') {
    throw const CompactionBackupException(CompactionBackupFailure.notLinked);
  }
  if (expectedBoundaryMessageID != null &&
      boundaryID != expectedBoundaryMessageID) {
    throw const CompactionBackupException(CompactionBackupFailure.changed);
  }

  final record = CompactionBackup(
    primaryID: sessionID,
    backupID: backupID,
    boundaryMessageID: boundaryID,
    createdAt: (now ?? DateTime.now()).millisecondsSinceEpoch,
    requestID: requestID,
    retainTurns: retainTurns,
    instructions: instructions,
  );
  try {
    await store.save(profileID, record);
  } catch (error) {
    throw CompactionBackupException(CompactionBackupFailure.notSaved, error);
  }
  return record;
}