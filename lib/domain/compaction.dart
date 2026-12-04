/// Options for an exact, reversible manual compaction. A null options object
/// on the gateway means the server's existing (token-based) compaction.
class CompactionOptions {
  const CompactionOptions({
    required this.retainTurns,
    required this.requestID,
    this.instructions = '',
  });

  static const maxInstructionsLength = 4000;
  static const maxRetainTurns = 100;
  final int retainTurns;
  final String requestID;
  final String instructions;
}

class CompactionState {
  const CompactionState({required this.maxRetainTurns, this.compactionID});

  static const protocolVersion = 1;
  final int maxRetainTurns;
  final String? compactionID;
}

enum CompactionStartFailure {
  noEarlierTurns,
  stagedRevert,
  busy,
  conflict,
  unsupported,
}

class CompactionStartException implements Exception {
  const CompactionStartException(this.failure, {this.cause});

  final CompactionStartFailure failure;
  final Object? cause;
}

enum CompactionRevertFailure { unsupported, stale, busy, failed }

class CompactionRevertException implements Exception {
  const CompactionRevertException(this.failure, {this.cause});

  final CompactionRevertFailure failure;
  final Object? cause;
}

abstract interface class CompactionGateway {
  /// Read-only negotiation. Null means this server does not offer exact turns
  /// or reversible summaries. A failed read is not proof of non-support.
  Future<CompactionState?> loadCompactionState(String sessionID);

  /// Remove only this summary and restore its previous context boundary.
  Future<void> revertCompaction(String sessionID, String compactionID);
}
