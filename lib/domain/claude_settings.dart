/// The two files Claude Code reads before it will use a third-party gateway.
///
/// Claude Code 2.1 reads `$CLAUDE_CONFIG_DIR/settings.json` for the endpoint
/// and `$CLAUDE_CONFIG_DIR/.claude.json` for whether its first run ever
/// finished. Writing only the first is why a saved gateway still landed on
/// the sign-in screen: the settings named a gateway, and the onboarding state
/// said nobody had set the app up yet.
///
/// Everything here is a pure function over already-decoded JSON, so the rules
/// can be pinned by tests without a phone: what a save adds, what a clear
/// removes, and which model names Claude Code already knows.
library;

import 'dart:convert';

import 'agent_endpoint.dart';
import 'custom_provider.dart' show ProviderProtocol;
import 'server_gateway/value_types_catalog.dart' show ProductException;

abstract final class ClaudeSettings {
  /// Both paths are relative to the profile's own folder, for the native
  /// write channel that checks each segment.
  static const settingsFile = 'claude/settings.json';
  static const onboardingFile = 'claude/.claude.json';

  /// The model a session uses by default.
  static const defaultModel = 'ANTHROPIC_MODEL';
  static const providerID = 'OC_PLUS_CLAUDE_PROVIDER_ID';
  static const providerName = 'OC_PLUS_CLAUDE_PROVIDER_NAME';
  static const bridgeKey = 'ocPlusClaudeBridge';
  static const bridgeBase = 'http://127.0.0.1:4102';
  static final _bridgeToken = RegExp(r'^[a-f0-9]{64}$');

  /// The three tiers Claude Code picks per task, plus the small model it uses
  /// for titles and summaries. The aliases default to a real enabled model,
  /// not a built-in Claude ID the selected provider may not serve.
  static const tierVariables = <String>[
    'ANTHROPIC_DEFAULT_SONNET_MODEL',
    'ANTHROPIC_DEFAULT_OPUS_MODEL',
    'ANTHROPIC_DEFAULT_HAIKU_MODEL',
    'ANTHROPIC_SMALL_FAST_MODEL',
  ];

  static const modelVariables = <String>[defaultModel, ...tierVariables];

  /// Long enough for a gateway that holds a response until it is complete.
  /// Measured: `new.maoyu.cfd` answered a one-token prompt in 71 seconds.
  static const apiTimeoutMs = 600000;
  static const firstByteTimeoutMs = 180000;

  /// The catalog entry a custom model name behaves as: sonnet's 200k window
  /// and its place in the picker. Pinned because this is the entry Claude Code
  /// itself offered when a name was unknown.
  static const behavesAs = 'claude-sonnet-4-6';

  /// Every variable a saved gateway owns, so a clear removes exactly those.
  static const gatewayVariables = <String>[
    'ANTHROPIC_BASE_URL',
    'ANTHROPIC_AUTH_TOKEN',
    'ANTHROPIC_API_KEY',
    'API_TIMEOUT_MS',
    'CLAUDE_STREAM_FIRST_BYTE_TIMEOUT_MS',
    'CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC',
    'CLAUDE_CODE_ENABLE_GATEWAY_MODEL_DISCOVERY',
    'CLAUDE_CODE_ATTRIBUTION_HEADER',
    'CLAUDE_CODE_DISABLE_EXPERIMENTAL_BETAS',
    providerID,
    providerName,
    ...modelVariables,
  ];

  /// Claude Code's own catalog already describes a `claude-…` name: its
  /// window, its picker row and its place in the tier list. Mapping one of
  /// those would replace a correct entry with a guess.
  ///
  /// Kept for the picker's display decision only. The merge below does not
  /// branch on it: a gateway's own catalog is the only list that matters, and
  /// `claude-opus-4-7` is a name this build does not know even though it
  /// starts with `claude-`.
  static bool isCatalogModel(String model) =>
      model.toLowerCase().startsWith('claude-');

  /// The settings file after saving [endpoint] over [current].
  ///
  /// [useApiKeyHeader] is the probe's answer: a gateway that rejected
  /// `Authorization: Bearer` and accepted `x-api-key` gets
  /// `ANTHROPIC_API_KEY`, which is the variable Claude Code sends that header
  /// for. Only one of the two is ever written, so a request cannot carry both
  /// and leave the gateway to pick.
  ///
  /// A null [AgentEndpoint.apiKey] keeps the key already in the file, and is
  /// refused when there is none: an endpoint with no key would fail at the
  /// first turn with a message about a missing credential.
  static Map<String, Object?> merge(
    Map<String, Object?> current,
    AgentEndpoint endpoint, {
    required bool useApiKeyHeader,
    String? localToken,
  }) {
    final next = <String, Object?>{...current};
    final env = _object(next['env']);
    // Claude Code appends `/v1/messages` itself. A provider's saved address
    // keeps its own version segment (`https://agentrouter.org/v1`), and
    // writing that through verbatim turns every request into
    // `/v1/v1/messages` — a 404 the gateway cannot explain. The strip is
    // idempotent, so a value read back from this file is safe to merge again.
    final openAi = endpoint.openAiProtocol;
    final key = endpoint.apiKey;
    if (openAi != null) {
      final previous = _object(current[bridgeKey]);
      final same =
          previous['baseUrl'] == endpoint.baseUrl &&
          previous['protocol'] == openAi.name &&
          env[providerID] == endpoint.providerID;
      final previousToken = env['ANTHROPIC_AUTH_TOKEN'];
      final token =
          same &&
              previousToken is String &&
              _bridgeToken.hasMatch(previousToken)
          ? previousToken
          : localToken;
      if (key == null || token == null || !_bridgeToken.hasMatch(token)) {
        throw const ProductException('The provider could not be connected');
      }
      env['ANTHROPIC_BASE_URL'] = bridgeBase;
      env['ANTHROPIC_AUTH_TOKEN'] = token;
      env.remove('ANTHROPIC_API_KEY');
      next[bridgeKey] = <String, Object?>{
        'baseUrl': endpoint.baseUrl,
        'protocol': openAi.name,
        'key': key,
        'headers': {
          for (final header in endpoint.headers)
            if (header.entry case final entry?) entry.key: entry.value,
        },
      };
    } else {
      env['ANTHROPIC_BASE_URL'] = AgentEndpoint.claudeCodeBaseUrl(
        endpoint.baseUrl,
      );
      if (current.containsKey(bridgeKey)) {
        // The loopback credential cannot become a key for a remote endpoint.
        env.remove('ANTHROPIC_AUTH_TOKEN');
        env.remove('ANTHROPIC_API_KEY');
      }
      next.remove(bridgeKey);

      if (key == null) {
        final saved = env['ANTHROPIC_AUTH_TOKEN'] ?? env['ANTHROPIC_API_KEY'];
        if (saved is! String || saved.trim().isEmpty) {
          throw const ProductException('This endpoint has no saved key yet');
        }
      } else if (useApiKeyHeader) {
        env['ANTHROPIC_API_KEY'] = key;
        env.remove('ANTHROPIC_AUTH_TOKEN');
      } else {
        env['ANTHROPIC_AUTH_TOKEN'] = key;
        env.remove('ANTHROPIC_API_KEY');
      }
    }

    env['API_TIMEOUT_MS'] = '$apiTimeoutMs';
    env['CLAUDE_STREAM_FIRST_BYTE_TIMEOUT_MS'] = '$firstByteTimeoutMs';
    env['CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC'] = '1';
    for (final entry in {
      providerID: endpoint.providerID,
      providerName: endpoint.providerName,
    }.entries) {
      if (entry.value case final String value
          when value.isNotEmpty &&
              value.length <= 160 &&
              !RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)) {
        env[entry.key] = value;
      } else {
        env.remove(entry.key);
      }
    }
    final discovery =
        openAi == null &&
        endpoint.modelDiscovery &&
        endpoint.pickerModels.isEmpty;
    if (discovery) {
      env['CLAUDE_CODE_ENABLE_GATEWAY_MODEL_DISCOVERY'] = '1';
    } else {
      env.remove('CLAUDE_CODE_ENABLE_GATEWAY_MODEL_DISCOVERY');
    }
    if (openAi != null || endpoint.disableAttributionHeader) {
      env['CLAUDE_CODE_ATTRIBUTION_HEADER'] = '0';
    } else {
      env.remove('CLAUDE_CODE_ATTRIBUTION_HEADER');
    }
    if (openAi != null) {
      // Load ordinary function tools up front: OpenAI cannot replay Claude's
      // deferred tool references, so do not provoke recovery/retry requests.
      env['CLAUDE_CODE_DISABLE_EXPERIMENTAL_BETAS'] = '1';
    } else if (current.containsKey(bridgeKey)) {
      env.remove('CLAUDE_CODE_DISABLE_EXPERIMENTAL_BETAS');
    }

    final model = endpoint.model;
    if (model == null) {
      for (final name in modelVariables) {
        env.remove(name);
      }
      next.remove('modelPicker');
    } else {
      String tier(String? pick) =>
          pick != null &&
              (endpoint.pickerModels.isEmpty ||
                  endpoint.pickerModels.contains(pick))
          ? pick
          : model;
      env[defaultModel] = model;
      env['ANTHROPIC_DEFAULT_OPUS_MODEL'] = tier(endpoint.opusModel);
      env['ANTHROPIC_DEFAULT_SONNET_MODEL'] = tier(endpoint.sonnetModel);
      env['ANTHROPIC_DEFAULT_HAIKU_MODEL'] = tier(endpoint.haikuModel);
      env['ANTHROPIC_SMALL_FAST_MODEL'] = model;
      if (discovery) {
        // Discovery supplies the picker. A replacement lineup would hide it.
        next.remove('modelPicker');
      } else {
        final ids = <String>{
          model,
          ...endpoint.pickerModels,
          tier(endpoint.opusModel),
          tier(endpoint.sonnetModel),
          tier(endpoint.haikuModel),
        };
        next['modelPicker'] = <String, Object?>{
          'replaceBuiltInOptions': true,
          'options': <Object?>[
            for (final id in ids)
              <String, Object?>{
                'model': id,
                'label': id,
                'behavesAs': behavesAs,
              },
          ],
        };
      }
    }
    next['env'] = env;
    return next;
  }

  /// Nonsecret part of the bridge configuration for the provider picker.
  static ({String baseUrl, ProviderProtocol protocol})? upstream(
    Map<String, Object?> settings,
  ) {
    if (_object(settings['env'])['ANTHROPIC_BASE_URL'] != bridgeBase) {
      return null;
    }
    final bridge = _object(settings[bridgeKey]);
    final url = bridge['baseUrl'];
    final protocol = switch (bridge['protocol']) {
      'chatCompletions' => ProviderProtocol.chatCompletions,
      'responses' => ProviderProtocol.responses,
      _ => null,
    };
    return protocol != null && url is String && url.isNotEmpty
        ? (baseUrl: url, protocol: protocol)
        : null;
  }

  /// Older releases already wrote the complete lineup into `modelPicker`;
  /// read it back instead of making those users set up the provider again.
  static ClaudeEndpointModels models(Map<String, Object?> settings) {
    final env = _object(settings['env']);
    final picker = _object(settings['modelPicker']);
    final options = picker['options'];
    final ids = <String>{};
    void add(Object? value) {
      if (value is String && AgentEndpoint.isValidModelID(value)) {
        ids.add(value);
      }
    }

    if (options is List && picker['replaceBuiltInOptions'] == true) {
      for (final option in options.take(500)) {
        if (option is Map) add(option['model']);
      }
    } else {
      for (final key in modelVariables) {
        add(env[key]);
      }
    }
    return ClaudeEndpointModels(
      ids: ids,
      defaultModel: env[defaultModel] is String
          ? env[defaultModel] as String
          : null,
      providerName: env[providerName] is String
          ? env[providerName] as String
          : null,
    );
  }

  /// The settings file after removing the gateway: only the variables this
  /// app writes, so a person's other settings and other `env` entries stay.
  static Map<String, Object?> clear(Map<String, Object?> current) {
    final next = <String, Object?>{...current};
    final raw = next['env'];
    if (raw is Map) {
      final env = _object(raw);
      for (final name in gatewayVariables) {
        env.remove(name);
      }
      if (env.isEmpty) {
        next.remove('env');
      } else {
        next['env'] = env;
      }
    }
    next.remove('modelPicker');
    next.remove(bridgeKey);
    return next;
  }

  /// The onboarding file after marking the first run finished.
  ///
  /// `hasCompletedOnboarding` is the flag that decides between the setup
  /// screen and the chat; `hasTrustDialogAccepted` is per folder and is set
  /// on the folders this file already names, because those are the ones a
  /// session actually opens. Nothing is invented for a folder no session has
  /// used.
  static Map<String, Object?> onboarding(Map<String, Object?> current) {
    final next = <String, Object?>{...current};
    next['hasCompletedOnboarding'] = true;
    final projects = next['projects'];
    if (projects is Map) {
      final copy = <String, Object?>{};
      for (final entry in projects.entries) {
        final value = entry.value;
        copy['${entry.key}'] = value is Map
            ? <String, Object?>{
                ..._object(value),
                'hasTrustDialogAccepted': true,
              }
            : value;
      }
      next['projects'] = copy;
    }
    return next;
  }

  /// Decoded JSON, or an empty object for an empty file.
  ///
  /// A file with comments is refused rather than rewritten: the app cannot
  /// re-emit comments it never parsed, and dropping them silently is worse
  /// than asking the person to remove them.
  static Map<String, Object?> decode(String raw, String what) {
    if (raw.trim().isEmpty) return {};
    final Object? value;
    try {
      value = jsonDecode(raw);
    } on FormatException {
      throw ProductException('$what is not valid JSON');
    }
    if (value is! Map) {
      throw ProductException('$what is not a JSON object');
    }
    return _object(value);
  }

  static String encode(Map<String, Object?> value) =>
      '${const JsonEncoder.withIndent('  ').convert(value)}\n';

  static Map<String, Object?> _object(Object? value) {
    if (value is! Map) return <String, Object?>{};
    return <String, Object?>{
      for (final entry in value.entries) '${entry.key}': entry.value,
    };
  }
}
