import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/state/launch_session.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a first launch has nothing to clean up', () async {
    final prefs = await SharedPreferences.getInstance();
    expect(LaunchSessionRecord.read(prefs), isNull);
  });

  test('remembers the conversation and the server it was made on', () async {
    final prefs = await SharedPreferences.getInstance();
    await LaunchSessionRecord.remember(
      prefs,
      const LaunchSessionRecord(profileID: 'phone', sessionID: 'ses_1'),
    );
    final record = LaunchSessionRecord.read(prefs)!;
    expect(record.profileID, 'phone');
    expect(record.sessionID, 'ses_1');
  });

  test('the next launch replaces last launch\'s record', () async {
    final prefs = await SharedPreferences.getInstance();
    await LaunchSessionRecord.remember(
      prefs,
      const LaunchSessionRecord(profileID: 'phone', sessionID: 'ses_1'),
    );
    await LaunchSessionRecord.remember(
      prefs,
      const LaunchSessionRecord(profileID: 'phone', sessionID: 'ses_2'),
    );
    expect(LaunchSessionRecord.read(prefs)!.sessionID, 'ses_2');
  });

  test('forgetting leaves nothing behind', () async {
    final prefs = await SharedPreferences.getInstance();
    await LaunchSessionRecord.remember(
      prefs,
      const LaunchSessionRecord(profileID: 'phone', sessionID: 'ses_1'),
    );
    await LaunchSessionRecord.forget(prefs);
    expect(LaunchSessionRecord.read(prefs), isNull);
  });

  test('a malformed record is no record, never a crash', () async {
    SharedPreferences.setMockInitialValues({
      'oc.launchSession.v1': <String>['only-one-field'],
    });
    final prefs = await SharedPreferences.getInstance();
    expect(LaunchSessionRecord.read(prefs), isNull);
  });
}
