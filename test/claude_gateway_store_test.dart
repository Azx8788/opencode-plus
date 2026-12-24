import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/builtin/claude_gateway_store.dart';
import 'package:opencode_mobile/domain/claude_gateway.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('stores only non-secret gateway metadata and reads it back', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final store = ClaudeGatewayStore(preferences);
    const value = ClaudeGatewayPreference(
      providerBaseUrl: 'https://x.com/api/v1',
      baseUrl: 'https://x.com/api',
      auth: ClaudeGatewayAuth.apiKey,
      model: 'site-model',
      opusModel: 'site-opus',
      sonnetModel: 'site-sonnet',
      haikuModel: 'site-haiku',
      modelDiscovery: false,
      disableAttributionHeader: true,
    );
    await store.save(
      profileID: 'profile',
      providerID: 'provider',
      value: value,
    );

    final raw = preferences.getString('oc.claudeGateway.v1.profile.provider')!;
    expect(raw, isNot(contains('sk-')));
    expect(jsonDecode(raw), value.toJson());
    expect(
      await store.read(profileID: 'profile', providerID: 'provider'),
      isNotNull,
    );
  });

  test('malformed or unknown metadata is unknown, never guessed', () async {
    SharedPreferences.setMockInitialValues({
      'oc.claudeGateway.v1.profile.provider': '{broken',
    });
    final preferences = await SharedPreferences.getInstance();
    final store = ClaudeGatewayStore(preferences);
    expect(
      await store.read(profileID: 'profile', providerID: 'provider'),
      isNull,
    );
  });

  test(
    'owner key wins, legacy profile key still reads and survives save',
    () async {
      final legacy = _preference('legacy-model');
      final owner = _preference('owner-model');
      SharedPreferences.setMockInitialValues({
        'oc.claudeGateway.v1.linked.provider': jsonEncode(legacy.toJson()),
      });
      final preferences = await SharedPreferences.getInstance();
      final store = ClaudeGatewayStore(preferences);

      final before = await store.read(
        profileID: 'owner',
        providerID: 'provider',
        fallbackProfileID: 'linked',
      );
      expect(before?.model, 'legacy-model');

      await store.save(
        profileID: 'owner',
        providerID: 'provider',
        value: owner,
      );
      expect(
        preferences.getString('oc.claudeGateway.v1.linked.provider'),
        isNotNull,
        reason: 'upgrading must not delete the legacy key',
      );
      expect(
        preferences.getString('oc.claudeGateway.v1.owner.provider'),
        isNotNull,
      );
      final after = await store.read(
        profileID: 'owner',
        providerID: 'provider',
        fallbackProfileID: 'linked',
      );
      expect(after?.model, 'owner-model');
    },
  );

  test('malformed owner metadata is unknown, never legacy fallback', () async {
    SharedPreferences.setMockInitialValues({
      'oc.claudeGateway.v1.owner.provider': '{broken',
      'oc.claudeGateway.v1.linked.provider': jsonEncode(
        _preference('legacy-model').toJson(),
      ),
    });
    final preferences = await SharedPreferences.getInstance();
    final store = ClaudeGatewayStore(preferences);
    expect(
      await store.read(
        profileID: 'owner',
        providerID: 'provider',
        fallbackProfileID: 'linked',
      ),
      isNull,
    );
  });

  test('deleting a provider clears owner and legacy metadata', () async {
    SharedPreferences.setMockInitialValues({
      'oc.claudeGateway.v1.owner.provider': jsonEncode(
        _preference('owner-model').toJson(),
      ),
      'oc.claudeGateway.v1.linked.provider': jsonEncode(
        _preference('legacy-model').toJson(),
      ),
    });
    final preferences = await SharedPreferences.getInstance();
    final store = ClaudeGatewayStore(preferences);
    await store.delete(
      profileID: 'owner',
      providerID: 'provider',
      fallbackProfileID: 'linked',
    );
    expect(preferences.getString('oc.claudeGateway.v1.owner.provider'), isNull);
    expect(
      preferences.getString('oc.claudeGateway.v1.linked.provider'),
      isNull,
    );
  });
}

ClaudeGatewayPreference _preference(String model) => ClaudeGatewayPreference(
  providerBaseUrl: 'https://x.com/api/v1',
  baseUrl: 'https://x.com/api',
  auth: ClaudeGatewayAuth.apiKey,
  model: model,
  opusModel: '$model-opus',
  sonnetModel: '$model-sonnet',
  haikuModel: '$model-haiku',
  modelDiscovery: false,
  disableAttributionHeader: false,
);
