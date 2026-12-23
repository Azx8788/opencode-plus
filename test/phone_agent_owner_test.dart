import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/builtin/builtin_linux.dart';
import 'package:opencode_mobile/state/profiles.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences prefs;
  late ProfileStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    store = ProfileStore(prefs: prefs, secure: const FlutterSecureStorage());
  });

  test('owner id resolves linked profiles and rejects bad mappings', () async {
    await prefs.setString('oc.phoneAgentOwner.linked', 'owner');
    expect(store.phoneAgentOwnerId('linked'), 'owner');
    expect(store.phoneAgentOwnerId('owner'), 'owner');

    for (final bad in ['', 'bad id', 'bad/id', '../x', 'x' * 81]) {
      await prefs.setString('oc.phoneAgentOwner.linked', bad);
      expect(
        store.phoneAgentOwnerId('linked'),
        'linked',
        reason: 'invalid mapping $bad falls back to the profile itself',
      );
    }

    await prefs.setString('oc.phoneAgentOwner.linked', 'linked');
    expect(store.phoneAgentOwnerId('linked'), 'linked');
  });

  test('only managed in-app profiles resolve to the shared owner', () async {
    await prefs.setString('oc.phoneAgentOwner.linked', 'owner');
    final local = ServerProfile(
      id: 'linked',
      name: 'Linked',
      baseUrl: BuiltinLinux.serverUrl,
    );
    final remote = ServerProfile(
      id: 'linked',
      name: 'Linked',
      baseUrl: 'http://127.0.0.1:4096',
    );
    expect(store.phoneAgentOwnerProfile(local).id, 'owner');
    expect(store.phoneAgentOwnerProfile(remote).id, 'linked');
  });
}
