import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'draft_attachments.dart';

enum SessionDraftFailure { storage, full, profileRemoved, attachments }

class SessionDraftWriteException implements Exception {
  const SessionDraftWriteException(this.failure);
  final SessionDraftFailure failure;
}

/// Composer text drafted in a chat session but never sent, scoped by server
/// profile and session identity.
///
/// Unlike the offline queue — which snapshots a *send* the user asked for —
/// a draft is text still being written. It survives navigating away from the
/// chat and app restarts, and disappears once the text is sent or deleted.
class SessionDraft {
  final String sessionID;

  /// The server profile the drafted session belongs to, so removing that
  /// server can take its drafts with it. Drafts written before this field
  /// existed carry `''` and are treated as unattributable — see
  /// [SessionDraftStore.withoutProfile].
  final String profileID;
  final String text;
  final int updatedAt;
  final List<DraftAttachmentRef> _attachments;
  final String? directory;
  final String? workspace;

  const SessionDraft({
    required this.sessionID,
    this.profileID = '',
    required this.text,
    required this.updatedAt,
    List<DraftAttachmentRef> attachments = const [],
    this.directory,
    this.workspace,
  }) : _attachments = attachments;

  /// A runtime defensive copy used at persistence boundaries. The unnamed
  /// constructor stays const for source compatibility with existing callers;
  /// writes always pass through this snapshot before any await.
  SessionDraft._snapshot(SessionDraft source)
    : sessionID = source.sessionID,
      profileID = source.profileID,
      text = source.text,
      updatedAt = source.updatedAt,
      _attachments = List.unmodifiable(source._attachments),
      directory = source.directory,
      workspace = source.workspace;

  /// Attachment metadata is exposed as a read-only view. Persistence uses a
  /// separate defensive snapshot so a caller cannot mutate an in-flight save.
  List<DraftAttachmentRef> get attachments => List.unmodifiable(_attachments);

  String get storageKey => keyFor(profileID, sessionID);
  static String keyFor(String profileID, String sessionID) =>
      profileID.isEmpty ? sessionID : jsonEncode([profileID, sessionID]);

  Map<String, dynamic> toJson() => {
    'sessionID': sessionID,
    if (profileID.isNotEmpty) 'profileID': profileID,
    'text': text,
    'updatedAt': updatedAt,
    if (attachments.isNotEmpty)
      'attachments': [for (final a in attachments) a.toJson()],
    if (attachments.isNotEmpty) 'directory': directory,
    if (attachments.isNotEmpty) 'workspace': workspace,
  };

  static SessionDraft? fromJson(Object? value) {
    if (value is! Map) return null;
    final sessionID = value['sessionID']?.toString() ?? '';
    final text = value['text']?.toString() ?? '';
    final attachments = <DraftAttachmentRef>[
      for (final a in value['attachments'] as List? ?? const [])
        DraftAttachmentRef.fromJson(Map<String, dynamic>.from(a as Map)),
    ];
    if (sessionID.isEmpty || (text.isEmpty && attachments.isEmpty)) return null;
    return SessionDraft._snapshot(
      SessionDraft(
        sessionID: sessionID,
        profileID: value['profileID']?.toString() ?? '',
        text: text,
        updatedAt: (value['updatedAt'] as num?)?.toInt() ?? 0,
        attachments: attachments,
        directory: value['directory'] as String?,
        workspace: value['workspace'] as String?,
      ),
    );
  }
}

/// Persists per-session composer drafts alongside the app's other
/// preferences. At most [maxDrafts] sessions are kept. A full store refuses
/// new entries instead of silently removing another unsent draft.
class SessionDraftStore {
  static const _key = 'oc.sessionDrafts';

  /// Bounds the number of drafts. Attachment payloads are not stored here.
  static const maxDrafts = 50;

  final SharedPreferences prefs;
  Future<void> _writeTail = Future<void>.value();
  bool _readFailed = false;

  /// Entries of the stored index this build could not read, as they were.
  /// A newer build may read them (its own drafts, after a downgrade), so a
  /// write of this build's drafts carries them along instead of deleting
  /// them. Refreshed by every [load].
  List<Object?> _unreadable = const [];
  bool get readable {
    load();
    return !_readFailed;
  }

  /// False also for a partially readable index, whose total count is unknown.
  bool get fullyReadable {
    load();
    return !_readFailed && _unreadable.isEmpty;
  }

  SessionDraftStore({required this.prefs});

  /// Bytes the persisted drafts occupy, for the storage readout in settings.
  int storedBytes() {
    final payloads = <String, int>{};
    for (final draft in load().values) {
      for (final ref in draft.attachments) {
        if (ref.blob != null) {
          payloads['${draft.profileID}/${ref.blob}'] = ref.bytes;
        }
      }
    }
    return utf8.encode(prefs.getString(_key) ?? '').length +
        payloads.values.fold(0, (a, b) => a + b);
  }

  Map<String, SessionDraft> load() {
    _readFailed = false;
    _unreadable = const [];
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) throw const FormatException('Invalid draft index');
      final drafts = <String, SessionDraft>{};
      final unreadable = <Object?>[];
      for (final entry in decoded) {
        // One draft that cannot be read is one draft, not the whole index: a
        // single bad record used to make every draft unreadable and every
        // future draft unwritable, with no way back inside the app. It is
        // kept as it was and written back by [save].
        SessionDraft? draft;
        try {
          draft = SessionDraft.fromJson(entry);
        } catch (_) {
          unreadable.add(entry);
          continue;
        }
        if (draft == null || drafts.containsKey(draft.storageKey)) {
          unreadable.add(entry);
          continue;
        }
        drafts[draft.storageKey] = draft;
      }
      _unreadable = List.unmodifiable(unreadable);
      return drafts;
    } catch (_) {
      _readFailed = true;
      return {};
    }
  }

  /// Whether removing [profileID]'s drafts also removes an entry this build
  /// cannot read: one that names that server, or names none.
  bool holdsUnreadableFor(String profileID) {
    load();
    return _unreadable.any((entry) => !_ownedByAnother(entry, profileID));
  }

  /// An unreadable entry may name attachments in an unknown schema. Suspend
  /// collection rather than guess which blobs it owns. Scoped cleanup is safe
  /// only when every unreadable entry explicitly belongs to another owner.
  bool canCollectAttachments({String? owner}) {
    load();
    if (_readFailed) return false;
    return owner == null
        ? _unreadable.isEmpty
        : _unreadable.every((entry) => _ownedByAnother(entry, owner));
  }

  /// [withoutProfile]'s rule for an entry this build cannot read: kept only
  /// when it names another server.
  static bool _ownedByAnother(Object? entry, String profileID) {
    final owner = entry is Map ? entry['profileID'] : null;
    return owner is String && owner.isNotEmpty && owner != profileID;
  }

  /// [drafts] minus everything owned by [profileID].
  ///
  /// A draft written before drafts recorded their profile has no owner this
  /// app can identify, and a draft belongs to exactly one server's session.
  /// Removing a server is an explicit "delete this server's local data"
  /// request, so unattributable drafts go with it rather than lingering as
  /// text the user believes they deleted.
  static Map<String, SessionDraft> withoutProfile(
    Map<String, SessionDraft> drafts,
    String profileID,
  ) => {
    for (final entry in drafts.entries)
      if (entry.value.profileID.isNotEmpty &&
          entry.value.profileID != profileID)
        entry.key: entry.value,
  };

  /// Persists [drafts]. The entries this build cannot read ride along unless
  /// [dropUnreadable] is set: they may be a newer build's drafts, and this
  /// build's own saves must not delete them. Profile removal drops only the
  /// entries naming [removeProfileID] or no identifiable owner, in the same
  /// serialized write as the readable entries.
  Future<bool> save(
    Map<String, SessionDraft> drafts, {
    bool dropUnreadable = false,
    String? removeProfileID,
  }) async {
    // Copy values before entering the serialized write lane. This protects a
    // caller that reuses or mutates its map/list while the platform write is
    // pending, and keeps a later remove from being overtaken by a stale save.
    final snapshot = <String, SessionDraft>{
      for (final entry in drafts.entries)
        entry.key: SessionDraft._snapshot(entry.value),
    };
    final write = _writeTail.then(
      (_) => _saveSnapshot(
        snapshot,
        dropUnreadable: dropUnreadable,
        removeProfileID: removeProfileID,
      ),
    );
    _writeTail = write.then<void>((_) {}, onError: (_) {});
    return write;
  }

  Future<bool> _saveSnapshot(
    Map<String, SessionDraft> drafts, {
    bool dropUnreadable = false,
    String? removeProfileID,
  }) async {
    try {
      // Read inside the write lane: direct saves and queued saves must carry
      // the current unreadable rows, not a stale or uninitialized cache.
      load();
      // Only an explicit clear-all may discard an entirely unreadable index.
      if (_readFailed && (!dropUnreadable || drafts.isNotEmpty)) return false;
      if (drafts.length > maxDrafts) return false;
      final carried = <Object?>[
        if (!dropUnreadable)
          for (final entry in _unreadable)
            if (removeProfileID == null ||
                _ownedByAnother(entry, removeProfileID))
              entry,
      ];
      final entries = drafts.values.toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      final saved = drafts.isEmpty && carried.isEmpty
          ? await prefs.remove(_key)
          : await prefs.setString(
              _key,
              jsonEncode([
                for (final entry in entries) entry.toJson(),
                ...carried,
              ]),
            );
      // SharedPreferences updates its cache before the platform write returns.
      // A refused write must not look successful to another store reader.
      if (!saved) await prefs.reload();
      return saved;
    } catch (_) {
      try {
        await prefs.reload();
      } catch (_) {}
      return false;
    }
  }
}
