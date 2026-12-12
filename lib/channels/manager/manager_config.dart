/// The manager's model selection is independent of the executor's but uses the
/// same OpenCode provider configuration and credentials.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/models.dart';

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

  /// An exact model reference on the server that supplied the catalogue.
  final ModelRef? providerModel;
  final String? profileID;

  /// Read-only compatibility until the user switches an existing manager.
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

  ManagerAgentConfig copyWith({required bool enabled, required int maxSteps}) =>
      ManagerAgentConfig(
        enabled: enabled,
        providerModel: providerModel,
        profileID: profileID,
        maxSteps: maxSteps,
        legacyBaseUrl: legacyBaseUrl,
        legacyModel: legacyModel,
      );

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'providerModel': ?providerModel?.toJson(),
    'profileID': ?profileID,
    if (usesLegacy) ...{'baseUrl': legacyBaseUrl, 'model': legacyModel},
    'maxSteps': maxSteps,
  };

  static ManagerAgentConfig fromJson(Map<String, Object?> json) {
    final rawModel = json['providerModel'];
    final providerID = rawModel is Map ? rawModel['providerID'] : null;
    final modelID = rawModel is Map ? rawModel['modelID'] : null;
    final owner = json['profileID'];
    final steps = json['maxSteps'];
    return ManagerAgentConfig(
      enabled: json['enabled'] == true,
      providerModel: providerID is String && modelID is String
          ? ModelRef(providerID: providerID, modelID: modelID)
          : null,
      profileID: owner is String ? owner : null,
      maxSteps: steps is int && steps > 0 ? steps : 6,
      legacyBaseUrl: rawModel == null ? json['baseUrl']?.toString() ?? '' : '',
      legacyModel: rawModel == null ? json['model']?.toString() ?? '' : '',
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
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, Object?>) {
        return ManagerAgentConfig.fromJson(decoded);
      }
    } on FormatException {
      // An unreadable configuration never enables the manager.
    }
    return const ManagerAgentConfig();
  }

  Future<void> save(ManagerAgentConfig config) async {
    if (config.maxSteps < 1) {
      throw const FormatException('管理代理的工具步数必须大于 0。');
    }
    if (config.enabled && !config.configured) {
      throw const FormatException('启用管理代理前请从已配置的供应商中选择模型。');
    }
    if (!await _preferences.setString(
      _configKey,
      jsonEncode(config.toJson()),
    )) {
      throw StateError('Could not persist manager settings');
    }
  }

  Future<String> loadLegacyApiKey() async =>
      (await _secureStorage.read(key: _apiKeyKey))?.trim() ?? '';

  Future<void> deleteLegacyApiKey() => _secureStorage.delete(key: _apiKeyKey);

  Future<void> clear() async {
    await _preferences.remove(_configKey);
    await deleteLegacyApiKey();
  }
}
