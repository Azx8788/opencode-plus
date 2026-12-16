import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/state/profiles.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// `oc.profiles` is one JSON array holding every saved server. Reading it
/// used to fail as a whole when one record could not be parsed, and the next
/// save then wrote that empty list back: every other server was gone. These
/// tests hold the two halves of the fix in place — one bad row costs one row,
/// and a row this build cannot read is written back untouched.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const key = 'oc.profiles';
  late SharedPreferences prefs;

  ProfileStore store() => ProfileStore(
    prefs: prefs,
    secure: const FlutterSecureStorage(),
  );

  List<dynamic> saved() => jsonDecode(prefs.getString(key)!) as List;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  test('one unreadable record does not hide the others', () async {
    SharedPreferences.setMockInitialValues({
      key: jsonEncode([
        {'id': 'a', 'name': 'A', 'baseUrl': 'http://127.0.0.1:4096'},
        {'name': 'no id at all', 'baseUrl': 'http://127.0.0.1:5000'},
      ]),
    });
    prefs = await SharedPreferences.getInstance();

    final profiles = await store().load();
    expect(profiles.map((profile) => profile.id), ['a']);
  });

  test('a row this build cannot read survives the next save', () async {
    SharedPreferences.setMockInitialValues({
      key: jsonEncode([
        {'id': 'a', 'name': 'A', 'baseUrl': 'http://127.0.0.1:4096'},
        {'from': 'a newer release', 'id': 42},
      ]),
    });
    prefs = await SharedPreferences.getInstance();
    final profiles = store();
    await profiles.load();

    await profiles.upsert(
      ServerProfile(
        id: 'b',
        name: 'B',
        baseUrl: 'http://127.0.0.1:4097',
      ),
    );

    final rows = saved();
    expect(rows.length, 3);
    expect(rows.where((row) => row is Map && row['id'] == 'b'), hasLength(1));
    // Written back byte for byte: the other release's record is not this
    // build's to delete.
    expect(rows.where((row) => row is Map && row['from'] == 'a newer release'), hasLength(1));
  });

  test('removing a server keeps the rows it could not read', () async {
    SharedPreferences.setMockInitialValues({
      key: jsonEncode([
        {'id': 'a', 'name': 'A', 'baseUrl': 'http://127.0.0.1:4096'},
        {'id': 'b', 'name': 'B', 'baseUrl': 'http://127.0.0.1:4097'},
        {'oops': true},
      ]),
    });
    prefs = await SharedPreferences.getInstance();
    final profiles = store();
    await profiles.load();

    await profiles.remove('a');

    final rows = saved();
    expect(rows.where((row) => row is Map && row['id'] == 'a'), isEmpty);
    expect(rows.where((row) => row is Map && row['id'] == 'b'), hasLength(1));
    expect(rows.where((row) => row is Map && row['oops'] == true), hasLength(1));
  });

  test('a blob that is not a list at all is not read as a list of rows', () async {
    SharedPreferences.setMockInitialValues({key: 'not json'});
    prefs = await SharedPreferences.getInstance();

    final profiles = await store().load();
    expect(profiles, isEmpty);
    // Nothing is invented from unreadable bytes.
    expect(prefs.getString(key), 'not json');
  });
}
