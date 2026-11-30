/// Undoing the newest compaction of a conversation.
///
/// A compaction replaces the earlier part of a conversation with a summary
/// for the model. The stored messages stay on the server, and the server
/// reports only the part the model still reads (`GET /session/{id}/context`).
/// Whether it can also move that boundary back again is a server feature,
/// not something this client can do on its own: the phone never holds the
/// messages the server stopped showing the model.
///
/// [CompactionRevertSupport.unknown] is the honest starting state. A server
/// that answers the revert call at all is [supported]; one that has no such
/// route is [unsupported] and stays that way for this connection, so the app
/// asks once instead of failing on every long press.
enum CompactionRevertSupport { unknown, supported, unsupported }

/// Why a compaction could not be undone. Each one has its own sentence in the
/// chat, because "try again" is only right for some of them.
enum CompactionRevertFailure {
  /// This server has no route for undoing a compaction.
  unsupported,

  /// The compaction is no longer the newest one, or the server no longer
  /// holds its boundary.
  stale,

  /// The conversation is running; a boundary cannot move mid-turn.
  busy,

  /// The server rejected the request for a reason the app cannot name.
  failed,
}

class CompactionRevertException implements Exception {
  const CompactionRevertException(this.failure, {this.cause});

  final CompactionRevertFailure failure;

  /// The transport error behind [failure], kept for diagnostics only. Never
  /// shown as copy: it can carry server text.
  final Object? cause;

  @override
  String toString() => 'CompactionRevertException($failure)';
}

/// Implemented by gateways that can undo the newest compaction.
///
/// Deliberately separate from [ServerCapabilities]: support is discovered
/// from the server's answer, not declared up front, so a server that gains
/// the route needs no new client build.
abstract interface class CompactionRevertGateway {
  /// What this connection knows so far.
  CompactionRevertSupport get compactionRevertSupport;

  /// Moves the compaction boundary back so the model reads the messages the
  /// compaction replaced. Nothing is deleted: after this, the conversation
  /// is simply what it was before that compaction.
  ///
  /// Throws [CompactionRevertException] when the server cannot do it.
  Future<void> revertCompaction(String sessionID, String compactionID);
}
