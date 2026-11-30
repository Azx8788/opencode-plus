import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/state/session_drafts.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A draft index that cannot be read used to make the store unwritable for
/// good: every later draft failed to save and the "clear it" path was behind
/// the same gate. These tests hold the two ways out.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const key = 'oc.sessionDrafts';
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  SessionDraft draft(String session, String text) => SessionDraft(
    sessionID: session,
    text: text,
    updatedAt: 1000,
  );

  test('one unreadable entry does not hide the readable ones', () async {
    SharedPreferences.setMockInitialValues({
      key: jsonEncode([
        {
          'sessionID': 'a',
          'profileID': 'p',
          'text': 'keep me',
          'updatedAt': 1,
        },
        {'sessionID': 'b', 'text': 42, 'updatedAt': 'not a number'},
      ]),
    });
    prefs = await SharedPreferences.getInstance();
    final store = SessionDraftStore(prefs: prefs);

    final drafts = store.load();
    expect(drafts.values.map((entry) => entry.text), ['keep me']);
    expect(store.readable, isTrue);
  });

  test('a broken index can still be cleared', () async {
    SharedPreferences.setMockInitialValues({key: 'not json at all'});
    prefs = await SharedPreferences.getInstance();
    final store = SessionDraftStore(prefs: prefs);

    expect(store.load(), isEmpty);
    expect(store.readable, isFalse);
    // Nothing new can be written over an index we cannot read…
    expect(await store.save({'k': draft('a', 'new words')}), isFalse);
    expect(prefs.getString(key), 'not json at all');
    // …but clearing it is allowed, and that is what makes the store usable
    // again.
    expect(await store.save({}), isTrue);
    expect(prefs.getString(key), isNull);
    expect(store.readable, isTrue);
    expect(await store.save({'k': draft('a', 'new words')}), isTrue);
  });
}
