import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../api2/server_config_reload.dart';
import '../../builtin/builtin_linux.dart';
import '../../builtin/builtin_provider_store.dart';
import '../../builtin/builtin_provider_templates.dart';
import '../../builtin/builtin_server.dart' show looksLikeInAppServer;
import '../../builtin/provider_key_ring_store.dart';
import '../../builtin/claude_gateway_store.dart';
import '../../builtin/provider_visibility_store.dart';
import '../../builtin/provider_server_models.dart';
import '../../builtin/provider_server_scripts.dart';
import '../../domain/agent_endpoint.dart';
import '../../domain/custom_provider.dart';
import '../../domain/custom_provider_record.dart';
import '../../domain/claude_gateway.dart';
import '../../domain/provider_balance.dart';
import '../../domain/provider_model_source.dart';
import '../../domain/provider_tls.dart';
import '../../l10n/app_localizations.dart';
import '../../state/connection.dart';
import '../../state/profiles.dart';
import 'provider_test_screen.dart';
import '../app_iconography.dart';
import '../app_theme.dart' show AppStatusTone;
import '../kit/kit.dart';
import '../widgets/provider_key_switch.dart';

AppLocalizations _l10nOf(BuildContext context) =>
    lookupAppLocalizations(Localizations.localeOf(context));

enum _Tab { config, models, advanced }

/// One provider, in three tabs the way the person thinks about it:
/// configuration, models, advanced.
///
/// The address, key and protocol live on the first tab; the second asks the
/// provider for its own model list with exactly those values — saved or not
/// — and ticks what to enable; the third holds what only some gateways need
/// (extra headers) and the three connection checks.
///
/// This is config-file work, not API work: the entry is written into the
/// in-app server's `opencode.json`. On a server whose files the app cannot
/// reach, the same form still produces the snippet to paste, and says why it
/// cannot write.
class CustomProviderScreen extends StatefulWidget {
  final ConnectionController controller;

  /// The in-app server bridge. Null means "make one" — instances are cheap.
  final BuiltinLinux? linux;

  /// An entry to edit. Null adds a new one.
  ///
  /// Editing keeps the id: renaming a provider means removing it and adding
  /// another, because every conversation pinned to it would lose its model.
  final CustomProviderRecord? editing;

  /// A template the person chose for a new entry: it prefills the name, the
  /// address and the protocol; nothing is written until Save.
  final BuiltinProviderTemplate? template;

  const CustomProviderScreen({
    super.key,
    required this.controller,
    this.linux,
    this.editing,
    this.template,
  });

  @override
  State<CustomProviderScreen> createState() => _CustomProviderScreenState();
}

class _CustomProviderScreenState extends State<CustomProviderScreen> {
  final _name = TextEditingController();
  final _id = TextEditingController();
  final _baseUrl = TextEditingController();
  final _apiKey = TextEditingController();
  final _keyName = TextEditingController();
  final _manualModel = TextEditingController();
  final _search = TextEditingController();
  final _balanceUrl = TextEditingController();
  final _balancePath = TextEditingController();
  final _anthropicBaseUrl = TextEditingController();
  final _opusModel = TextEditingController();
  final _sonnetModel = TextEditingController();
  final _haikuModel = TextEditingController();
  final List<_HeaderRow> _headers = [];

  late final BuiltinLinux _linux = widget.linux ?? BuiltinLinux();
  late final BuiltinProviderStore _store = BuiltinProviderStore(linux: _linux);
  late final ProviderServerModelSource _models = ProviderServerModelSource(
    linux: _linux,
    userAgent: ProviderServerScripts.userAgent(
      widget.controller.installedServerVersion ??
          widget.controller.profile?.serverVersion,
    ),
  );
  final ProviderBalanceClient _balanceClient = ProviderBalanceClient();

  ProviderProtocol _protocol = ProviderProtocol.chatCompletions;

  /// OpenAI-shaped protocols only: whether the saved entry lets OpenCode send
  /// `prompt_cache_key`. Stateless gateways reject it, so the person can turn
  /// it off without leaving Chat Completions or Responses. Chat starts off
  /// (it only sends when a package opts in); Responses starts on.
  bool _sendPromptCacheKey = false;

  /// Where the key goes. The server reads the model list and sends the test
  /// itself, so the key has to be somewhere the server can read: in the
  /// config, which only the server's own account can open. `secretFile` is
  /// kept for entries written that way before this rule.
  ProviderKeyMode _keyMode = ProviderKeyMode.plaintext;

  late final ProviderKeyRingStore _keyRingStore = ProviderKeyRingStore(
    widget.controller.store.prefs,
  );
  late final ClaudeGatewayStore _gatewayStore = ClaudeGatewayStore(
    widget.controller.store.prefs,
  );
  List<ProviderKeyRecord> _keyRing = const [];
  String? _activeKeyID;
  bool _keyRingLoading = false;
  final Map<String, String> _pendingKeySecrets = {};
  late final String? _profileID;
  late final String? _ownerProfileID;

  bool get _sameServer =>
      mounted && widget.controller.profile?.id == _profileID;
  bool get _canManageKeys => _writable && (_editing || _existsOnServer);

  /// True once this entry is in the config, whichever action put it there.
  /// The write before a model read happens on a new provider, and from then
  /// on saving is an edit of an entry that already exists.
  bool _existsOnServer = false;

  /// The key this form wrote into the config. A new provider has no
  /// [widget.editing] to read it back from, so a save that follows a write
  /// keeps it here instead of writing an entry without one.
  String? _savedKey;

  ResolvedProviderConfig? _resolved;
  List<CustomProviderModel> _listed = const [];
  final Set<String> _selected = {};

  /// True once a model read has finished, successfully or not. From then on
  /// the list on screen is the endpoint's complete answer, not a view of an
  /// older config: a save drops the models the endpoint no longer lists.
  /// Before the first read the form only knows what the config and the
  /// catalogue told it, so an ordinary edit still preserves whatever else the
  /// entry holds.
  bool _modelsRead = false;

  /// The context window each model was given, by model id.
  ///
  /// Kept beside the list rather than inside it because it survives a re-read:
  /// fetching again must not throw away a number the person typed. Zero means
  /// "not stated" — nothing is written, and the server falls back to its own
  /// 200K assumption, which is what this map exists to avoid.
  final Map<String, int> _contexts = {};
  String _query = '';
  bool _fetching = false;
  String? _fetchError;

  /// True when a failed read also removed the models the provider had stored.
  /// The list on screen is empty either way; this says the config matches it
  /// rather than waiting for a save that cannot happen without a model.
  bool _staleModelsRemoved = false;

  /// Set while a transient failure is being retried: which attempt is next and
  /// how long the wait is. Without it the button just looks stuck.
  String? _fetchNote;

  /// Where the last successful read came from, and how many models it named.
  String? _fetchInfo;

  /// Set when the base URL was rewritten to the root the model list actually
  /// answered on, so the form can say so instead of changing a field quietly.
  String? _adoptedRoot;

  /// Every request the last read made: `host/path · status`.
  List<String> _fetchTrace = const [];

  bool _saving = false;
  String? _saveError;
  ProviderWriteReceipt? _receipt;

  /// The last write, whether it came from Save, the model read or the test.
  /// Only Save turns it into [_receipt] (the "written to …" screen).
  ProviderWriteReceipt? _lastReceipt;
  bool _reloaded = false;
  bool _autoID = true;
  String? _resolveError;
  _Tab _tab = _Tab.config;
  bool _anthropicEdited = false;
  bool _testingClaude = false;
  bool _disableAttributionHeader = false;
  ClaudeGatewayProbeResult? _claudeProbe;
  String? _claudeProbeModel;

  /// Tabs that have been opened once. They stay mounted after that, so the
  /// key field is not rebuilt with a value it must not be prefilled with,
  /// and a model search survives a look at another tab.
  final Set<_Tab> _visited = {_Tab.config};

  /// The provider-level switch: local to this phone, never written to the
  /// server's config.
  bool _enabled = true;
  bool _balanceEnabled = false;
  bool _balanceLoading = false;
  ProviderBalanceReading? _balanceReading;
  String? _balanceError;

  /// True when this profile is the server the app itself runs, whose files
  /// this app may write.
  bool get _writable => looksLikeInAppServer(widget.controller.profile);

  /// True when editing an entry already in the config.
  bool get _editing => widget.editing != null;

  /// True when the id is not the person's to type: an entry already saved
  /// keeps its id, and a shipped provider keeps the one the app ships it
  /// under (so `openai` cannot become a second OpenAI beside itself).
  bool get _idLocked => _editing || widget.template != null;

  /// True when the entry already has a key somewhere; the field then shows
  /// "Saved · Replace" instead of an empty box that looks like a lost key.
  bool get _hasStoredKey {
    if (_savedKey != null) return true;
    final editing = widget.editing;
    if (editing == null) return false;
    return (editing.apiKey?.isNotEmpty ?? false) ||
        editing.secretPath != null ||
        editing.keyPlaceholder != null;
  }

  /// True when the key belongs to the server (a `{env:…}` reference or a
  /// server sign-in) and this app cannot read it.
  bool get _keyOnServer =>
      _activeKeyPath == null &&
      widget.editing?.keyMode == ProviderKeyMode.external;

  ProviderConfigFormat get _format =>
      _resolved?.format ?? ProviderConfigFormat.v2;

  /// The template this entry came from, if any: its address is what "restore
  /// default" restores.
  BuiltinProviderTemplate? get _template {
    final id = _editing ? widget.editing!.id : widget.template?.id;
    if (id == null) return widget.template;
    return providerTemplateFor(id) ?? widget.template;
  }

  String get _defaultBaseUrl => _template?.baseUrl ?? '';

  bool get _canResetBaseUrl =>
      _defaultBaseUrl.isNotEmpty && _baseUrl.text.trim() != _defaultBaseUrl;

  @override
  void initState() {
    super.initState();
    final profile = widget.controller.profile;
    _profileID = profile?.id;
    _ownerProfileID = profile == null
        ? null
        : widget.controller.store.phoneAgentOwnerProfile(profile).id;
    final editing = widget.editing;
    final template = widget.template;
    _keyMode = editing?.keyMode ?? ProviderKeyMode.plaintext;
    if (editing != null) {
      _name.text = editing.name;
      _id.text = editing.id;
      _baseUrl.text = editing.baseUrl;
      _protocol = editing.protocol;
      _sendPromptCacheKey = editing.sendPromptCacheKey;
      _listed = [
        ...editing.models,
        // The ones the entry turned off stay in the list, unticked: they are
        // what a save has to keep off, and hiding them would make the list
        // look like the provider only ever had the ticked few.
        for (final id in editing.disabledModels) CustomProviderModel(id: id),
      ];
      _selected.addAll(editing.models.map((model) => model.id));
      for (final model in editing.models) {
        if (model.contextLimit > 0) _contexts[model.id] = model.contextLimit;
      }
      _autoID = false;
      for (final header in editing.headers) {
        _headers.add(_HeaderRow(name: header.name, value: header.value));
      }
      _enabled = !widget.controller.isProviderHidden(editing.id);
      final balance = widget.controller.balanceFor(editing.id);
      if (balance != null) {
        _balanceEnabled = balance.enabled;
        _balanceUrl.text = balance.url;
        _balancePath.text = balance.resultPath;
      }
    } else if (template != null) {
      _name.text = template.name;
      _id.text = template.id;
      _baseUrl.text = template.baseUrl;
      _protocol = template.protocol;
      _sendPromptCacheKey = template.protocol == ProviderProtocol.responses;
      // A shipped provider keeps the id it is shipped under: `openai` must
      // stay `openai`, or saving it would add a second OpenAI beside the one
      // the model picker already knows.
      _autoID = false;
      final balance = template.balance;
      if (balance != null) {
        _balanceUrl.text = balance.url;
        _balancePath.text = balance.resultPath;
      }
    }
    _deriveClaudeBaseUrl();
    _id.addListener(() {
      final fixed = CustomProviderDraft.normalizeProviderId(_id.text);
      if (_id.text == fixed) return;
      // The field shows what will be saved: a typed id with a space does not
      // look accepted and then change under the person on save.
      final at = _id.selection.baseOffset;
      _id.value = TextEditingValue(
        text: fixed,
        selection: TextSelection.collapsed(offset: at.clamp(0, fixed.length)),
      );
    });
    _prepare();
    _keyRingLoading = _editing && _writable;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_loadKeyRing());
      if (mounted) unawaited(_loadClaudeGateway());
    });
  }

  Future<void> _loadKeyRing() async {
    var editing = widget.editing;
    if (editing == null && !_existsOnServer) return;
    final profileID = widget.controller.profile?.id;
    if (profileID == null || !_writable || !_sameServer) return;
    if (mounted) setState(() => _keyRingLoading = true);
    try {
      final records = await _store.readRecords(resolved: _resolved);
      if (!mounted || !_sameServer) return;
      final providerID = editing?.id ?? _draft().id;
      editing = records.records
          .where((row) => row.id == providerID)
          .firstOrNull;
      if (editing == null) {
        throw const ProviderWriteRefused('The provider configuration changed');
      }
      final loaded = await _keyRingStore.load(
        profileID: profileID,
        providerID: editing.id,
        currentPath: editing.secretPath,
        defaultName: _l10nOf(context).providerKeyDefaultName,
      );
      if (!mounted || !_sameServer) return;
      final keys = loaded.keys.toList();
      var activeID = loaded.activeID;
      _pendingKeySecrets.clear();
      // A plaintext key is shown like every other key. Its bytes stay only in
      // memory until an explicit save/key action migrates it to a private file.
      if (editing.apiKey case final secret? when secret.isNotEmpty) {
        final id = _randomKeyID();
        final path = _managedKeyPath(editing.id, id);
        final defaultName = _l10nOf(context).providerKeyDefaultName;
        var name = defaultName;
        var number = 2;
        while (keys.any(
          (key) => key.name.toLowerCase() == name.toLowerCase(),
        )) {
          name = '$defaultName ${number++}';
        }
        keys.add(ProviderKeyRecord(id: id, name: name, filePath: path));
        _pendingKeySecrets[path] = secret;
        activeID = id;
      }
      final mode = editing.keyMode;
      setState(() {
        _keyRing = keys;
        _activeKeyID = activeID;
        _keyRingLoading = false;
        _keyMode = _activeKeyID != null ? ProviderKeyMode.secretFile : mode;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _keyRingLoading = false;
          _saveError = _messageFor(error);
        });
      }
    }
  }

  void _deriveClaudeBaseUrl() {
    if (_anthropicEdited || _baseUrl.text.trim().isEmpty) return;
    if (_protocol != ProviderProtocol.anthropic) {
      _anthropicBaseUrl.clear();
      return;
    }
    try {
      _anthropicBaseUrl.text = ClaudeGatewayAddresses.derived(_baseUrl.text);
    } on FormatException {
      _anthropicBaseUrl.clear();
    }
  }

  bool get _useNativeAnthropic =>
      _protocol == ProviderProtocol.anthropic ||
      (_anthropicEdited && _anthropicBaseUrl.text.trim().isNotEmpty);

  String _normalizedAnthropicBase(String value) =>
      AgentEndpoint.claudeCodeBaseUrl(ClaudeGatewayAddresses.normalize(value));

  Future<void> _loadClaudeGateway() async {
    final ownerID = _ownerProfileID;
    if (ownerID == null || !_writable) return;
    final providerID = _editing ? widget.editing!.id : _draft().id;
    final saved = await _gatewayStore.read(
      profileID: ownerID,
      providerID: providerID,
      fallbackProfileID: _profileID,
    );
    if (!mounted || saved == null) return;
    var sameSource = false;
    try {
      sameSource =
          saved.providerBaseUrl ==
          CustomProviderDraft.normalizeBaseUrl(_baseUrl.text, _protocol);
    } on FormatException {
      sameSource = false;
    }
    if (!sameSource) return;
    final derived = ClaudeGatewayAddresses.derived(_baseUrl.text);
    setState(() {
      if (!_anthropicEdited && saved.usesNativeOverride(derived)) {
        _anthropicBaseUrl.text = saved.baseUrl;
        _anthropicEdited = true;
      }
      if (_opusModel.text.trim().isEmpty) _opusModel.text = saved.opusModel;
      if (_sonnetModel.text.trim().isEmpty) {
        _sonnetModel.text = saved.sonnetModel;
      }
      if (_haikuModel.text.trim().isEmpty) {
        _haikuModel.text = saved.haikuModel;
      }
      _disableAttributionHeader = saved.disableAttributionHeader;
    });
  }

  Future<String?> _pickClaudeProbeModel() async {
    final selected = _selected.toList();
    if (selected.length == 1) return selected.single;
    final initial = selected.isEmpty
        ? _manualModel.text.trim()
        : selected.first;
    return showKitInputDialog(
      context,
      title: _l10nOf(context).claudeGatewayProbeModelTitle,
      label: _l10nOf(context).claudeGatewayProbeModel,
      initial: initial,
      confirmLabel: _l10nOf(context).claudeGatewayTest,
      fieldKey: const ValueKey('claude-gateway-probe-model'),
      confirmKey: const ValueKey('claude-gateway-probe-model-confirm'),
    );
  }

  Future<void> _testClaudeGateway() async {
    if (_testingClaude || _saving) return;
    final l10n = _l10nOf(context);
    final model = await _pickClaudeProbeModel();
    if (!mounted || model == null || model.trim().isEmpty) return;
    final ownerID = _ownerProfileID;
    if (ownerID == null) {
      setState(() => _saveError = l10n.claudeGatewayUnknownProfile);
      return;
    }
    setState(() {
      _testingClaude = true;
      _claudeProbe = null;
      _claudeProbeModel = model.trim();
      _saveError = null;
    });
    try {
      final draft = _draft();
      final useNative = _useNativeAnthropic;
      final override = _anthropicEdited ? _anthropicBaseUrl.text.trim() : '';
      final key = await _resolveKey();
      final result = await ClaudeGatewayProbe.run(
        draft.baseUrl,
        apiKey: key,
        model: model.trim(),
        openAiProtocol: useNative ? null : draft.protocol,
        providerHeaders: draft.requestHeaderMap,
        candidates: useNative && override.isNotEmpty
            ? [_normalizedAnthropicBase(override)]
            : null,
      );
      if (!mounted ||
          _draft().baseUrl != draft.baseUrl ||
          _protocol != draft.protocol ||
          _useNativeAnthropic != useNative ||
          (_anthropicEdited ? _anthropicBaseUrl.text.trim() : '') != override) {
        return;
      }
      setState(() => _claudeProbe = result);
      if (result.success) {
        final testedModel = model.trim();
        final preference = ClaudeGatewayPreference(
          providerBaseUrl: ClaudeGatewayAddresses.normalize(draft.baseUrl),
          baseUrl: useNative
              ? result.baseUrl!
              : ClaudeGatewayAddresses.derived(draft.baseUrl),
          auth: result.auth!,
          model: testedModel,
          opusModel: _opusModel.text.trim().isEmpty
              ? testedModel
              : _opusModel.text.trim(),
          sonnetModel: _sonnetModel.text.trim().isEmpty
              ? testedModel
              : _sonnetModel.text.trim(),
          haikuModel: _haikuModel.text.trim().isEmpty
              ? testedModel
              : _haikuModel.text.trim(),
          modelDiscovery: result.modelDiscovery,
          disableAttributionHeader: _disableAttributionHeader,
          useNativeAnthropic: useNative,
        );
        await _gatewayStore.save(
          profileID: ownerID,
          providerID: draft.id,
          value: preference,
        );
        if (!mounted) return;
        setState(() {
          if (useNative && !_anthropicEdited) {
            _anthropicBaseUrl.text = result.baseUrl!;
          }
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _claudeProbe = ClaudeGatewayProbeResult(
          success: false,
          attempts: [
            ClaudeGatewayAttempt(
              baseUrl: _baseUrl.text,
              auth: ClaudeGatewayAuth.bearer,
              summary: _messageFor(error),
            ),
          ],
        );
      });
    } finally {
      if (mounted) setState(() => _testingClaude = false);
    }
  }

  Future<void> _prepare() async {
    if (!_writable) return;
    try {
      final resolved = await _store.resolve();
      if (!mounted) return;
      setState(() {
        _resolved = resolved;
        _resolveError = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _resolveError = '$error');
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _id.dispose();
    _baseUrl.dispose();
    _apiKey.dispose();
    _keyName.dispose();
    _manualModel.dispose();
    _search.dispose();
    _balanceUrl.dispose();
    _balancePath.dispose();
    _anthropicBaseUrl.dispose();
    _opusModel.dispose();
    _sonnetModel.dispose();
    _haikuModel.dispose();
    for (final row in _headers) {
      row.dispose();
    }
    super.dispose();
  }

  CustomProviderDraft _draft() {
    final typedKey = _apiKey.text.trim();
    final id = CustomProviderDraft.normalizeProviderId(
      _id.text.isEmpty ? _name.text : _id.text,
    );
    final activePath = _activeKeyPath;
    // A newly typed key becomes a named, owner-only file rather than a
    // plaintext value in the config. The same path also serves a legacy entry
    // whose key still sits in the config: writing it once replaces that value
    // with a file reference.
    final bootstrap = _keyRing.isEmpty && typedKey.isNotEmpty && _writable;
    final bootstrapPath = bootstrap ? _managedKeyPath(id, _defaultKeyID) : null;
    final editing = widget.editing;
    final keyMode = activePath != null || bootstrapPath != null
        ? ProviderKeyMode.secretFile
        : typedKey.isNotEmpty
        ? ProviderKeyMode.plaintext
        : _keyMode;
    // What the server currently serves for this id, plus whatever this form
    // has listed. The ticked set alone is not enough: a provider saved
    // before this rule existed has two entries in its config and eighty
    // models on the server, so the other seventy-eight are only known from
    // the catalogue.
    final known = <String>{
      for (final model in _listed) model.id,
      // After a model read, a custom provider's catalogue is exactly the list
      // that was just read. Old catalogue entries under this id are the stale
      // models being removed, so counting them as "known but unticked" would
      // write them back as disabled instead of deleting them. A shipped
      // provider is different: its catalogue merges models the config never
      // held, and those can only be turned off, not removed.
      if (!_modelsRead || _template != null)
        for (final model in widget.controller.catalog?.models ?? const [])
          if (model.providerID == id) model.id,
    };
    return CustomProviderDraft(
      name: _name.text,
      id: id,
      protocol: _protocol,
      baseUrl: _baseUrl.text,
      apiKey: activePath != null
          ? _pendingKeySecrets[activePath]
          : typedKey.isNotEmpty
          ? typedKey
          : keyMode == ProviderKeyMode.plaintext
          ? editing?.apiKey ?? _savedKey
          : null,
      keyMode: keyMode,
      keyPlaceholder: editing?.keyPlaceholder,
      keyFile: activePath ?? bootstrapPath ?? editing?.secretPath,
      models: [
        for (final modelID in _selected)
          _withWindow(
            _listed.firstWhere(
              (model) => model.id == modelID,
              orElse: () => CustomProviderModel(id: modelID),
            ),
          ),
      ],
      // Everything the server knows and the person did not tick. The config
      // merges onto the server's own catalogue, so leaving these out of the
      // entry would leave them enabled on the server — the "I saved two
      // models and still see eighty" that made this form look broken.
      disabledModelIDs: [
        for (final modelID in known)
          if (!_selected.contains(modelID)) modelID,
      ],
      headers: [
        for (final row in _headers)
          CustomProviderHeader(name: row.name.text, value: row.value.text),
      ],
      sendPromptCacheKey: _sendPromptCacheKey,
      // The read is authoritative: whatever the endpoint left out goes away
      // instead of lingering as an enabled model in the config.
      replaceModels: _modelsRead,
    );
  }

  /// Headers for the app's own requests (model list, probes, balance). The
  /// sanitised map, not the raw one: a value this platform cannot send must
  /// not turn every call into a format error.
  Map<String, String> _headerMap() => _draft().requestHeaderMap;

  /// The key for the app's own requests: what was just typed, else what the
  /// entry already has (a value in the config, or a file this app can read).
  Future<String> _resolveKey() async {
    final typed = _apiKey.text.trim();
    if (typed.isNotEmpty) return typed;
    final editing = widget.editing;
    final path = _activeKeyPath ?? editing?.secretPath;
    if (path != null) {
      final pending = _pendingKeySecrets[path];
      if (pending != null) return pending;
      final key = await _store.readSecret(path);
      if (key != null) return key;
    }
    return editing?.apiKey ?? _savedKey ?? '';
  }

  String? get _activeKeyPath {
    final id = _activeKeyID;
    if (id == null) return null;
    for (final key in _keyRing) {
      if (key.id == id) return key.filePath;
    }
    return null;
  }

  final String _defaultKeyID = _randomKeyID();

  static String _randomKeyID() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  static String _managedKeyPath(String providerID, String keyID) =>
      '/root/.secrets/opencode-plus/$providerID/$keyID.key';

  Future<void> _saveKeyMetadata(
    String providerID,
    List<ProviderKeyRecord> keys,
    String? activeID,
  ) async {
    if (!_sameServer || !_writable || _profileID == null) {
      throw const ProviderWriteRefused('The selected server changed');
    }
    await _keyRingStore.save(
      profileID: _profileID,
      providerID: providerID,
      keys: keys,
      activeID: activeID,
    );
  }

  /// The snippet to show and to copy. Null until the form says enough to
  /// produce one — a preview of half a provider teaches nothing. Empty when
  /// the form is not ready yet.
  String? get _previewText {
    if (!_formReady) return '';
    try {
      return const JsonEncoder.withIndent('  ')
          .convert(_draft().toDocument(_format));
    } catch (_) {
      return null;
    }
  }

  bool get _formReady =>
      _name.text.trim().isNotEmpty &&
      _baseUrl.text.trim().isNotEmpty &&
      _selected.isNotEmpty;

  /// Reads the endpoint's model list — from the server, with the entry this
  /// form just wrote.
  ///
  /// The order is the whole point. The server asks the endpoint with the
  /// address, key and headers in its own config and with its own identity, so
  /// the entry is written and reloaded first; the phone never opens a
  /// connection to a provider.
  ///
  /// The read replaces the provider's models, it does not add to them: a list
  /// the endpoint no longer serves would otherwise stay enabled forever. That
  /// includes a read that failed — the old list is no longer evidence of what
  /// the provider offers — so the entry is written again with its models
  /// removed and the next read can rebuild it.
  Future<void> _fetchModels() async {
    if (_fetching || _saving) return;
    final l10n = _l10nOf(context);
    if (_baseUrl.text.trim().isEmpty) {
      setState(() => _fetchError = l10n.providerModelsConfigFirst);
      return;
    }
    if (!_writable) {
      setState(() => _fetchError = l10n.providerAddCopyOnly);
      return;
    }
    setState(() {
      _fetching = true;
      _fetchError = null;
      _fetchInfo = null;
      _fetchNote = null;
      _adoptedRoot = null;
      _staleModelsRemoved = false;
      _fetchTrace = const [];
    });
    final resolved = _resolved;
    if (!await _writeConfig(requireModels: false)) {
      if (!mounted) return;
      setState(() {
        _fetching = false;
        _fetchError = _saveError;
      });
      return;
    }
    final written = _resolved ?? resolved;
    try {
      if (written == null) {
        throw const ProviderModelFetchFailure(
          'The server\u2019s configuration could not be found',
          kind: ProviderModelFetchKind.serverUnavailable,
        );
      }
      final listing = await readProviderModelsWithRetry(
        () => _models.fetch(
          configPath: _store.pathOf(written),
          providerID: _draft().id,
          baseUrl: CustomProviderDraft.normalizeBaseUrl(
            _baseUrl.text,
            _protocol,
          ),
          protocol: _protocol,
          onTrace: (trace) {
            if (!mounted) return;
            setState(() => _fetchTrace = trace);
          },
        ),
        onRetry: (attempt, pause) {
          if (!mounted) return;
          setState(() {
            _fetchNote = l10n.providerModelsRetrying(attempt, pause.inSeconds);
          });
        },
      );
      if (!mounted) return;
      final adopted = _adoptListedRoot(listing.url);
      setState(() {
        final listedBefore = {for (final model in _listed) model.id};
        _listed = listing.models;
        _modelsRead = true;
        // What the endpoint says its models hold, for the ones the person has
        // not given a number of their own. A gateway that states it saves
        // typing; one that does not leaves the field empty on purpose.
        for (final model in listing.models) {
          if ((_contexts[model.id] ?? 0) <= 0 && model.contextLimit > 0) {
            _contexts[model.id] = model.contextLimit;
          }
        }
        // The read is the new list, so the ticks follow it: ids the endpoint
        // no longer names go away, and a model it just introduced is on — a
        // refresh is how a new model becomes usable. A model that was already
        // there keeps the tick or untick the person gave it.
        final offered = {for (final model in listing.models) model.id};
        _selected.removeWhere((id) => !offered.contains(id));
        _selected.addAll(offered.difference(listedBefore));
        _adoptedRoot = adopted;
        _fetchInfo = _l10nOf(context)
            .providerModelsFrom(listing.url.toString(), listing.models.length);
      });
      await _finishFetch();
    } on ProviderModelFetchFailure catch (error) {
      if (!mounted) return;
      await _discardStoredModels(_describeFailure(error), trace: error.trace);
    } catch (error) {
      if (!mounted) return;
      await _discardStoredModels('$error');
    }
  }

  /// Writes the list the read just produced, so the old entries leave the
  /// config even if the person closes the form without pressing Save.
  Future<void> _finishFetch() async {
    final applied = await _writeConfig(requireModels: false);
    if (!mounted) return;
    setState(() {
      _fetching = false;
      _fetchNote = null;
      _staleModelsRemoved = applied && _listed.isEmpty;
    });
    if (applied && _reloaded) unawaited(widget.controller.refreshCatalog());
  }

  /// A read that failed still ends the old list's authority.
  ///
  /// The provider may have changed what it serves, and ids that no longer
  /// exist are exactly the ones that fail when used. Keeping them because the
  /// read happened to fail is how a picker ends up full of models that all
  /// refuse. The provider entry stays; only its model list is removed, so
  /// fetching again is enough to rebuild it.
  Future<void> _discardStoredModels(
    String reason, {
    List<String> trace = const [],
  }) async {
    setState(() {
      _listed = const [];
      _selected.clear();
      _modelsRead = true;
      _fetchError = reason;
      _fetchTrace = trace;
      _fetchNote = null;
      _fetchInfo = null;
      _adoptedRoot = null;
    });
    await _finishFetch();
  }

  /// The failure in the form's language, not the domain's English fallback.
  String _describeFailure(ProviderModelFetchFailure error) {
    final l10n = _l10nOf(context);
    final status = error.statusCode ?? 0;
    return switch (error.kind) {
      ProviderModelFetchKind.badUrl => l10n.providerModelsFetchBadUrl,
      ProviderModelFetchKind.missingKey => l10n.providerModelsFetchNoKey,
      ProviderModelFetchKind.refusedKey => l10n.providerModelsFetchRefused(
        status,
      ),
      ProviderModelFetchKind.notFound => l10n.providerModelsFetchNotFound(
        error.path ?? '',
      ),
      ProviderModelFetchKind.notJson => l10n.providerModelsFetchNotJson,
      ProviderModelFetchKind.emptyList => l10n.providerModelsFetchEmpty,
      ProviderModelFetchKind.timeout => l10n.providerModelsFetchTimeout,
      ProviderModelFetchKind.network => l10n.providerModelsFetchNetwork,
      ProviderModelFetchKind.tls => [
        l10n.providerModelsFetchTls,
        if (error.trustWasPinned) l10n.providerTlsChanged,
        _tlsReason(l10n, error.tlsProblem),
      ].join(' '),
      ProviderModelFetchKind.serverError => l10n.providerModelsFetchServer(
        status,
      ),
      ProviderModelFetchKind.serverUnavailable =>
        l10n.providerModelsFetchServerDown(error.message),
      ProviderModelFetchKind.notConfigured =>
        l10n.providerModelsFetchNotConfigured,
      ProviderModelFetchKind.unknown => error.message,
    };
  }

  String _tlsReason(AppLocalizations l10n, ProviderTlsProblem? problem) =>
      switch (problem) {
        ProviderTlsProblem.selfSigned => l10n.providerTlsSelfSigned,
        ProviderTlsProblem.unknownIssuer => l10n.providerTlsUnknownIssuer,
        ProviderTlsProblem.expired => l10n.providerTlsExpired,
        ProviderTlsProblem.notYetValid => l10n.providerTlsNotYetValid,
        ProviderTlsProblem.hostnameMismatch => l10n.providerTlsHostname,
        ProviderTlsProblem.other || null => l10n.providerTlsOther,
      };

  /// The fingerprint this address was trusted with, if any.
  String? _trustedFingerprintFor(String baseUrl) =>
      widget.controller.providerTrustFor(providerOrigin(baseUrl));

  /// A stored fingerprint in the same readable grouping the trust sheet uses.
  String _displayFingerprint(String fingerprint) =>
      RegExp(r'.{2}')
          .allMatches(fingerprint.toUpperCase())
          .map((match) => match.group(0))
          .join(':');

  Future<void> _revokeTrust() async {
    final base = CustomProviderDraft.normalizeBaseUrl(_baseUrl.text, _protocol);
    await widget.controller.setProviderTrust(providerOrigin(base), null);
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(_l10nOf(context).providerTlsRevoked)),
    );
  }

  /// The models tab is where a list belongs, so the action on the
  /// configuration tab only opens it and starts the read: the same request,
  /// in the place a person looks first.
  void _fetchFromConfigTab() {
    setState(() {
      _tab = _Tab.models;
      _visited.add(_Tab.models);
    });
    unawaited(_fetchModels());
  }

  /// The base URL the model list proved is the right one. The chat request
  /// appends to this field, so the address a list answered on is the address
  /// to send messages to.
  String? _adoptListedRoot(Uri listed) {
    final adopted = CustomProviderDraft.adoptModelRoot(
      _baseUrl.text,
      listed,
      _protocol,
    );
    if (adopted != null) _baseUrl.text = adopted;
    return adopted;
  }

  /// Writes this form into the server's config and reloads it once.
  ///
  /// Returns false with [_saveError] set. Save, the model read and the test
  /// all start here: the server is what reads models and sends messages, so
  /// the entry has to be on disk — with the key in it — before any of them
  /// can run. Nothing in this flow falls back to a request from the phone.
  Future<bool> _writeConfig({required bool requireModels}) async {
    if (_saving || _keyRingLoading || !_sameServer) return false;
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      final draft = _draft();
      draft.validate(requireModels: requireModels);
      final bootstrap =
          _keyRing.isEmpty &&
          draft.hasKey &&
          draft.keyMode == ProviderKeyMode.secretFile;
      final keys = bootstrap
          ? [
              ProviderKeyRecord(
                id: _defaultKeyID,
                name: _keyName.text.trim().isEmpty
                    ? _l10nOf(context).providerKeyDefaultName
                    : _keyName.text.trim(),
                filePath: draft.secretPath!,
              ),
            ]
          : _keyRing;
      final activeID = bootstrap ? _defaultKeyID : _activeKeyID;
      final resolved = _resolved ?? await _store.resolve();
      final receipt = await _store.save(
        draft,
        resolved: resolved,
        // The write before a model read puts a new entry on disk, so every
        // later save is an edit of an entry that already exists.
        replace: _editing || _existsOnServer,
        requireModels: requireModels,
        beforeConfigWrite: () async {
          if (!_sameServer) {
            throw const ProviderWriteRefused('The selected server changed');
          }
          if (keys.isNotEmpty) await _saveKeyMetadata(draft.id, keys, activeID);
        },
      );
      if (!_sameServer) return false;
      // Update the saved identity before awaiting reload so a retry cannot
      // attempt a second create, or write the original plaintext key back.
      setState(() {
        _resolved = resolved;
        _existsOnServer = true;
        _keyRing = keys;
        _activeKeyID = activeID;
        if (draft.keyMode == ProviderKeyMode.secretFile) {
          _keyMode = ProviderKeyMode.secretFile;
          _pendingKeySecrets.remove(draft.secretPath);
          _apiKey.clear();
          _savedKey = null;
        } else if (draft.hasKey) {
          _savedKey = draft.apiKey;
        }
      });
      final reloaded = await _tryReload();
      if (!mounted) return false;
      setState(() {
        _resolved = resolved;
        _existsOnServer = true;
        _lastReceipt = receipt;
        _reloaded = reloaded;
        _saving = false;
      });
      return true;
    } catch (error) {
      if (!mounted) return false;
      setState(() {
        _saveError = error is ProviderWriteRefused
            ? _refusedMessage(error)
            : _messageFor(error);
        _saving = false;
      });
      // A refusal may mean the file changed outside the app: re-read it so
      // the next attempt merges into what is actually there.
      if (error is ProviderWriteRefused) _prepare();
      return false;
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!await _writeConfig(requireModels: true)) return;
    final draft = _draft();
    try {
      // The provider-level switch and the balance endpoint are local
      // preferences, not part of the config: save them beside the entry.
      await widget.controller.setProviderHidden(draft.id, !_enabled);
      await widget.controller.setBalance(
        draft.id,
        ProviderBalance(
          enabled: _balanceEnabled,
          url: _balanceUrl.text.trim(),
          resultPath: _balancePath.text.trim(),
        ),
      );
      // The same ticks, for this phone's picker: the config entry is what the
      // server reads, this is what the app reads. Saving them together means
      // an entry the server never picks up still changes which models the
      // picker offers.
      await widget.controller.setModelsEnabled(
        draft.id,
        enabled: [for (final model in draft.models) model.id],
        disabled: draft.effectiveDisabledModelIDs,
      );
      if (_protocol != ProviderProtocol.google && draft.models.isNotEmpty) {
        final ownerID = _ownerProfileID;
        if (ownerID != null) {
          final probe = _claudeProbe;
          final previous = await _gatewayStore.read(
            profileID: ownerID,
            providerID: draft.id,
            fallbackProfileID: _profileID,
          );
          final useNative = _useNativeAnthropic;
          final base = _anthropicBaseUrl.text.trim().isEmpty
              ? ClaudeGatewayAddresses.derived(draft.baseUrl)
              : _normalizedAnthropicBase(_anthropicBaseUrl.text);
          final nativeProbe =
              useNative && probe?.success == true && !probe!.translated;
          final sameRoute =
              previous?.providerBaseUrl ==
                  ClaudeGatewayAddresses.normalize(draft.baseUrl) &&
              previous?.baseUrl == base;
          final probedModel = _claudeProbeModel;
          final model = probe?.success == true && probedModel != null
              ? probedModel
              : draft.models.first.id;
          await _gatewayStore.save(
            profileID: ownerID,
            providerID: draft.id,
            value: ClaudeGatewayPreference(
              providerBaseUrl: ClaudeGatewayAddresses.normalize(draft.baseUrl),
              baseUrl: nativeProbe ? probe.baseUrl! : base,
              auth: nativeProbe
                  ? probe.auth!
                  : (sameRoute ? previous?.auth : null) ??
                        ClaudeGatewayAuth.bearer,
              model: model,
              opusModel: _opusModel.text.trim().isEmpty
                  ? model
                  : _opusModel.text.trim(),
              sonnetModel: _sonnetModel.text.trim().isEmpty
                  ? model
                  : _sonnetModel.text.trim(),
              haikuModel: _haikuModel.text.trim().isEmpty
                  ? model
                  : _haikuModel.text.trim(),
              modelDiscovery: nativeProbe
                  ? probe.modelDiscovery
                  : (useNative && sameRoute
                            ? previous?.modelDiscovery
                            : null) ??
                        false,
              disableAttributionHeader: _disableAttributionHeader,
              useNativeAnthropic: useNative,
            ),
          );
        }
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _saveError = _messageFor(error));
    }
    if (!mounted) return;
    // The reload re-reads the config, but the catalogue the app shows is its
    // own snapshot: without this the picker keeps the pre-save list until it
    // goes stale, which reads as "the change did nothing".
    if (_reloaded) unawaited(widget.controller.refreshCatalog());
    setState(() => _receipt = _lastReceipt);
  }

  Future<void> _delete() async {
    final editing = widget.editing;
    if (editing == null || _saving || !_sameServer || !_writable) return;
    final l10n = _l10nOf(context);
    final agreed = await showKitConfirm(
      context,
      title: l10n.providerManageDeleteTitle(editing.name),
      body: l10n.providerManageDeleteBody,
      confirmLabel: l10n.providerManageDelete,
      kind: KitConfirmKind.destructive,
      icon: AppIconography.delete,
      confirmKey: const ValueKey('provider-detail-delete-confirm'),
    );
    if (!agreed || !_sameServer) return;
    setState(() => _saving = true);
    try {
      final resolved = _resolved ?? await _store.resolve();
      final profileID = widget.controller.profile?.id;
      final keyRing = profileID == null
          ? const <ProviderKeyRecord>[]
          : (await _keyRingStore.load(
              profileID: profileID,
              providerID: editing.id,
              currentPath: editing.secretPath,
            )).keys;
      await _store.remove(editing.id, resolved: resolved);
      await _store.removeProviderKeyFiles(editing.id, [
        for (final key in keyRing) key.filePath,
        ?editing.secretPath,
      ]);
      final ownerID = _ownerProfileID;
      if (ownerID != null) {
        await _gatewayStore.delete(
          profileID: ownerID,
          providerID: editing.id,
          fallbackProfileID: profileID,
        );
      }
      if (profileID != null) {
        try {
          await _keyRingStore.save(
            profileID: profileID,
            providerID: editing.id,
            keys: const [],
            activeID: null,
          );
        } catch (_) {
          // The provider is gone; stale display names cannot point at a key
          // the provider does not have.
        }
      }
      await widget.controller.setProviderHidden(editing.id, false);
      await widget.controller.setBalance(editing.id, const ProviderBalance());
      if (profileID != null && providerTemplateFor(editing.id) != null) {
        await ProviderVisibilityStore(widget.controller.store.prefs)
            .hide(profileID, editing.id);
      }
      final reloaded = await _tryReload();
      if (_sameServer && reloaded) await widget.controller.refreshCatalog();
      if (!mounted) return;
      if (!reloaded) _say(l10n.providerKeyReloadNeeded);
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveError = '$error';
      });
    }
  }

  /// v2 can reload its configuration without dropping the process, so a new
  /// provider appears without disconnecting. An older server answers 404 and
  /// the confirmation says to restart instead.
  Future<bool> _tryReload() async {
    if (!_sameServer) return false;
    final profile = widget.controller.profile;
    if (profile == null) return false;
    // The server's own trust rules, not a bare client: a remote server with a
    // certificate the person verified would otherwise fail here and turn a
    // working reload into "restart the server".
    return reloadServerConfig(
      baseUrl: profile.baseUrl,
      password: profile.password,
      username: profile.username.isEmpty ? 'opencode' : profile.username,
      cleartextConfirmedOrigin: profile.cleartextConfirmedOrigin,
      certificatePinSha256: profile.certificatePinSha256,
      directory: widget.controller.directory,
      workspace: widget.controller.workspace,
    );
  }

  String _refusedMessage(ProviderWriteRefused error) {
    final l10n = _l10nOf(context);
    if (error.reason == 'jsonc') return l10n.providerAddWithComments;
    if (error.reason == 'merge' && '$error'.contains('already exists')) {
      return l10n.providerAddExists;
    }
    return error.message;
  }

  String _messageFor(Object error) {
    final text = '$error';
    if (text.contains('already exists')) {
      return _l10nOf(context).providerAddExists;
    }
    if (text.contains('comments')) {
      return _l10nOf(context).providerAddWithComments;
    }
    return text;
  }

  void _toggle(String id, bool on) {
    setState(() {
      if (on) {
        _selected.add(id);
      } else {
        _selected.remove(id);
      }
    });
  }

  void _addManualModel() {
    final id = _manualModel.text.trim();
    if (id.isEmpty) return;
    setState(() {
      if (!_listed.any((model) => model.id == id)) {
        _listed = [..._listed, CustomProviderModel(id: id)];
      }
      _selected.add(id);
      _manualModel.clear();
    });
  }

  /// The windows worth one tap. Anything larger, or odd, goes through the
  /// dialog on the row.
  static const _contextPresets = <int>[128000, 200000, 256000, 400000, 1000000];

  /// `200000` as people say it: `200K`, `1M`. Zero is the server's own
  /// assumption, spelled out rather than left blank.
  String _windowLabel(AppLocalizations l10n, int tokens) {
    if (tokens <= 0) return l10n.providerModelsContextUnset;
    if (tokens % 1000000 == 0) return '${tokens ~/ 1000000}M';
    if (tokens % 1000 == 0) return '${tokens ~/ 1000}K';
    return '$tokens';
  }

  /// The model as it will be saved: with the window this form gave it, or the
  /// one the endpoint stated, or none at all.
  CustomProviderModel _withWindow(CustomProviderModel model) {
    final window = _contexts[model.id] ?? model.contextLimit;
    return window > 0 ? model.withContext(window) : model;
  }

  /// The window to show on a row: what this form set, else what the endpoint
  /// stated, else nothing.
  int _windowOf(CustomProviderModel model) =>
      _contexts[model.id] ?? model.contextLimit;

  void _setWindow(String modelID, int window) {
    setState(() {
      if (window > 0) {
        _contexts[modelID] = window;
      } else {
        _contexts.remove(modelID);
      }
    });
  }

  /// One number for every ticked model: the quick way out of "all of them say
  /// 200K".
  void _setWindowForSelected(int window) {
    setState(() {
      for (final id in _selected) {
        if (window > 0) {
          _contexts[id] = window;
        } else {
          _contexts.remove(id);
        }
      }
    });
  }

  Future<void> _editWindow(CustomProviderModel model) async {
    final l10n = _l10nOf(context);
    final current = _windowOf(model);
    final typed = await showKitInputDialog(
      context,
      title: l10n.providerModelsContextTitle,
      label: l10n.providerModelsContextField,
      hint: l10n.providerModelsContextFieldHint,
      helper: l10n.providerModelsContextHelper,
      confirmLabel: l10n.commonSave,
      initial: current > 0 ? '$current' : '',
      kind: KitFieldKind.number,
      maxLength: 9,
      dialogKey: const ValueKey('custom-provider-window-dialog'),
      fieldKey: const ValueKey('custom-provider-window-field'),
      confirmKey: const ValueKey('custom-provider-window-confirm'),
      validate: (value) {
        final window = int.tryParse(value.trim().replaceAll(',', '')) ?? 0;
        if (window <= 0) return null; // empty or 0 clears it
        if (window < 1024) return l10n.providerModelsContextTooSmall;
        if (window > 20000000) return l10n.providerModelsContextTooLarge;
        return null;
      },
    );
    if (typed == null || !mounted) return;
    _setWindow(model.id, int.tryParse(typed.trim().replaceAll(',', '')) ?? 0);
  }

  void _addHeader() {
    setState(() => _headers.add(_HeaderRow()));
  }

  void _removeHeader(_HeaderRow row) {
    setState(() => _headers.remove(row));
    row.dispose();
  }

  void _switchProtocol(ProviderProtocol next) {
    if (next == _protocol) return;
    final switched = _draft().switchProtocol(next);
    setState(() {
      _protocol = next;
      _sendPromptCacheKey = next == ProviderProtocol.responses;
      _baseUrl.text = switched.baseUrl;
      _deriveClaudeBaseUrl();
      _fetchError = null;
      _claudeProbe = null;
      _claudeProbeModel = null;
    });
  }

  Future<void> _pickHeaderPreset(_HeaderRow row) async {
    final l10n = _l10nOf(context);
    final chosen = await showKitSheet<String>(
      context,
      title: l10n.providerHeadersPresets,
      itemCount: providerHeaderPresets.length,
      itemBuilder: (sheetContext, index) {
        final name = providerHeaderPresets[index];
        return KitRow(
          title: name,
          onTap: () => Navigator.of(sheetContext).pop(name),
        );
      },
    );
    if (chosen == null || !mounted) return;
    setState(() => row.name.text = chosen);
  }

  Future<void> _queryBalance() async {
    if (_balanceLoading) return;
    setState(() {
      _balanceLoading = true;
      _balanceError = null;
      _balanceReading = null;
    });
    try {
      final key = await _resolveKey();
      final base = CustomProviderDraft.normalizeBaseUrl(
        _baseUrl.text,
        _protocol,
      );
      final reading = await _balanceClient.fetch(
        balance: ProviderBalance(
          enabled: true,
          url: _balanceUrl.text,
          resultPath: _balancePath.text,
        ),
        baseUrl: base,
        apiKey: key,
        headers: _headerMap(),
        trustedFingerprint: _trustedFingerprintFor(base),
      );
      if (!mounted) return;
      setState(() {
        _balanceReading = reading;
        _balanceLoading = false;
      });
    } on ProviderBalanceFailure catch (error) {
      if (!mounted) return;
      setState(() {
        _balanceError = error.message;
        _balanceLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _balanceError = '$error';
        _balanceLoading = false;
      });
    }
  }

  /// Opens the real test: the server opens a session with this model, sends
  /// one message and deletes the session again.
  ///
  /// The entry is written first, for the same reason the model read is: the
  /// server can only test what its config holds.
  Future<void> _testNow() async {
    final models = _selected.toList();
    if (models.isEmpty || _saving) return;
    final l10n = _l10nOf(context);
    if (!_writable) {
      setState(() => _saveError = l10n.providerProbeServerOnly);
      return;
    }
    if (!await _writeConfig(requireModels: true)) return;
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ProviderTestScreen(
          controller: widget.controller,
          providerID: _draft().id,
          providerName: _name.text.trim().isEmpty
              ? _id.text.trim()
              : _name.text.trim(),
          models: models,
          autoRun: true,
        ),
      ),
    );
  }

  Future<void> _persistLegacyKeys() async {
    final providerID = _draft().id;
    for (final key in _keyRing) {
      final secret = _pendingKeySecrets[key.filePath];
      if (secret == null) continue;
      await _store.saveNamedKey(
        providerID: providerID,
        keyID: key.id,
        name: key.name,
        secret: secret,
        activeKeyID: _activeKeyID,
        keys: _keyRing.where((item) => item.id != key.id).toList(),
        resolved: _resolved,
        beforeConfigWrite: () =>
            _saveKeyMetadata(providerID, _keyRing, _activeKeyID),
      );
      _pendingKeySecrets.remove(key.filePath);
    }
  }

  String? _keyNameError(String value, {String? replacingID}) {
    final name = value.trim();
    if (name.isEmpty) return _l10nOf(context).providerKeyNameRequired;
    if (_keyRing.any(
      (key) =>
          key.id != replacingID && key.name.toLowerCase() == name.toLowerCase(),
    )) {
      return _l10nOf(context).providerKeyNameExists;
    }
    return null;
  }

  void _keyFailure(Object error) {
    if (!mounted) return;
    setState(() {
      _saving = false;
      _saveError = _messageFor(error);
    });
    // A file or metadata write may have succeeded before activation failed.
    // The active path in the actual config is the only source of truth.
    if (_sameServer) unawaited(_loadKeyRing());
  }

  Future<void> _addNamedKey() async {
    if (!_canManageKeys || _saving || _keyRingLoading || !_sameServer) return;
    final l10n = _l10nOf(context);
    final name = await showKitInputDialog(
      context,
      title: l10n.providerKeyAdd,
      label: l10n.providerKeyName,
      confirmLabel: l10n.providerAddSave,
      hint: l10n.providerKeyNameHint,
      maxLength: 80,
      validate: _keyNameError,
      fieldKey: const ValueKey('provider-key-name-field'),
      confirmKey: const ValueKey('provider-key-name-confirm'),
    );
    if (!mounted || !_sameServer || name == null || name.trim().isEmpty) return;
    final secret = await showKitInputDialog(
      context,
      title: name.trim(),
      label: l10n.providerKeySecret,
      confirmLabel: l10n.providerAddSave,
      kind: KitFieldKind.secret,
      helper: l10n.providerKeySecretHint,
      validate: (value) =>
          value.trim().isEmpty ? l10n.providerKeySecretRequired : null,
      fieldKey: const ValueKey('provider-key-secret-field'),
      confirmKey: const ValueKey('provider-key-secret-confirm'),
    );
    if (!_sameServer || secret == null || secret.trim().isEmpty) return;
    final providerID = _draft().id;
    final keyID = _randomKeyID();
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      await _persistLegacyKeys();
      final path = _managedKeyPath(providerID, keyID);
      final next = [
        ..._keyRing,
        ProviderKeyRecord(id: keyID, name: name.trim(), filePath: path),
      ];
      final receipt = await _store.saveNamedKey(
        providerID: providerID,
        keyID: keyID,
        name: name,
        secret: secret,
        activeKeyID: null,
        keys: _keyRing,
        resolved: _resolved,
        beforeConfigWrite: () => _saveKeyMetadata(providerID, next, keyID),
      );
      if (!_sameServer) return;
      setState(() {
        _keyRing = next;
        _activeKeyID = keyID;
        _keyMode = ProviderKeyMode.secretFile;
        _apiKey.clear();
      });
      final reloaded = await _tryReload();
      if (!mounted) return;
      setState(() {
        _keyRing = List.unmodifiable(next);
        _activeKeyID = keyID;
        _keyMode = ProviderKeyMode.secretFile;
        _apiKey.clear();
        _lastReceipt = receipt;
        _reloaded = reloaded;
        _saving = false;
      });
      _say(
        reloaded
            ? l10n.providerKeyAdded(name.trim())
            : l10n.providerKeyReloadNeeded,
      );
    } catch (error) {
      _keyFailure(error);
    }
  }

  Future<void> _useNamedKey(ProviderKeyRecord key) async {
    if (!_canManageKeys ||
        _saving ||
        _keyRingLoading ||
        !_sameServer ||
        key.id == _activeKeyID) {
      return;
    }
    final providerID = _draft().id;
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      await _persistLegacyKeys();
      final value = await _store.readSecret(key.filePath);
      if (value == null || value.isEmpty) {
        throw const ProviderWriteRefused(
          'The saved key file is missing or empty',
        );
      }
      final receipt = await _store.updateNamedKeys(
        providerID: providerID,
        keys: _keyRing,
        activeKeyID: key.id,
        resolved: _resolved,
        beforeConfigWrite: () => _saveKeyMetadata(providerID, _keyRing, key.id),
      );
      if (!_sameServer) return;
      setState(() {
        _activeKeyID = key.id;
        _keyMode = ProviderKeyMode.secretFile;
      });
      final reloaded = await _tryReload();
      if (!mounted) return;
      setState(() {
        _activeKeyID = key.id;
        _keyMode = ProviderKeyMode.secretFile;
        _apiKey.clear();
        _lastReceipt = receipt;
        _reloaded = reloaded;
        _saving = false;
      });
      if (!reloaded) _say(_l10nOf(context).providerKeyReloadNeeded);
    } catch (error) {
      _keyFailure(error);
    }
  }

  Future<void> _renameNamedKey(ProviderKeyRecord key) async {
    if (!_canManageKeys || _saving || _keyRingLoading || !_sameServer) return;
    final l10n = _l10nOf(context);
    final name = await showKitInputDialog(
      context,
      title: l10n.providerKeyRename,
      label: l10n.providerKeyName,
      initial: key.name,
      maxLength: 80,
      confirmLabel: l10n.providerManageEdit,
      validate: (value) => _keyNameError(value, replacingID: key.id),
      fieldKey: const ValueKey('provider-key-rename-field'),
      confirmKey: const ValueKey('provider-key-rename-confirm'),
    );
    if (!_sameServer ||
        name == null ||
        name.trim().isEmpty ||
        name.trim() == key.name) {
      return;
    }
    final providerID = _draft().id;
    final next = [
      for (final item in _keyRing)
        item.id == key.id
            ? ProviderKeyRecord(
                id: item.id,
                name: name.trim(),
                filePath: item.filePath,
              )
            : item,
    ];
    setState(() => _saving = true);
    try {
      await _persistLegacyKeys();
      // Names are UI metadata only: do not reselect a key, reload the server
      // or rewrite any of the provider's model settings when renaming.
      await _saveKeyMetadata(providerID, next, _activeKeyID);
      if (!mounted) return;
      setState(() {
        _keyRing = List.unmodifiable(next);
        _saving = false;
      });
      _say(l10n.providerKeyRenamed(name.trim()));
    } catch (error) {
      _keyFailure(error);
    }
  }

  Future<void> _removeNamedKey(ProviderKeyRecord key) async {
    if (!_canManageKeys || _saving || _keyRingLoading || !_sameServer) return;
    final l10n = _l10nOf(context);
    if (_keyRing.length <= 1) {
      _say(l10n.providerKeyCannotDeleteLast);
      return;
    }
    if (key.id == _activeKeyID) {
      _say(l10n.providerKeyCannotDeleteActive);
      return;
    }
    final agreed = await showKitConfirm(
      context,
      title: l10n.providerKeyDeleteTitle(key.name),
      body: l10n.providerKeyDeleteBody,
      confirmLabel: l10n.providerManageDelete,
      kind: KitConfirmKind.destructive,
      icon: AppIconography.delete,
      confirmKey: const ValueKey('provider-key-delete-confirm'),
    );
    if (!agreed || !_sameServer || _activeKeyID == null) return;
    final providerID = _draft().id;
    final next = _keyRing.where((item) => item.id != key.id).toList();
    setState(() => _saving = true);
    try {
      final receipt = await _store.removeNamedKey(
        providerID: providerID,
        keyID: key.id,
        remaining: next,
        activeKeyID: _activeKeyID!,
        removedPath: key.filePath,
        resolved: _resolved,
        beforeDelete: () => _saveKeyMetadata(providerID, next, _activeKeyID),
      );
      if (!mounted) return;
      setState(() {
        _keyRing = List.unmodifiable(next);
        _lastReceipt = receipt;
        _saving = false;
      });
      _say(
        receipt.keyFileRetained
            ? l10n.providerKeyFileRetained
            : l10n.providerKeyDeleted(key.name),
      );
    } catch (error) {
      _keyFailure(error);
    }
  }

  Future<void> _switchKeyFromModel() async {
    if (_saving || _keyRingLoading || !_sameServer || !_canManageKeys) return;
    // Loading the chooser does not write. Re-read afterward even on failure:
    // migration may have saved the old key before activation was refused.
    setState(() => _saving = true);
    try {
      final changed = await showProviderKeySwitch(
        context,
        controller: widget.controller,
        providerID: _draft().id,
        linux: _linux,
      );
      if (_sameServer) {
        if (changed) _apiKey.clear();
        await _loadKeyRing();
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _say(String message) {
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _copySnippet() async {
    final text = _previewText;
    if (text == null || text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(_l10nOf(context).providerAddCopy)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = _l10nOf(context);
    if (_receipt != null) return _savedScreen(context, l10n);
    final canSave =
        _writable && _formReady && !_saving && !_keyRingLoading && _sameServer;
    return KitScreen(
      width: KitScreenWidth.list,
      topBar: KitTopBar(
        // Named as soon as it has a name: a shipped provider opens titled
        // "OpenAI", not "Add a provider", because that is what is being
        // configured.
        title: _name.text.trim().isNotEmpty
            ? _name.text.trim()
            : (_editing ? l10n.providerEditTitle : l10n.providerAddTitle),
        subtitle: widget.controller.profile?.name,
        actions: [
          KitAction(
            key: const ValueKey('provider-detail-test-top'),
            label: l10n.providerEditTest,
            icon: AppIconography.play,
            onPressed: _selected.isEmpty ? null : _testNow,
            disabledReason: l10n.providerAddNeedModels,
          ),
        ],
      ),
      status: _saving
          ? KitStatus(
              kind: KitStatusKind.work,
              icon: AppIconography.waiting,
              message: l10n.providerAddSaving,
              tone: AppStatusTone.progress,
            )
          : _saveError == null
          ? null
          : KitStatus(
              kind: KitStatusKind.info,
              icon: AppIconography.warning,
              message: _saveError!,
              tone: AppStatusTone.failure,
            ),
      bottom: KitActionBlock(
        primary: KitAction(
          label: l10n.providerAddSave,
          icon: AppIconography.save,
          working: _saving,
          disabledReason: !_writable
              ? l10n.providerAddCopyOnly
              : !_formReady
              ? l10n.providerAddNeedModels
              : null,
          onPressed: canSave ? _save : null,
        ),
        secondary: KitAction(
          label: l10n.providerEditTest,
          icon: AppIconography.play,
          disabledReason: _selected.isEmpty ? l10n.providerAddNeedModels : null,
          onPressed: _selected.isEmpty ? null : _testNow,
        ),
        tertiary: [
          if ((_previewText ?? '').isNotEmpty)
            KitAction(
              label: l10n.providerAddCopy,
              icon: AppIconography.copy,
              onPressed: _copySnippet,
            ),
          if (_editing)
            KitAction(
              label: l10n.providerManageDelete,
              icon: AppIconography.delete,
              destructive: true,
              onPressed: _saving ? null : _delete,
            ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              _pad(context).start,
              _pad(context).top,
              _pad(context).end,
              0,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!_writable)
                  KitNotice(
                    key: const ValueKey('custom-provider-copy-only'),
                    tone: AppStatusTone.attention,
                    icon: AppIconography.warning,
                    message: l10n.providerAddCopyOnly,
                  ),
                if (!_writable && _resolveError != null)
                  SizedBox(height: _space(context) / 2),
                if (_resolveError != null)
                  KitNotice(
                    key: const ValueKey('custom-provider-resolve-failed'),
                    tone: AppStatusTone.failure,
                    icon: AppIconography.warning,
                    message: _resolveError!,
                  ),
                if (!_writable || _resolveError != null)
                  SizedBox(height: _space(context)),
                _tabs(context, l10n),
              ],
            ),
          ),
          Expanded(
            child: IndexedStack(
              index: _tab.index,
              children: [
                _tabList(context, _configTab(context, l10n), _Tab.config),
                _visited.contains(_Tab.models)
                    ? _tabList(context, _modelsTab(context, l10n), _Tab.models)
                    : const SizedBox.shrink(),
                _visited.contains(_Tab.advanced)
                    ? _tabList(
                        context,
                        _advancedTab(context, l10n),
                        _Tab.advanced,
                      )
                    : const SizedBox.shrink(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  EdgeInsetsDirectional _pad(BuildContext context) =>
      KitScreen.padding(context);

  Widget _tabList(BuildContext context, List<Widget> children, _Tab tab) {
    final pad = _pad(context);
    return ListView(
      key: ValueKey('provider-${tab.name}-list'),
      padding: EdgeInsetsDirectional.fromSTEB(
        pad.start,
        _space(context),
        pad.end,
        pad.bottom,
      ),
      children: children,
    );
  }

  Widget _tabs(BuildContext context, AppLocalizations l10n) =>
      KitSegmented<_Tab>(
        segments: [
          KitSegment(
            value: _Tab.config,
            label: l10n.providerTabConfig,
            key: const ValueKey('custom-provider-tab-config'),
          ),
          KitSegment(
            value: _Tab.models,
            label: l10n.providerTabModels,
            count: _selected.isEmpty ? null : _selected.length,
            key: const ValueKey('custom-provider-tab-models'),
          ),
          KitSegment(
            value: _Tab.advanced,
            label: l10n.providerTabAdvanced,
            key: const ValueKey('custom-provider-tab-advanced'),
          ),
        ],
        selected: _tab,
        semanticsLabel: l10n.providerAddTitle,
        onChanged: (value) {
          setState(() {
            _tab = value;
            _visited.add(value);
          });
        },
      );

  // ---------------- Configuration ----------------

  List<Widget> _keyRingWidgets(BuildContext context, AppLocalizations l10n) {
    if (!_canManageKeys) return const [];
    return [
      KitSectionLabel(l10n.providerKeysTitle, gapBefore: _space(context)),
      Text(
        l10n.providerKeysHint,
        style: KitText.styleOf(context, KitTextRole.caption),
      ),
      if (_keyRingLoading) ...[
        _gap(context),
        const KitSkeletonRows(count: 1),
      ] else if (_keyRing.isNotEmpty) ...[
        _gap(context),
        KitRowGroup(
          margin: EdgeInsets.zero,
          children: [
            for (final key in _keyRing)
              KitRow(
                key: ValueKey('provider-key-${key.id}'),
                title: key.name,
                supporting: TextSpan(
                  text: key.id == _activeKeyID
                      ? l10n.providerKeyCurrent
                      : l10n.providerKeyAvailable,
                ),
                enabled: !_saving,
                disabledReason: _saving ? l10n.providerAddSaving : null,
                trailing: key.id == _activeKeyID
                    ? const KitIcon(AppIconography.check)
                    : null,
                onTap: key.id == _activeKeyID ? null : () => _useNamedKey(key),
                menuLabel: l10n.providerKeyActions(key.name),
                menu: [
                  if (key.id != _activeKeyID)
                    KitMenuItem(
                      key: ValueKey('provider-key-use-${key.id}'),
                      label: l10n.providerKeyUse,
                      icon: AppIconography.check,
                      onSelected: () => _useNamedKey(key),
                    ),
                  KitMenuItem(
                    key: ValueKey('provider-key-rename-${key.id}'),
                    label: l10n.providerKeyRename,
                    icon: AppIconography.edit,
                    onSelected: () => _renameNamedKey(key),
                  ),
                  if (_keyRing.length > 1 && key.id != _activeKeyID)
                    KitMenuItem(
                      key: ValueKey('provider-key-delete-${key.id}'),
                      label: l10n.providerManageDelete,
                      icon: AppIconography.delete,
                      destructive: true,
                      onSelected: () => _removeNamedKey(key),
                    ),
                ],
              ),
          ],
        ),
      ],
      SizedBox(height: _space(context) / 2),
      KitButton.secondary(
        key: const ValueKey('provider-key-add'),
        label: l10n.providerKeyAdd,
        icon: AppIconography.add,
        onPressed: _saving || _keyRingLoading ? null : _addNamedKey,
      ),
    ];
  }

  List<Widget> _configTab(BuildContext context, AppLocalizations l10n) => [
    KitSwitchRow(
      key: const ValueKey('provider-detail-enabled'),
      title: l10n.providerEnable,
      value: _enabled,
      supporting: l10n.providerEnableHint,
      switchKey: const ValueKey('provider-detail-enabled-switch'),
      onChanged: (value) => setState(() => _enabled = value),
    ),
    KitSectionLabel(l10n.providerAddConnection, gapBefore: _space(context)),
    KitField(
      label: l10n.providerAddName,
      controller: _name,
      hint: l10n.providerAddNameHint,
      textInputAction: TextInputAction.next,
      onChanged: (value) {
        if (_autoID) {
          _id.text = CustomProviderDraft.normalizeProviderId(value);
        }
        setState(() {});
      },
      fieldKey: const ValueKey('custom-provider-name'),
    ),
    ..._keyRingWidgets(context, l10n),
    _gap(context),
    // Once named keys exist, adding one is the way to change the key; a
    // second unlabelled field would be a way to overwrite a file without
    // saying which one.
    if (_keyRing.isEmpty && !_keyRingLoading) ...[
      if (_writable) ...[
        KitField(
          label: l10n.providerKeyName,
          controller: _keyName,
          hint: l10n.providerKeyDefaultName,
          fieldKey: const ValueKey('custom-provider-key-name'),
          onChanged: (_) => setState(() {}),
        ),
        _gap(context),
      ],
      KitField.secret(
        label: l10n.providerAddApiKey,
        controller: _apiKey,
        helper: _writable
            ? l10n.providerKeySecretHint
            : l10n.providerAddApiKeyHelper,
        textInputAction: TextInputAction.next,
        saved: _hasStoredKey,
        onChanged: (_) => setState(() {}),
        fieldKey: const ValueKey('custom-provider-api-key'),
      ),
      _gap(context),
    ],
    KitField(
      label: l10n.providerAddBaseUrl,
      controller: _baseUrl,
      kind: KitFieldKind.url,
      hint: 'https://api.example.com/v1',
      helper: l10n.providerAddBaseUrlHelper,
      textInputAction: TextInputAction.next,
      action: _canResetBaseUrl
          ? KitAction(
              label: l10n.providerResetDefault,
              icon: AppIconography.restore,
              onPressed: () => setState(() => _baseUrl.text = _defaultBaseUrl),
            )
          : null,
      onChanged: (_) {
        _deriveClaudeBaseUrl();
        setState(() {
          _claudeProbe = null;
          _claudeProbeModel = null;
        });
      },
      fieldKey: const ValueKey('custom-provider-base-url'),
    ),
    Padding(
      padding: EdgeInsetsDirectional.only(top: _space(context) / 2),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: KitButton.tertiary(
          key: const ValueKey('custom-provider-fetch-from-config'),
          label: _fetching ? l10n.providerAddFetching : l10n.providerAddFetch,
          icon: AppIconography.retry,
          onPressed: _fetching || _baseUrl.text.trim().isEmpty
              ? null
              : _fetchFromConfigTab,
        ),
      ),
    ),
    KitSectionLabel(l10n.providerAddProtocol, gapBefore: _space(context)),
    KitSegmented<ProviderProtocol>(
      segments: [
        KitSegment(
          value: ProviderProtocol.chatCompletions,
          label: l10n.providerAddProtocolChat,
        ),
        KitSegment(
          value: ProviderProtocol.responses,
          label: l10n.providerAddProtocolResponses,
        ),
        KitSegment(
          value: ProviderProtocol.anthropic,
          label: l10n.providerAddProtocolAnthropic,
        ),
        const KitSegment(value: ProviderProtocol.google, label: 'Google'),
      ],
      selected: _protocol,
      semanticsLabel: l10n.providerAddProtocol,
      onChanged: _switchProtocol,
    ),
    if (_protocol == ProviderProtocol.responses &&
        !_isOfficialOpenAIHost(_baseUrl.text)) ...[
      _gap(context),
      KitNotice(
        key: const ValueKey('custom-provider-responses-warning'),
        tone: AppStatusTone.attention,
        icon: AppIconography.warning,
        message: l10n.providerResponsesWarning,
      ),
    ],
    if (_protocol != ProviderProtocol.google) ...[
      _gap(context),
      ..._claudeGatewaySection(context, l10n),
    ],
    _gap(context),
    KitRowGroup(
      margin: EdgeInsets.zero,
      children: [
        KitRow(
          key: const ValueKey('custom-provider-path'),
          title: l10n.providerPath,
          supporting: TextSpan(
            text:
                '${CustomProviderDraft.normalizeBaseUrl(_baseUrl.text, _protocol)}'
                '${_protocol.chatPath}',
          ),
          supportingMaxLines: 2,
        ),
      ],
    ),
    Padding(
      padding: EdgeInsetsDirectional.only(top: _space(context) / 2),
      child: Text(
        l10n.providerPathHelper,
        style: KitText.styleOf(context, KitTextRole.caption),
      ),
    ),
    _gap(context),
    KitField(
      label: l10n.providerAddId,
      controller: _id,
      kind: KitFieldKind.mono,
      helper: _idLocked ? null : l10n.providerAddIdHelper,
      enabled: !_idLocked,
      disabledReason: _idLocked ? l10n.providerEditIdLocked : null,
      onChanged: (_) {
        _autoID = false;
        setState(() {});
      },
      fieldKey: const ValueKey('custom-provider-id'),
    ),
    ..._balanceSection(context, l10n),
  ];

  List<Widget> _claudeGatewaySection(
    BuildContext context,
    AppLocalizations l10n,
  ) => [
    KitSectionLabel(l10n.claudeGatewaySection),
    Text(
      l10n.claudeGatewayHint,
      style: KitText.styleOf(context, KitTextRole.caption),
    ),
    _gap(context),
    KitField(
      label: l10n.claudeGatewayBaseUrl,
      controller: _anthropicBaseUrl,
      kind: KitFieldKind.url,
      hint: _protocol == ProviderProtocol.anthropic
          ? 'https://api.example.com'
          : l10n.claudeGatewayAutomatic,
      helper: l10n.claudeGatewayBaseUrlHelper,
      onChanged: (_) => setState(() {
        _anthropicEdited = true;
        _claudeProbe = null;
        _claudeProbeModel = null;
      }),
      fieldKey: const ValueKey('claude-gateway-base-url'),
    ),
    _gap(context),
    KitButton.secondary(
      key: const ValueKey('claude-gateway-test'),
      label: _testingClaude
          ? l10n.claudeGatewayTesting
          : l10n.claudeGatewayTest,
      icon: AppIconography.play,
      working: _testingClaude,
      onPressed: _testingClaude || _saving ? null : _testClaudeGateway,
    ),
    if (_claudeProbe != null) ...[
      _gap(context),
      KitNotice(
        key: const ValueKey('claude-gateway-result'),
        tone: _claudeProbe!.success ? AppStatusTone.ok : AppStatusTone.failure,
        icon: _claudeProbe!.success
            ? AppIconography.check
            : AppIconography.warning,
        message: _claudeProbe!.success
            ? l10n.claudeGatewayProbePassed(
                _claudeProbe!.baseUrl!,
                _claudeProbe!.translated
                    ? l10n.claudeGatewayAutomatic
                    : l10n.claudeGatewayDiscoveryOff,
              )
            : l10n.claudeGatewayProbeFailed,
      ),
      if (!_claudeProbe!.success)
        for (final attempt in _claudeProbe!.attempts)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '${attempt.baseUrl} · ${attempt.authLabel} · '
              '${attempt.statusCode ?? '—'} · ${attempt.summary}',
              key: ValueKey(
                'claude-gateway-attempt-${attempt.baseUrl}-${attempt.auth.name}',
              ),
              style: KitText.styleOf(context, KitTextRole.caption),
            ),
          ),
    ],
    if (_protocol != ProviderProtocol.anthropic) ...[
      _gap(context),
      KitNotice(
        key: const ValueKey('claude-gateway-compatibility'),
        tone: AppStatusTone.attention,
        icon: AppIconography.warning,
        message: l10n.claudeGatewayCompatibility,
      ),
    ],
  ];

  List<Widget> _balanceSection(BuildContext context, AppLocalizations l10n) => [
    KitSectionLabel(l10n.providerBalanceSection, gapBefore: _space(context)),
    KitSwitchRow(
      key: const ValueKey('provider-balance-enabled'),
      title: l10n.providerBalanceEnable,
      value: _balanceEnabled,
      supporting: l10n.providerBalancePathHelper,
      switchKey: const ValueKey('provider-balance-switch'),
      onChanged: (value) => setState(() => _balanceEnabled = value),
    ),
    if (_balanceEnabled) ...[
      _gap(context),
      KitField(
        label: l10n.providerBalanceUrl,
        controller: _balanceUrl,
        kind: KitFieldKind.url,
        hint: '${ProviderBalance.baseUrlToken}/user/balance',
        helper: l10n.providerBalanceUrlHelper(
          ProviderBalance.baseUrlToken,
          ProviderBalance.apiKeyToken,
        ),
        onChanged: (_) => setState(() {}),
        fieldKey: const ValueKey('provider-balance-url'),
      ),
      _gap(context),
      KitField(
        label: l10n.providerBalancePath,
        controller: _balancePath,
        kind: KitFieldKind.mono,
        hint: 'balance_infos[0].total_balance',
        onChanged: (_) => setState(() {}),
        fieldKey: const ValueKey('provider-balance-path'),
      ),
      _gap(context),
      KitButton.secondary(
        key: const ValueKey('provider-balance-query'),
        label: l10n.providerBalanceQuery,
        icon: AppIconography.usage,
        working: _balanceLoading,
        onPressed: _baseUrl.text.trim().isEmpty || _balanceLoading
            ? null
            : _queryBalance,
      ),
      if (_balanceError != null) ...[
        _gap(context),
        KitNotice.error(
          key: const ValueKey('provider-balance-error'),
          message: '${l10n.providerBalanceFailed}: $_balanceError',
          retry: KitAction(label: l10n.commonRetry, onPressed: _queryBalance),
        ),
      ],
      if (_balanceReading != null) ...[
        _gap(context),
        KitRowGroup(
          margin: EdgeInsets.zero,
          children: [
            KitRow(
              key: const ValueKey('provider-balance-value'),
              title: l10n.providerBalanceValue,
              trailing: Text(
                _balanceReading!.value,
                style: KitText.styleOf(context, KitTextRole.body),
              ),
            ),
          ],
        ),
      ],
    ],
  ];

  // ---------------- Models ----------------

  List<Widget> _modelsTab(BuildContext context, AppLocalizations l10n) {
    final filtered = _query.trim().isEmpty
        ? _listed
        : _listed
              .where(
                (model) =>
                    model.id.toLowerCase().contains(_query.toLowerCase()) ||
                    model.label.toLowerCase().contains(_query.toLowerCase()),
              )
              .toList();
    return [
      KitNotice(
        key: const ValueKey('custom-provider-models-hint'),
        icon: AppIconography.info,
        message: l10n.providerDetailModelsHint,
      ),
      if (_keyOnServer) ...[
        _gap(context),
        KitNotice(
          key: const ValueKey('custom-provider-models-key-server'),
          tone: AppStatusTone.attention,
          icon: AppIconography.warning,
          message: l10n.providerModelsKeyServer,
        ),
      ],
      _gap(context),
      KitButton.secondary(
        key: const ValueKey('custom-provider-fetch'),
        label: _fetching ? l10n.providerAddFetching : l10n.providerAddFetch,
        icon: AppIconography.retry,
        working: _fetching,
        onPressed: _fetching || _baseUrl.text.trim().isEmpty || !_writable
            ? null
            : _fetchModels,
      ),
      if (!_existsOnServer && _baseUrl.text.trim().isNotEmpty) ...[
        SizedBox(height: _space(context) / 2),
        Text(
          l10n.providerAddNeedSave,
          key: const ValueKey('custom-provider-fetch-saves'),
          style: KitText.styleOf(context, KitTextRole.caption),
        ),
      ],
      if (_baseUrl.text.trim().isEmpty) ...[
        _gap(context),
        Text(
          l10n.providerModelsConfigFirst,
          style: KitText.styleOf(context, KitTextRole.caption),
        ),
      ],
      if (_fetchError != null) ...[
        _gap(context),
        KitNotice.error(
          key: const ValueKey('custom-provider-fetch-failed'),
          message: '${l10n.providerAddFetchFailed}: $_fetchError',
          retry: KitAction(label: l10n.commonRetry, onPressed: _fetchModels),
        ),
        if (_staleModelsRemoved) ...[
          SizedBox(height: _space(context) / 2),
          Text(
            l10n.providerModelsCleared,
            key: const ValueKey('custom-provider-fetch-cleared'),
            style: KitText.styleOf(context, KitTextRole.caption),
          ),
        ],
        if (_fetchTrace.isNotEmpty) ...[
          SizedBox(height: _space(context) / 2),
          _traceLines(context, l10n, _fetchTrace),
        ],
      ],
      if (_fetching && _fetchNote != null) ...[
        _gap(context),
        Text(
          _fetchNote!,
          key: const ValueKey('custom-provider-fetch-retry'),
          style: KitText.styleOf(context, KitTextRole.caption),
        ),
      ],
      if (_fetchInfo != null) ...[
        _gap(context),
        KitNotice(
          key: const ValueKey('custom-provider-fetch-ok'),
          tone: AppStatusTone.ok,
          icon: AppIconography.check,
          message: _fetchInfo!,
        ),
      ],
      if (_adoptedRoot != null) ...[
        SizedBox(height: _space(context) / 2),
        KitNotice(
          key: const ValueKey('custom-provider-root-adopted'),
          icon: AppIconography.info,
          message: l10n.providerModelsRootAdopted(_adoptedRoot!),
        ),
      ],
      if (_listed.isEmpty) ...[
        _gap(context),
        KitNotice(
          key: const ValueKey('custom-provider-models-empty'),
          icon: AppIconography.info,
          message: l10n.providerAddModelsEmpty,
        ),
      ] else ...[
        _gap(context),
        KitSearchField(
          label: l10n.providerAddSearch,
          controller: _search,
          fieldKey: const ValueKey('custom-provider-search'),
          clearKey: const ValueKey('custom-provider-search-clear'),
          onChanged: (value) => setState(() => _query = value),
        ),
        Padding(
          padding: EdgeInsets.symmetric(vertical: _space(context)),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '${l10n.providerModelsSelected} ${_selected.length}'
                  ' / ${l10n.providerAddModelsFound(_listed.length)}',
                  style: KitText.styleOf(context, KitTextRole.caption),
                ),
              ),
              KitButton.tertiary(
                key: const ValueKey('custom-provider-select-all'),
                label: l10n.providerAddSelectAll,
                onPressed: () => setState(
                  () => _selected.addAll(filtered.map((model) => model.id)),
                ),
              ),
              KitButton.tertiary(
                key: const ValueKey('custom-provider-clear-all'),
                label: l10n.providerAddClearAll,
                onPressed: () => setState(_selected.clear),
              ),
            ],
          ),
        ),
        // One number for every ticked model, then per-row editing below: the
        // common case is "all of this gateway holds a million", the exception
        // is one small model among them.
        Padding(
          padding: EdgeInsets.only(bottom: _space(context)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.providerModelsContextTitle,
                style: KitText.styleOf(context, KitTextRole.caption),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final window in _contextPresets)
                    KitButton.tertiary(
                      key: ValueKey('custom-provider-window-all-$window'),
                      label: _windowLabel(l10n, window),
                      onPressed: _selected.isEmpty
                          ? null
                          : () => _setWindowForSelected(window),
                    ),
                  KitButton.tertiary(
                    key: const ValueKey('custom-provider-window-all-default'),
                    label: l10n.providerModelsContextUnset,
                    onPressed: _selected.isEmpty
                        ? null
                        : () => _setWindowForSelected(0),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                l10n.providerModelsContextHelper,
                style: KitText.styleOf(context, KitTextRole.caption),
              ),
            ],
          ),
        ),
        KitRowGroup(
          children: [
            // Capped for rendering only: Select all works on the filtered
            // list, not on this slice, so a gateway with hundreds of models
            // is still fully selectable without building hundreds of rows.
            for (final model in filtered.take(200))
              KitRow(
                key: ValueKey('custom-provider-model-${model.id}'),
                title: model.label,
                supporting: model.label == model.id
                    ? null
                    : TextSpan(text: model.id),
                selected: _selected.contains(model.id),
                menu: [
                  if (_canManageKeys)
                    providerKeySwitchAction(
                      context: context,
                      controller: widget.controller,
                      providerID: _draft().id,
                      modelID: model.id,
                      linux: _linux,
                      onSelected: _switchKeyFromModel,
                    ),
                ],
                onTap: () => _toggle(model.id, !_selected.contains(model.id)),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // The window is per model, so it is edited on the row: a
                    // gateway serves a 32K model beside a 1M one, and one
                    // number for all of them is the bug this replaces.
                    GestureDetector(
                      key: ValueKey('custom-provider-window-${model.id}'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _editWindow(model),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Text(
                          _windowLabel(l10n, _windowOf(model)),
                          style: KitText.styleOf(context, KitTextRole.caption)
                              .copyWith(
                                color: _windowOf(model) > 0
                                    ? null
                                    : KitTokens.of(context).muted,
                              ),
                        ),
                      ),
                    ),
                    Icon(
                      _selected.contains(model.id)
                          ? AppIconography.checkboxChecked
                          : AppIconography.checkboxEmpty,
                      size: 20,
                      color: _selected.contains(model.id)
                          ? KitTokens.of(context).accent
                          : KitTokens.of(context).muted,
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
      _gap(context),
      KitField(
        label: l10n.providerAddModelHint,
        controller: _manualModel,
        kind: KitFieldKind.mono,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _addManualModel(),
        action: KitAction(
          label: l10n.providerModelsAdd,
          icon: AppIconography.add,
          onPressed: _addManualModel,
        ),
        fieldKey: const ValueKey('custom-provider-manual-model'),
      ),
    ];
  }

  // ---------------- Advanced ----------------

  List<Widget> _advancedTab(BuildContext context, AppLocalizations l10n) {
    final trusted = _trustedFingerprintFor(
      CustomProviderDraft.normalizeBaseUrl(_baseUrl.text, _protocol),
    );
    return [
      if (_protocol != ProviderProtocol.google) ...[
        KitSectionLabel(l10n.claudeGatewayModelsSection),
        Text(
          l10n.claudeGatewayModelsHint,
          style: KitText.styleOf(context, KitTextRole.caption),
        ),
        _gap(context),
        KitField(
          label: l10n.claudeGatewayOpusModel,
          controller: _opusModel,
          kind: KitFieldKind.mono,
          hint: _selected.firstOrNull ?? _manualModel.text,
          fieldKey: const ValueKey('claude-gateway-opus-model'),
        ),
        _gap(context),
        KitField(
          label: l10n.claudeGatewaySonnetModel,
          controller: _sonnetModel,
          kind: KitFieldKind.mono,
          hint: _selected.firstOrNull ?? _manualModel.text,
          fieldKey: const ValueKey('claude-gateway-sonnet-model'),
        ),
        _gap(context),
        KitField(
          label: l10n.claudeGatewayHaikuModel,
          controller: _haikuModel,
          kind: KitFieldKind.mono,
          hint: _selected.firstOrNull ?? _manualModel.text,
          fieldKey: const ValueKey('claude-gateway-haiku-model'),
        ),
        _gap(context),
        KitSwitchRow(
          key: const ValueKey('claude-gateway-attribution'),
          title: l10n.claudeGatewayAttribution,
          supporting: l10n.claudeGatewayAttributionHint,
          value: _disableAttributionHeader,
          switchKey: const ValueKey('claude-gateway-attribution-switch'),
          onChanged: (value) =>
              setState(() => _disableAttributionHeader = value),
        ),
        _gap(context),
      ],
      if (_format == ProviderConfigFormat.v2 &&
          (_protocol == ProviderProtocol.chatCompletions ||
              _protocol == ProviderProtocol.responses)) ...[
        KitSectionLabel(l10n.providerPromptCacheSection),
        KitSwitchRow(
          key: const ValueKey('provider-prompt-cache-key'),
          title: l10n.providerPromptCacheKey,
          supporting: l10n.providerPromptCacheKeyHint,
          value: _sendPromptCacheKey,
          switchKey: const ValueKey('provider-prompt-cache-key-switch'),
          onChanged: (value) => setState(() => _sendPromptCacheKey = value),
        ),
        _gap(context),
      ],
      KitSectionLabel(l10n.providerHeadersSection),
      Text(
        l10n.providerHeadersHint,
        style: KitText.styleOf(context, KitTextRole.caption),
      ),
      if (_headers.isEmpty) ...[
        _gap(context),
        KitNotice(
          key: const ValueKey('custom-provider-headers-empty'),
          icon: AppIconography.info,
          message: l10n.providerHeadersEmpty,
        ),
      ],
      for (final row in _headers) ...[
        _gap(context),
        KitField(
          key: ValueKey('custom-provider-header-name-${_headers.indexOf(row)}'),
          label: l10n.providerHeadersName,
          controller: row.name,
          kind: KitFieldKind.mono,
          hint: 'HTTP-Referer',
          action: KitAction(
            label: l10n.providerHeadersPresets,
            icon: AppIconography.chevronDown,
            onPressed: () => _pickHeaderPreset(row),
          ),
        ),
        _gap(context),
        KitField(
          key: ValueKey(
            'custom-provider-header-value-${_headers.indexOf(row)}',
          ),
          label: l10n.providerHeadersValue,
          controller: row.value,
          kind: KitFieldKind.mono,
          action: KitAction(
            label: l10n.providerManageDelete,
            icon: AppIconography.delete,
            destructive: true,
            onPressed: () => _removeHeader(row),
          ),
        ),
      ],
      _gap(context),
      KitButton.secondary(
        key: const ValueKey('custom-provider-header-add'),
        label: l10n.providerHeadersAdd,
        icon: AppIconography.add,
        onPressed: _addHeader,
      ),
      KitSectionLabel(l10n.providerTlsSection, gapBefore: _space(context) * 2),
      if (trusted != null)
        KitRow(
          key: const ValueKey('custom-provider-trust'),
          title: l10n.providerTlsTrusted,
          supporting: TextSpan(
            text:
                '${l10n.providerTlsTrustedBody} ${_displayFingerprint(trusted)}',
          ),
          supportingMaxLines: 3,
          action: KitAction(
            key: const ValueKey('custom-provider-trust-revoke'),
            label: l10n.providerTlsRevoke,
            destructive: true,
            onPressed: _revokeTrust,
          ),
        )
      else
        Text(
          l10n.providerTlsNotTrusted,
          style: KitText.styleOf(context, KitTextRole.caption),
        ),
      KitSectionLabel(l10n.providerEditTest, gapBefore: _space(context) * 2),
      KitButton.secondary(
        key: const ValueKey('custom-provider-test'),
        label: l10n.providerEditTest,
        icon: AppIconography.play,
        onPressed: _selected.isEmpty ? null : _testNow,
      ),
      if ((_previewText ?? '').isNotEmpty) ...[
        KitSectionLabel(
          l10n.providerAddPreview,
          gapBefore: _space(context) * 2,
        ),
        KitCodeBlock(
          key: const ValueKey('custom-provider-preview'),
          text: _previewText!,
          language: 'json',
          maxLines: 18,
        ),
      ],
    ];
  }

  Widget _savedScreen(BuildContext context, AppLocalizations l10n) {
    final receipt = _receipt!;
    return KitScreen(
      width: KitScreenWidth.list,
      topBar: KitTopBar(title: l10n.providerAddTitle),
      body: ListView(
        padding: KitScreen.padding(context),
        children: [
          KitStateView(
            key: const ValueKey('custom-provider-saved'),
            size: KitStateSize.page,
            icon: AppIconography.checkCircle,
            title: _editing
                ? l10n.providerEditSaved(_name.text.trim())
                : l10n.providerAddSaved(_name.text.trim(), receipt.configPath),
            body: _reloaded
                ? l10n.providerAddRestarted
                : l10n.providerAddRestartHint,
            tertiary: [
              if (_selected.isNotEmpty)
                KitAction(
                  label: l10n.providerProbeOpen,
                  icon: AppIconography.play,
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => ProviderTestScreen(
                        controller: widget.controller,
                        providerID: _draft().id,
                        providerName: _name.text.trim().isEmpty
                            ? _id.text.trim()
                            : _name.text.trim(),
                        models: _selected.toList(),
                      ),
                    ),
                  ),
                ),
              KitAction(
                label: l10n.providerAddDone,
                onPressed: () => Navigator.of(context).maybePop(true),
              ),
            ],
          ),
        ],
      ),
    );
  }

  double _space(BuildContext context) => KitTokens.of(context).space3;

  Widget _gap(BuildContext context) => SizedBox(height: _space(context));

  /// What the read asked and what came back, one line per request. Shown
  /// only when it failed: "401" on its own leaves a person guessing which
  /// address was even tried.
  Widget _traceLines(
    BuildContext context,
    AppLocalizations l10n,
    List<String> trace,
  ) {
    final shown = trace.length > 6 ? trace.sublist(trace.length - 6) : trace;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.providerModelsAttempts,
          style: KitText.styleOf(context, KitTextRole.caption),
        ),
        for (final line in shown)
          Padding(
            padding: EdgeInsetsDirectional.only(top: 2),
            child: Text(
              line,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: KitText.styleOf(context, KitTextRole.mono),
            ),
          ),
      ],
    );
  }

  static bool _isOfficialOpenAIHost(String baseUrl) {
    final uri = Uri.tryParse(baseUrl.trim());
    return uri?.host.toLowerCase() == 'api.openai.com';
  }
}

/// One editable custom header row: its two controllers, disposed with it.
class _HeaderRow {
  _HeaderRow({String name = '', String value = ''})
    : name = TextEditingController(text: name),
      value = TextEditingController(text: value);

  final TextEditingController name;
  final TextEditingController value;

  void dispose() {
    name.dispose();
    value.dispose();
  }
}
