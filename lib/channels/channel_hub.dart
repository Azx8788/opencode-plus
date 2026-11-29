import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../domain/models.dart';
import 'channel_agent_port.dart';
import 'channel_capabilities.dart';
import 'channel_config.dart';
import 'channel_engine.dart';
import 'channel_identity.dart';
import 'channel_inbox.dart';
import 'channel_message.dart';
import 'channel_tasks.dart';
import 'manager/manager_agent.dart';
import 'manager/manager_client.dart';
import 'manager/manager_config.dart';
import 'manager/opencode_manager_model.dart';
import 'channel_outbox.dart';
import 'channel_provider.dart';
import 'channel_sessions.dart';
import 'providers/official_qq_provider.dart';
import 'providers/onebot11_provider.dart';

/// What a settings page needs to describe one QQ channel.
@immutable
class ChannelAccountSnapshot {
  const ChannelAccountSnapshot({
    required this.providerId,
    required this.enabled,
    required this.configured,
    required this.state,
    required this.capabilities,
    this.detail,
    this.lastError,
    this.boundSessionID,
    this.queuedCount = 0,
    this.running = false,
    this.verifiedAccountId,
  });

  final String providerId;
  final bool enabled;
  final bool configured;
  final ProviderState state;
  final ChannelCapabilities capabilities;
  final String? detail;
  final String? lastError;
  final String? boundSessionID;
  final int queuedCount;
  final bool running;

  /// Display identity confirmed on a connection or a saved connection test.
  /// It says nothing about the channel still being enabled or online.
  final String? verifiedAccountId;

  bool get online => state == ProviderState.online;

  /// Capabilities this channel cannot do, with the provider's own wording.
  Map<ChannelCapability, CapabilitySpec> get unavailable =>
      capabilities.unavailable;
}

/// Owns the two QQ channels: their configuration, their providers, their
/// engines and their lifecycle.
///
/// The Telegram relay keeps its own bridge because it predates this layer and
/// its settings page, preferences keys and connection-controller hooks are
/// part of the shipped product. It runs on the same engine and the same
/// provider contract, so a fourth channel would not touch the agent core.
class ChannelHub extends ChangeNotifier {
  ChannelHub({
    required SharedPreferences preferences,
    required FlutterSecureStorage secureStorage,
    required ChannelAgentPort agent,
    required Stream<EventEnvelope> events,
    required String? Function() profileID,
    required String? Function() directory,
    required String? Function() workspace,
    required bool Function() supported,
    required void Function(VoidCallback listener) addHostListener,
    required void Function(VoidCallback listener) removeHostListener,
    Future<String> Function(String profileID, ModelRef model, String prompt)?
    generateManagerText,
    bool Function(String profileID, ModelRef model)? managerModelAvailable,
  }) : _preferences = preferences,
       _agent = agent,
       _events = events,
       _profileID = profileID,
       _directory = directory,
       _workspace = workspace,
       _supported = supported,
       _addHostListener = addHostListener,
       _removeHostListener = removeHostListener,
       _generateManagerText = generateManagerText,
       _managerModelAvailable = managerModelAvailable {
    config = ChannelConfigStore(
      preferences: preferences,
      secureStorage: secureStorage,
    );
    inbox = ChannelInbox(preferences: preferences);
    outbox = ChannelOutbox(preferences: preferences);
    tasks = ChannelTaskStore(preferences: preferences);
    managerConfig = ManagerConfigStore(
      preferences: preferences,
      secureStorage: secureStorage,
    );
  }

  final SharedPreferences _preferences;
  final ChannelAgentPort _agent;
  final Stream<EventEnvelope> _events;
  final String? Function() _profileID;
  final String? Function() _directory;
  final String? Function() _workspace;
  final bool Function() _supported;
  final void Function(VoidCallback listener) _addHostListener;
  final void Function(VoidCallback listener) _removeHostListener;
  final Future<String> Function(
    String profileID,
    ModelRef model,
    String prompt,
  )?
  _generateManagerText;
  final bool Function(String profileID, ModelRef model)? _managerModelAvailable;

  late final ChannelConfigStore config;
  late final ChannelInbox inbox;
  late final ChannelOutbox outbox;

  /// What every channel was asked to do and how it ended. Read by the channel
  /// pages and by the manager agent; written by the engine.
  late final ChannelTaskStore tasks;

  late final ManagerConfigStore managerConfig;

  StreamSubscription<EventEnvelope>? _eventSubscription;
  ManagerAgentConfig _manager = const ManagerAgentConfig();
  ChannelManagerAgent? _managerAgent;
  OfficialQqConfig _officialConfig = const OfficialQqConfig();
  OneBot11Config _oneBotConfig = const OneBot11Config();
  OfficialQqProvider? _officialProvider;
  OneBot11Provider? _oneBotProvider;
  OfficialQqConfig? _officialRuntimeConfig;
  OneBot11Config? _oneBotRuntimeConfig;
  int _officialSaves = 0;
  int _oneBotSaves = 0;
  ChannelConversationEngine? _officialEngine;
  ChannelConversationEngine? _oneBotEngine;
  String? _ownerProfile;
  bool _initialized = false;
  bool _disposed = false;
  Future<void>? _initializing;

  OfficialQqConfig get officialConfig => _officialConfig;

  ManagerAgentConfig get managerAgentConfig => _manager;

  /// True when the manager is on and has everything it needs to run.
  bool get managerReady =>
      _managerAgent != null &&
      (_manager.usesLegacy || _canUseConfiguredModel(_manager));

  OneBot11Config get oneBotConfig => _oneBotConfig;

  ChannelConversationEngine? get officialEngine => _officialEngine;

  ChannelConversationEngine? get oneBotEngine => _oneBotEngine;

  bool get hasConfiguredAccount =>
      _officialConfig.configured || _oneBotConfig.configured;

  /// The number of QQ channels currently online. Used by the settings hub to
  /// summarise "消息渠道" without opening each page.
  int get onlineCount => [
    _officialProvider,
    _oneBotProvider,
  ].where((provider) => provider?.status.isOnline ?? false).length;

  Future<void> initialize() => _initializing ??= _doInitialize();

  Future<void> _doInitialize() async {
    if (_disposed) return;
    _eventSubscription ??= _events.listen(_onAgentEvent);
    _addHostListener(_hostChanged);
    _officialConfig = config.loadOfficialQq();
    _oneBotConfig = config.loadOneBot11();
    _manager = managerConfig.load();
    _ownerProfile = _profileID();
    await _applyManager(_manager);
    _initialized = true;
    await _applyOfficial();
    await _applyOneBot();
    _notify();
  }

  void _hostChanged() {
    if (_disposed) return;
    final next = _profileID();
    if (next == _ownerProfile) {
      _notify();
      return;
    }
    _ownerProfile = next;
    // Sessions are scoped by workspace, so a profile change is a different
    // set of conversations. Rebuilding is cheaper than re-keying in place.
    unawaited(_reloadAll());
  }

  Future<void> _reloadAll() async {
    _officialConfig = config.loadOfficialQq();
    _oneBotConfig = config.loadOneBot11();
    _manager = managerConfig.load();
    await _applyManager(_manager);
    await _applyOfficial();
    await _applyOneBot();
    _notify();
  }

  void _onAgentEvent(EventEnvelope event) {
    // Each engine filters by its own bound sessions; a failure in one channel's
    // handling must not stop the other from seeing the same event.
    for (final engine in [_officialEngine, _oneBotEngine]) {
      try {
        engine?.handleAgentEvent(event);
      } on Object {
        // An engine is a passive observer here; its exception must not reach
        // the app's event stream.
      }
    }
  }

  ChannelAccountSnapshot snapshotFor(String providerId) {
    switch (providerId) {
      case ChannelProviderIds.officialQq:
        final provider = _officialProvider;
        return ChannelAccountSnapshot(
          providerId: providerId,
          enabled: _officialConfig.enabled,
          configured: _officialConfig.configured,
          state:
              provider?.status.state ??
              _idleState(
                enabled: _officialConfig.enabled,
                configured: _officialConfig.configured,
              ),
          detail: provider?.status.detail,
          lastError: provider?.status.lastError,
          capabilities:
              provider?.capabilities ?? OfficialQqProvider.declaredCapabilities,
          boundSessionID: _officialEngine?.boundSessionID,
          queuedCount: _officialEngine?.queuedCount ?? 0,
          running: _officialEngine?.isRunning ?? false,
          verifiedAccountId: _officialSaves == 0
              ? config.verifiedOfficialAccount(_officialConfig)
              : null,
        );
      case ChannelProviderIds.oneBot11:
        final provider = _oneBotProvider;
        return ChannelAccountSnapshot(
          providerId: providerId,
          enabled: _oneBotConfig.enabled,
          configured: _oneBotConfig.configured,
          state:
              provider?.status.state ??
              _idleState(
                enabled: _oneBotConfig.enabled,
                configured: _oneBotConfig.configured,
              ),
          detail: provider?.status.detail,
          lastError: provider?.status.lastError,
          capabilities:
              provider?.capabilities ?? OneBot11Provider.declaredCapabilities,
          boundSessionID: _oneBotEngine?.boundSessionID,
          queuedCount: _oneBotEngine?.queuedCount ?? 0,
          running: _oneBotEngine?.isRunning ?? false,
          verifiedAccountId: _oneBotSaves == 0
              ? config.verifiedOneBotAccount(_oneBotConfig)
              : null,
        );
      default:
        throw ArgumentError.value(providerId, 'providerId', 'not a QQ channel');
    }
  }

  ProviderState _idleState({required bool enabled, required bool configured}) {
    if (!enabled) return ProviderState.disabled;
    return configured ? ProviderState.connecting : ProviderState.needsSetup;
  }

  // ------------------------------------------------------------- lifecycle

  Future<void> _applyOfficial() async {
    final engine = _officialEngine;
    final provider = _officialProvider;
    _officialEngine = null;
    _officialProvider = null;
    _officialRuntimeConfig = null;
    await engine?.stop();
    await provider?.dispose();
    if (_disposed || !_initialized) return;
    if (!_officialConfig.enabled || !_officialConfig.configured) {
      _notify();
      return;
    }
    final target = _officialConfig;
    final String? secret;
    try {
      secret = await config.readOfficialQqSecret();
    } on Object {
      // Secure storage unavailable: leave the channel in needs-setup instead
      // of taking the settings page down with it.
      _notify();
      return;
    }
    if (_disposed || !identical(target, _officialConfig)) return;
    if (secret == null || secret.isEmpty) {
      _notify();
      return;
    }
    final created = OfficialQqProvider(
      accountId: target.appId,
      appId: target.appId,
      clientSecret: secret,
      sandbox: target.sandbox,
      intents: target.intents,
    );
    final built = _buildEngine(provider: created, policy: target.policy);
    _officialProvider = created;
    _officialRuntimeConfig = target;
    _officialEngine = built;
    await built.start();
    if (_disposed) {
      await built.shutdown();
      return;
    }
    await created.connect();
    _notify();
  }

  Future<void> _applyOneBot() async {
    final engine = _oneBotEngine;
    final provider = _oneBotProvider;
    _oneBotEngine = null;
    _oneBotProvider = null;
    _oneBotRuntimeConfig = null;
    await engine?.stop();
    await provider?.dispose();
    if (_disposed || !_initialized) return;
    if (!_oneBotConfig.enabled || !_oneBotConfig.configured) {
      _notify();
      return;
    }
    final target = _oneBotConfig;
    String token;
    try {
      token = await config.readOneBot11Token() ?? '';
    } on Object {
      _notify();
      return;
    }
    if (_disposed || !identical(target, _oneBotConfig)) return;
    final created = OneBot11Provider(
      accountId: target.expectedSelfId.isEmpty
          ? target.webSocketUrl
          : target.expectedSelfId,
      webSocketUrl: target.webSocketUrl,
      accessToken: token,
      expectedSelfId: target.expectedSelfId,
      transport: target.transport == OneBotTransport.reverse
          ? OneBot11Transport.reverse
          : OneBot11Transport.forward,
      listenPort: target.listenPort,
    );
    final built = _buildEngine(provider: created, policy: target.policy);
    _oneBotProvider = created;
    _oneBotRuntimeConfig = target;
    _oneBotEngine = built;
    await built.start();
    if (_disposed) {
      await built.shutdown();
      return;
    }
    await created.connect();
    _notify();
  }

  ChannelConversationEngine _buildEngine({
    required ChannelProvider provider,
    required ChannelPolicy policy,
  }) {
    final engine = ChannelConversationEngine(
      provider: provider,
      policy: policy,
      agent: _agent,
      inbox: inbox,
      outbox: outbox,
      conversationKeyOf: (message) => _conversationKey(provider, message),
      workspaceId: _profileID() ?? '',
      directory: () => _directory() ?? '',
      workspace: () => _workspace() ?? '',
      agentReady: _supported,
      copy: const ChannelEngineCopy(),
      onChanged: _notify,
      ledger: tasks,
      manager: _managerAgent,
    );
    engine.useSessionStores(
      (key) => PrefsChannelSessionStore(
        preferences: _preferences,
        conversationKey: key.value,
      ),
    );
    return engine;
  }

  Future<ChannelManagerAgent?> _buildManagerAgent(
    ManagerAgentConfig config,
  ) async {
    if (!config.ready) return null;
    if (config.providerModel case final model?) {
      final owner = config.profileID!;
      final generate = _generateManagerText;
      if (generate == null || owner != _profileID()) return null;
      return ChannelManagerAgent(
        client: OpenCodeManagerModel(
          generate: (prompt) {
            if (_disposed ||
                !identical(_manager, config) ||
                !_canUseConfiguredModel(config)) {
              throw const ManagerModelError('所选管理模型不可用，请检查本机 OpenCode 的供应商设置。');
            }
            return generate(owner, model, prompt);
          },
        ),
        maxSteps: config.maxSteps,
      );
    }

    // Do not silently move an existing relay to a different endpoint on upgrade.
    final String key;
    try {
      key = await managerConfig.loadLegacyApiKey();
    } on Object {
      return null;
    }
    if (key.isEmpty) return null;
    return ChannelManagerAgent(
      client: ManagerModelClient(
        baseUrl: config.legacyBaseUrl,
        apiKey: key,
        model: config.legacyModel,
      ),
      maxSteps: config.maxSteps,
    );
  }

  bool _canUseConfiguredModel(ManagerAgentConfig config) {
    final owner = config.profileID;
    final model = config.providerModel;
    return owner != null &&
        owner == _profileID() &&
        model != null &&
        _managerModelAvailable?.call(owner, model) == true;
  }

  Future<void> _applyManager(ManagerAgentConfig config) async {
    final manager = await _buildManagerAgent(config);
    if (_disposed || !identical(_manager, config)) {
      manager?.client.close();
      return;
    }
    _managerAgent?.client.close();
    _managerAgent = manager;
    _officialEngine?.manager = manager;
    _oneBotEngine?.manager = manager;
  }

  /// Saves only the model selection, then applies it without reconnecting QQ.
  Future<void> saveManagerAgent(ManagerAgentConfig config) async {
    if (config.enabled &&
        config.providerModel != null &&
        !_canUseConfiguredModel(config)) {
      throw const FormatException('所选管理模型不可用，请从当前本机 OpenCode 的供应商中选择模型。');
    }
    await managerConfig.save(config);
    if (_disposed) return;
    _manager = config;
    await _applyManager(config);
    _notify();
  }

  ConversationKey _conversationKey(
    ChannelProvider provider,
    ChannelMessage message,
  ) => ConversationKey(
    workspaceId: _profileID() ?? '',
    providerId: provider.providerId,
    accountId: provider.accountId,
    conversationType: message.conversationType,
    conversationId: message.conversationId,
    ownerActorId: message.senderId,
    threadId: message.extensions['thread_id']?.toString(),
  );

  // ------------------------------------------------------------ management

  Future<void> saveOfficialQq(
    OfficialQqConfig next, {
    String? clientSecret,
    bool restart = true,
    bool verifiedByTest = false,
  }) async {
    _officialSaves++;
    _officialRuntimeConfig = null;
    try {
      await config.saveOfficialQq(next, clientSecret: clientSecret);
      _officialConfig = config.loadOfficialQq();
      if (verifiedByTest) {
        config.rememberOfficialAccount(_officialConfig).ignore();
      }
      if (restart) await _applyOfficial();
    } finally {
      _officialSaves--;
      _notify();
    }
  }

  Future<void> saveOneBot11(
    OneBot11Config next, {
    String? accessToken,
    bool restart = true,
    String? verifiedAccountId,
  }) async {
    _oneBotSaves++;
    _oneBotRuntimeConfig = null;
    try {
      await config.saveOneBot11(next, accessToken: accessToken);
      _oneBotConfig = config.loadOneBot11();
      if (verifiedAccountId != null) {
        config.rememberOneBotAccount(_oneBotConfig, verifiedAccountId).ignore();
      }
      if (restart) await _applyOneBot();
    } finally {
      _oneBotSaves--;
      _notify();
    }
  }

  Future<void> setOfficialEnabled(bool enabled) async {
    await saveOfficialQq(_officialConfig.copyWith(enabled: enabled));
  }

  Future<void> setOneBotEnabled(bool enabled) async {
    await saveOneBot11(_oneBotConfig.copyWith(enabled: enabled));
  }

  Future<void> clearOfficialQq() async {
    final engine = _officialEngine;
    final provider = _officialProvider;
    _officialEngine = null;
    _officialProvider = null;
    await engine?.stop();
    await provider?.dispose();
    await config.clearOfficialQq();
    await inbox.clear(ChannelProviderIds.officialQq, _officialConfig.appId);
    await outbox.clear(ChannelProviderIds.officialQq, _officialConfig.appId);
    await tasks.clear(ChannelProviderIds.officialQq, _officialConfig.appId);
    _officialConfig = const OfficialQqConfig();
    _notify();
  }

  Future<void> clearOneBot11() async {
    final engine = _oneBotEngine;
    final provider = _oneBotProvider;
    _oneBotEngine = null;
    _oneBotProvider = null;
    await engine?.stop();
    await provider?.dispose();
    await config.clearOneBot11();
    await inbox.clear(
      ChannelProviderIds.oneBot11,
      _oneBotConfig.expectedSelfId,
    );
    await outbox.clear(
      ChannelProviderIds.oneBot11,
      _oneBotConfig.expectedSelfId,
    );
    await tasks.clear(
      ChannelProviderIds.oneBot11,
      _oneBotConfig.expectedSelfId,
    );
    _oneBotConfig = const OneBot11Config();
    _notify();
  }

  /// Connects with the given credentials, reports what happened and leaves no
  /// socket behind. Never sends a message to a person.
  Future<String> testOfficialQq({
    OfficialQqConfig? candidate,
    String? clientSecret,
  }) async {
    final target = candidate ?? _officialConfig;
    final secret = clientSecret?.trim().isNotEmpty == true
        ? clientSecret!.trim()
        : await config.readOfficialQqSecret();
    if (target.appId.isEmpty) {
      throw const FormatException('请先填写 AppID。');
    }
    if (secret == null || secret.isEmpty) {
      throw const FormatException('请先填写 ClientSecret。');
    }
    final provider = OfficialQqProvider(
      accountId: target.appId,
      appId: target.appId,
      clientSecret: secret,
      sandbox: target.sandbox,
      intents: target.intents,
    );
    try {
      return await provider.probe();
    } on Object catch (error) {
      throw FormatException(_messageOf(error));
    } finally {
      await provider.dispose();
    }
  }

  /// Test only the draft connection. This opens no agent session and sends
  /// no chat message; the caller can show the verified QQ number for review.
  Future<OneBotProbeResult> testOneBot11({
    OneBot11Config? candidate,
    String? accessToken,
  }) async {
    final target = candidate ?? _oneBotConfig;
    target.validateConnection(requireEndpoint: true);
    final token = (accessToken ?? await config.readOneBot11Token() ?? '')
        .trim();
    target.validateAccessToken(token);
    final provider = OneBot11Provider(
      accountId: target.expectedSelfId.isEmpty
          ? target.webSocketUrl
          : target.expectedSelfId,
      webSocketUrl: target.webSocketUrl.trim(),
      accessToken: token,
      expectedSelfId: target.expectedSelfId.trim(),
      transport: target.transport == OneBotTransport.reverse
          ? OneBot11Transport.reverse
          : OneBot11Transport.forward,
      listenPort: target.listenPort,
    );
    try {
      return await provider.probe(
        verifySnowLuma: target.backend == OneBotBackend.snowLuma,
      );
    } on Object catch (error) {
      throw FormatException(_messageOf(error));
    } finally {
      await provider.dispose();
    }
  }

  /// Asks the connected implementation which groups the account is in.
  ///
  /// Throws when nothing is connected: an empty list would look like "no
  /// groups" and send the person hunting for a permission problem.
  Future<List<OneBotGroup>> fetchOneBotGroups() async {
    final provider = _oneBotProvider;
    if (provider == null || !provider.status.isOnline) {
      throw const FormatException('QQ 普通账号尚未连接，无法读取群列表。');
    }
    try {
      return await provider.fetchGroupList();
    } on OneBotFailure catch (error) {
      throw FormatException(error.message);
    }
  }

  static String _messageOf(Object error) {
    final text = error.toString();
    return text.startsWith('FormatException: ')
        ? text.substring('FormatException: '.length)
        : text;
  }

  void _notify() {
    if (_disposed) return;
    if (_officialSaves == 0 &&
        identical(_officialRuntimeConfig, _officialConfig) &&
        _officialProvider?.status.isOnline == true) {
      config.rememberOfficialAccount(_officialConfig).ignore();
    }
    final oneBot = _oneBotProvider;
    final selfId = oneBot?.selfId;
    if (_oneBotSaves == 0 &&
        identical(_oneBotRuntimeConfig, _oneBotConfig) &&
        oneBot?.status.isOnline == true &&
        selfId != null) {
      config.rememberOneBotAccount(_oneBotConfig, selfId).ignore();
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _managerAgent?.client.close();
    _removeHostListener(_hostChanged);
    unawaited(_eventSubscription?.cancel());
    unawaited(_officialEngine?.stop());
    unawaited(_oneBotEngine?.stop());
    unawaited(_officialProvider?.dispose());
    unawaited(_oneBotProvider?.dispose());
    unawaited(outbox.dispose());
    super.dispose();
  }
}
