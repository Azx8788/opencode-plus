part of '../connection.dart';

extension _PhoneAgentCheckPublication on ConnectionController {
  Future<AgentPhoneCheckResult> _runAgentPhoneCheck(String agentId) async {
    if (_paChecking) {
      return AgentPhoneCheckResult(
        agentId: agentId,
        architecture: null,
        passed: false,
        completed: const [],
        failure: AgentHostFailure.busy,
      );
    }
    final host = _paEnsureHost();
    final owner = _paHostProfile;
    AgentPhoneCheckResult result;
    // Fence every public refresh entry point before waiting for an existing
    // scan. Otherwise its auth child can make native update admission busy.
    _paChecking = true;
    try {
      await _paRefreshingRows;
      if (_self._disposed || _paHost != host || _paHostProfile != owner) {
        return AgentPhoneCheckResult(
          agentId: agentId,
          architecture: null,
          passed: false,
          completed: const [],
          failure: AgentHostFailure.stale,
        );
      }
      result = await host.selfTest(agentId);
    } finally {
      _paChecking = false;
    }
    if (_self._disposed || _paHost != host || _paHostProfile != owner) {
      return result;
    }
    // Publish the check's final installation and authentication facts after
    // native update/restart admission has finished.
    await _paRefreshingRows;
    if (_self._disposed || _paHost != host || _paHostProfile != owner) {
      return result;
    }
    await refreshAgentRows();
    if (!_self._disposed && _paHost == host && _paHostProfile == owner) {
      _paChecks[agentId] = result;
      await _genUiRetryFailedVerification();
    }
    return result;
  }
}

extension _PhoneAgentCapabilityPublication on ConnectionController {
  /// Only connected, unambiguous helper observations qualify a matrix row.
  String? get _paObservedHelperVersion {
    final observed = _paSources.values
        .map((source) => source.gateway.transport)
        .where((transport) => transport.connected)
        .map((transport) => transport.serverVersion)
        .whereType<String>()
        .toSet();
    final gateway = _paBackend?.api;
    if (gateway is PaseoGateway && gateway.transport.connected) {
      final version = gateway.transport.serverVersion;
      if (version != null) observed.add(version);
    }
    return observed.length == 1 ? observed.single : null;
  }

  /// Unknown or stale evidence never inherits catalog capabilities.
  AgentCapabilities _paHostCapabilities(
    AgentDescriptor descriptor,
    AgentArchitecture? architecture,
  ) => AgentCertificationMatrix.bundled.capabilitiesFor(
    descriptor: descriptor,
    architecture: architecture,
    helperVersion: _paObservedHelperVersion,
  );
}

/// Private account observations shared by phone-check publication and row
/// refresh. Public source overrides remain on the controller mixin.
extension _PhoneAgentAuthObservation on _ConnectionControllerPhoneAgents {
  static const _paSignInReadLimit = Duration(seconds: 10);

  AgentSignInPhase _paAuthPhase(AgentAuthProbeResult result) =>
      switch (result.state) {
        AgentAuthProbeState.signedIn => AgentSignInPhase.signedIn,
        AgentAuthProbeState.signedOut => AgentSignInPhase.signedOut,
        AgentAuthProbeState.error => AgentSignInPhase.failed,
      };

  /// The sign-in an agent's own settings file already names, or null when it
  /// names no gateway. One JSON read, judged by the same rule the status
  /// probe applies: a file with a base URL and a token is signed in, account
  /// or no account.
  Future<AgentAuthProbeResult?> _paGatewaySignIn(
    PhoneAgentHostPort host,
    String id,
  ) async {
    if (!agentSupportsEndpoint(id)) return null;
    try {
      final status = await host.readAgentEndpoint(id);
      _paEndpointStatus[id] = status;
      return agentEndpointSignIn(status);
    } catch (error) {
      AppLog.info('agents', 'endpoint read failed', <String, Object?>{
        'agent': id,
        'error': '$error',
      });
      return null;
    }
  }

  /// A check that could not run this time (the phone was busy, or it took
  /// too long) is not news about the account: the last answer the agent
  /// itself gave stands, so a signed-in agent is not sent to sign in again.
  Future<AgentAuthProbeResult> _paProbeSignIn(
    PhoneAgentHostPort host,
    String id,
  ) async {
    final result = await _paProbeSignInOnce(host, id);
    final previous = _paAuthResults[id];
    final couldNotRun =
        result.error == AgentAuthProbeError.hostUnavailable ||
        result.error == AgentAuthProbeError.timedOut;
    return couldNotRun &&
            previous != null &&
            previous.state != AgentAuthProbeState.error
        ? previous
        : result;
  }

  Future<AgentAuthProbeResult> _paProbeSignInOnce(
    PhoneAgentHostPort host,
    String id,
  ) async {
    final revision = (_paAuthRevisions[id] ?? 0) + 1;
    _paAuthRevisions[id] = revision;
    try {
      if (host is PhoneAgentAuthPort) {
        final result = await (host as PhoneAgentAuthPort)
            .probeSignIn(id)
            .timeout(_paSignInReadLimit);
        if (_paAuthRevisions[id] != revision) {
          return _paAuthResults[id] ??
              const AgentAuthProbeResult.failed(
                AgentAuthProbeError.hostUnavailable,
              );
        }
        return result;
      }
      return const AgentAuthProbeResult.failed(
        AgentAuthProbeError.probeUnsupported,
      );
    } on TimeoutException {
      return const AgentAuthProbeResult.failed(AgentAuthProbeError.timedOut);
    } catch (_) {
      return const AgentAuthProbeResult.failed(
        AgentAuthProbeError.hostUnavailable,
      );
    }
  }
}
