/// The manager's own model selection, kept apart from the executor's.
///
/// The executor is whatever the OpenCode server is configured with; the
/// manager is a separate model the person picks here. They are allowed to be
/// the same model, but nothing forces it: a small fast model can run the
/// conversation while a large one writes the code.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/models.dart';
import '../../ui/kit/kit_redact.dart';

@immutable
class ManagerAgentConfig {
  const ManagerAgentConfig({
    this.enabled = false,
    this.providerModel,
    this.profileID,
    this.maxSteps = 6,
    this.legacyBaseUrl = '',
    this.legacyModel = '',
  });

  /// Off by default: with it off, channels behave exactly as before.
  final bool enabled;

  /// A selection from the built-in OpenCode server, not a copy of its settings.
  final ModelRef? providerModel;
  final String? profileID;

  /// Kept only for an existing manager until the person switches to a provider.
  final String legacyBaseUrl;
  final String legacyModel;

  /// How many model round trips one request may take before the manager gives
  /// up. A loop that keeps calling tools is a bug, not a conversation.
  final int maxSteps;

  bool get usesLegacy =>
      providerModel == null &&
      legacyBaseUrl.trim().isNotEmpty &&
      legacyModel.trim().isNotEmpty;

  bool get configured => providerModel != null
      ? profileID?.trim().isNotEmpty == true &&
            providerModel!.providerID.trim().isNotEmpty &&
            providerModel!.modelID.trim().isNotEmpty
      : usesLegacy;

  bool get ready => enabled && configured;

  ManagerAgentConfig copyWith({bool? enabled, int? maxSteps}) =>
      ManagerAgentConfig(
        enabled: enabled ?? this.enabled,
        providerModel: providerModel,
        profileID: profileID,
        maxSteps: maxSteps ?? this.maxSteps,
        legacyBaseUrl: legacyBaseUrl,
        legacyModel: legacyModel,
      );

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    if (providerModel != null) 'providerModel': providerModel!.toJson(),
    'profileID': ?profileID,
    if (usesLegacy) ...{'baseUrl': legacyBaseUrl, 'model': legacyModel},
    'maxSteps': maxSteps,
  };

  static ManagerAgentConfig fromJson(Map<String, Object?> json) {
    final raw = json['providerModel'];
    final providerID = raw is Map ? raw['providerID'] : null;
    final modelID = raw is Map ? raw['modelID'] : null;
    final owner = json['profileID'];
    final steps = json['maxSteps'];
    return ManagerAgentConfig(
      enabled: json['enabled'] == true,
      providerModel: providerID is String && modelID is String
          ? ModelRef(providerID: providerID, modelID: modelID)
          : null,
      profileID: owner is String ? owner : null,
      maxSteps: steps is int && steps > 0 ? steps : 6,
      legacyBaseUrl: raw == null ? json['baseUrl']?.toString() ?? '' : '',
      legacyModel: raw == null ? json['model']?.toString() ?? '' : '',
    );
  }
}

class ManagerConfigStore {
  ManagerConfigStore({
    required SharedPreferences preferences,
    required FlutterSecureStorage secureStorage,
  }) : _preferences = preferences,
       _secureStorage = secureStorage;

  static const _configKey = 'oc.channels.manager.config';
  static const _apiKeyKey = 'oc.channels.manager.apiKey';

  final SharedPreferences _preferences;
  final FlutterSecureStorage _secureStorage;

  ManagerAgentConfig load() {
    final raw = _preferences.getString(_configKey);
    if (raw == null || raw.isEmpty) return const ManagerAgentConfig();
    try {
      final decoded = jsonDecodeMap(raw);
      if (decoded == null) return const ManagerAgentConfig();
      return ManagerAgentConfig.fromJson(decoded);
    } on FormatException {
      return const ManagerAgentConfig();
    }
  }

  Future<void> save(ManagerAgentConfig config) async {
    if (config.maxSteps < 1) {
      throw const FormatException('管理代理的工具步数必须大于 0。');
    }
    if (config.enabled && !config.configured) {
      throw const FormatException('启用管理代理前请从已配置的供应商中选择模型。');
    }
    if (config.enabled && config.usesLegacy) {
      final uri = Uri.tryParse(config.legacyBaseUrl.trim());
      if (uri == null ||
          (uri.scheme != 'https' && uri.scheme != 'http') ||
          uri.host.isEmpty) {
        throw const FormatException('旧版管理模型地址无效，请改用已配置的供应商。');
      }
      if ((await loadLegacyApiKey()).isEmpty) {
        throw const FormatException('旧版管理模型无法使用，请改用已配置的供应商。');
      }
    }
    if (!await _preferences.setString(
      _configKey,
      jsonEncode(config.toJson()),
    )) {
      throw const FormatException('无法保存管理代理设置。');
    }
  }

  Future<String> loadLegacyApiKey() async {
    final key = (await _secureStorage.read(key: _apiKeyKey))?.trim() ?? '';
    KitRedact.registerKnownSecret(key);
    return key;
  }

  Future<void> clear() async {
    await _preferences.remove(_configKey);
    await _secureStorage.delete(key: _apiKeyKey);
  }
}

Map<String, Object?>? jsonDecodeMap(String raw) {
  try {
    final value = jsonDecode(raw);
    if (value is Map) return Map<String, Object?>.from(value);
  } on FormatException {
    return null;
  }
  return null;
}
