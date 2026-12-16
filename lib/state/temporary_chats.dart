/// Conversations opened as temporary chats: the person asked for a chat that
/// leaves nothing behind, so its row stays out of the history list for as long
/// as it is open and the conversation is deleted when its page closes.
///
/// Deliberately tiny and in memory only: the moment the app stops, nothing
/// here survives, which is the point of a temporary chat.
class TemporaryChats {
  TemporaryChats._();

  static final Set<String> _active = <String>{};

  /// Whether [sessionID] is open as a temporary chat now.
  static bool isActive(String sessionID) => _active.contains(sessionID);

  static void began(String sessionID) => _active.add(sessionID);

  static void ended(String sessionID) => _active.remove(sessionID);
}
