import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../domain/claude_gateway.dart';

/// Non-secret metadata from the last explicit Claude Code connection test.
/// API keys stay in the provider's existing private key file and are never
/// written to preferences. Unknown or malformed metadata reads as unknown.
class ClaudeGatewayPreference {
  const ClaudeGatewayPreference({
    required this.providerBaseUrl,
    required this.baseUrl,
    required this.auth,
    required this.model,
    required this.opusModel,
    required this.sonnetModel,
    required this.haikuModel,
    required this.modelDiscovery,
    required this.disableAttributionHeader,
    this.useNativeAnthropic,
  });

  final String providerBaseUrl;
  final String baseUrl;
  final ClaudeGatewayAuth auth;
  final String model;
  final String opusModel;
  final String sonnetModel;
  final String haikuModel;
  final bool modelDiscovery;
  final bool disableAttributionHeader;

  /// Null on old records, which could not distinguish a derived suggestion
  /// from an intentional Anthropic override.
  final bool? useNativeAnthropic;

  bool usesNativeOverride(String derivedBase) =>
      useNativeAnthropic ?? baseUrl != derivedBase;

  Map<String, Object?> toJson() => {
    'v': 1,
    'providerBaseUrl': providerBaseUrl,
    'baseUrl': baseUrl,
    'auth': auth.name,
    'model': model,
    'opus': opusModel,
    'sonnet': sonnetModel,
    'haiku': haikuModel,
    'discovery': modelDiscovery,
    'disableAttribution': disableAttributionHeader,
    if (useNativeAnthropic != null) 'nativeAnthropic': useNativeAnthropic,
  };

  factory ClaudeGatewayPreference.fromJson(Object? value) {
    if (value is! Map) throw const FormatException('Unknown gateway setting');
    String text(String key) {
      final raw = value[key];
      if (raw is! String || raw.trim().isEmpty) {
        throw const FormatException('Unknown gateway setting');
      }
      return raw.trim();
    }

    bool flag(String key) {
      final raw = value[key];
      if (raw is! bool) throw const FormatException('Unknown gateway setting');
      return raw;
    }

    final providerBaseUrl = text('providerBaseUrl');
    final baseUrl = text('baseUrl');
    final uri = Uri.tryParse(baseUrl);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty ||
        uri.path.endsWith('/v1')) {
      throw const FormatException('Unknown gateway setting');
    }
    return ClaudeGatewayPreference(
      providerBaseUrl: providerBaseUrl,
      baseUrl: baseUrl,
      auth: value['auth'] == 'apiKey'
          ? ClaudeGatewayAuth.apiKey
          : value['auth'] == 'bearer'
          ? ClaudeGatewayAuth.bearer
          : throw const FormatException('Unknown gateway setting'),
      model: text('model'),
      opusModel: text('opus'),
      sonnetModel: text('sonnet'),
      haikuModel: text('haiku'),
      modelDiscovery: flag('discovery'),
      disableAttributionHeader: flag('disableAttribution'),
      useNativeAnthropic: value.containsKey('nativeAnthropic')
          ? flag('nativeAnthropic')
          : null,
    );
  }
}

class ClaudeGatewayStore {
  ClaudeGatewayStore(this.preferences);

  final SharedPreferences preferences;

  static String _key(String profileID, String providerID) =>
      'oc.claudeGateway.v1.$profileID.$providerID';

  Future<ClaudeGatewayPreference?> read({
    required String profileID,
    required String providerID,
    String? fallbackProfileID,
  }) async {
    final ids = <String>[
      profileID,
      if (fallbackProfileID != null && fallbackProfileID != profileID)
        fallbackProfileID,
    ];
    for (final id in ids) {
      final raw = preferences.getString(_key(id, providerID));
      if (raw == null) continue;
      try {
        return ClaudeGatewayPreference.fromJson(jsonDecode(raw));
      } on FormatException {
        return null;
      }
    }
    return null;
  }

  Future<void> delete({
    required String profileID,
    required String providerID,
    String? fallbackProfileID,
  }) async {
    await preferences.remove(_key(profileID, providerID));
    if (fallbackProfileID != null && fallbackProfileID != profileID) {
      await preferences.remove(_key(fallbackProfileID, providerID));
    }
  }

  Future<void> save({
    required String profileID,
    required String providerID,
    required ClaudeGatewayPreference value,
  }) async {
    if (!await preferences.setString(
      _key(profileID, providerID),
      jsonEncode(value.toJson()),
    )) {
      throw const FormatException('Could not save the gateway test result');
    }
  }
}
