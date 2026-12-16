import 'package:shared_preferences/shared_preferences.dart';

/// The conversation the app opened into at the last launch, so the next
/// launch can clear it when nothing was ever written in it.
///
/// The chat page deletes its own untouched conversation on the way out
/// (`_discardUntouchedMobileSession`), but a process killed while the page is
/// open never gets that chance. Without this record every cold start would
/// leave one more empty row in the history; with it, the next launch deletes
/// the one it made last time before making a new one. Best effort
/// throughout: a missing or unreadable record is the same as no record.
class LaunchSessionRecord {
  const LaunchSessionRecord({required this.profileID, required this.sessionID});

  final String profileID;
  final String sessionID;

  /// `oc.launchSession.v1`: `[profileId, sessionId]`.
  static const _key = 'oc.launchSession.v1';

  static LaunchSessionRecord? read(SharedPreferences prefs) {
    try {
      final raw = prefs.getStringList(_key);
      if (raw == null || raw.length != 2) return null;
      if (raw[0].isEmpty || raw[1].isEmpty) return null;
      return LaunchSessionRecord(profileID: raw[0], sessionID: raw[1]);
    } catch (_) {
      return null;
    }
  }

  static Future<void> remember(
    SharedPreferences prefs,
    LaunchSessionRecord record,
  ) async {
    try {
      await prefs.setStringList(_key, [record.profileID, record.sessionID]);
    } catch (_) {
      // Only the next launch's cleanup depends on this.
    }
  }

  static Future<void> forget(SharedPreferences prefs) async {
    try {
      await prefs.remove(_key);
    } catch (_) {
      // See [remember].
    }
  }
}
