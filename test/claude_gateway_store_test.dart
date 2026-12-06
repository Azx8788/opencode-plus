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
    await store.save(profileID: 'profile', providerID: 'provider', value: value);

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
}
