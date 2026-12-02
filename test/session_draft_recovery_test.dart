import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/background/live_background.dart';
import 'package:opencode_mobile/domain/models.dart';
import 'package:opencode_mobile/l10n/app_localizations.dart';
import 'package:opencode_mobile/state/connection.dart';
import 'package:opencode_mobile/state/draft_attachments.dart';
import 'package:opencode_mobile/state/profiles.dart';
import 'package:opencode_mobile/state/session_drafts.dart';
import 'package:opencode_mobile/ui/app_theme.dart';
import 'package:opencode_mobile/ui/kit/style/kit_style_theme.dart';
import 'package:opencode_mobile/ui/screens/settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class _RefusingDraftPreferences extends InMemorySharedPreferencesStore {
  _RefusingDraftPreferences() : super.empty();
  bool refuse = false;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async =>
      refuse ? false : super.setValue(valueType, key, value);
}

/// A draft index that cannot be read used to make the store unwritable for
/// good: every later draft failed to save and the "clear it" path was behind
/// the same gate. These tests hold the two ways out.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const key = 'oc.sessionDrafts';
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  ConnectionController connection({DraftAttachmentVault? vault}) {
    final controller = ConnectionController(
      ProfileStore(prefs: prefs),
      isIsolated: true,
      draftAttachmentVault: vault,
      backgroundLive: BackgroundLiveController(
        preferences: prefs,
        invoke: (method, [arguments]) async => const {},
      ),
    );
    addTearDown(controller.dispose);
    return controller;
  }

  SessionDraft draft(String session, String text) =>
      SessionDraft(sessionID: session, text: text, updatedAt: 1000);

  test('one unreadable entry does not hide the readable ones', () async {
    SharedPreferences.setMockInitialValues({
      key: jsonEncode([
        {'sessionID': 'a', 'profileID': 'p', 'text': 'keep me', 'updatedAt': 1},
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
    expect(await store.save({}), isFalse);
    expect(prefs.getString(key), 'not json at all');
    expect(await store.save({}, dropUnreadable: true), isTrue);
    expect(prefs.getString(key), isNull);
    expect(store.readable, isTrue);
    expect(await store.save({'k': draft('a', 'new words')}), isTrue);
  });

  test('direct, empty and restarted saves preserve unreadable rows', () async {
    final badRows = <Object?>[
      {'sessionID': 'bad', 'text': 'recover later', 'updatedAt': 'future'},
      {
        'attachments': {'futureSchema': 'keep this'},
      },
      ['future row'],
      null,
    ];
    await prefs.setString(key, jsonEncode(badRows));
    final store = SessionDraftStore(prefs: prefs);
    // No load first: save must discover unreadable records itself.
    expect(await store.save({'a': draft('a', 'new')}), isTrue);
    expect((jsonDecode(prefs.getString(key)!) as List).skip(1), badRows);
    final reopened = SessionDraftStore(prefs: prefs);
    expect(await reopened.save({}), isTrue);
    expect(jsonDecode(prefs.getString(key)!), badRows);
    expect(reopened.readable, isTrue);
    expect(reopened.fullyReadable, isFalse);
    expect(reopened.canCollectAttachments(), isFalse);
  });

  test('duplicate draft identities survive an unrelated edit', () async {
    final first = draft('a', 'first').toJson();
    final duplicate = draft('a', 'second').toJson();
    await prefs.setString(key, jsonEncode([first, duplicate]));
    final store = SessionDraftStore(prefs: prefs);
    final changed = store.load()..['b'] = draft('b', 'another session');
    expect(await store.save(changed), isTrue);
    expect(jsonDecode(prefs.getString(key)!), contains(equals(duplicate)));
    expect(store.canCollectAttachments(), isFalse);
  });

  test(
    'profile deletion filters unreadable rows atomically and survives refusal',
    () async {
      final backend = _RefusingDraftPreferences();
      SharedPreferencesStorePlatform.instance = backend;
      prefs = await SharedPreferences.getInstance();
      Map<String, Object> bad(String? owner) => {
        'sessionID': 'bad-${owner ?? 'legacy'}',
        'profileID': ?owner,
        'text': 'recover later',
        'updatedAt': 'future',
      };
      final other = bad('other');
      final rows = [bad('removed'), bad(null), other];
      await prefs.setString(key, jsonEncode(rows));
      final store = SessionDraftStore(prefs: prefs);
      backend.refuse = true;
      expect(await store.save({}, removeProfileID: 'removed'), isFalse);
      expect(jsonDecode(prefs.getString(key)!), rows);
      backend.refuse = false;
      // UI/storage reads between attempts must not undo the deletion filter.
      expect(store.holdsUnreadableFor('removed'), isTrue);
      store.storedBytes();
      expect(await store.save({}, removeProfileID: 'removed'), isTrue);
      expect(jsonDecode(prefs.getString(key)!), [other]);
      expect(store.canCollectAttachments(owner: 'removed'), isTrue);
      expect(store.canCollectAttachments(owner: 'other'), isFalse);
    },
  );

  test(
    'a queued save after explicit clear cannot resurrect unreadable rows',
    () async {
      await prefs.setString(
        key,
        jsonEncode([
          {'sessionID': 'bad', 'text': 'old', 'updatedAt': 'future'},
        ]),
      );
      final store = SessionDraftStore(prefs: prefs);
      store.load();
      final clear = store.save({}, dropUnreadable: true);
      final save = store.save({'new': draft('new', 'new draft')});
      expect(await clear, isTrue);
      expect(await save, isTrue);
      expect(jsonDecode(prefs.getString(key)!), [
        draft('new', 'new draft').toJson(),
      ]);
    },
  );

  test(
    'autosave preserves unreadable draft files until explicit clear-all',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'draft-recovery-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final vault = DraftAttachmentVault(directory: () async => directory);
      final refs = await vault.store('p', [
        PromptAttachment(
          filename: 'draft.txt',
          mime: 'text/plain',
          url: 'data:text/plain;base64,a2VlcCBtZQ==',
        ),
      ]);
      final file = File(
        '${directory.path}/${DraftAttachmentVault.ownerKey('p')}/${refs.single.blob}.blob',
      );
      final broken = {
        'sessionID': 'bad',
        'profileID': 'p',
        'text': 'do not lose',
        'updatedAt': 'future',
        'attachments': [refs.single.toJson()],
      };
      await prefs.setString(key, jsonEncode([broken]));
      await prefs.setBool('oc.draftAttachmentVault', true);
      final controller = connection(vault: vault);
      await controller.saveSessionDraft('good', 'new text');
      expect(jsonDecode(prefs.getString(key)!), contains(equals(broken)));
      expect(await file.readAsString(), 'data:text/plain;base64,a2VlcCBtZQ==');
      await controller.saveSessionDraft('good', '');
      expect(jsonDecode(prefs.getString(key)!), [broken]);
      expect(await file.exists(), isTrue);
      expect(await controller.clearAllSessionDrafts(), isTrue);
      expect(prefs.getString(key), isNull);
      expect(await file.exists(), isFalse);
    },
  );

  for (final raw in [
    'not json',
    jsonEncode([
      {'sessionID': 'bad', 'text': 'old', 'updatedAt': 'future'},
    ]),
  ]) {
    testWidgets('privacy settings can clear unreadable drafts: $raw', (
      tester,
    ) async {
      await prefs.setString(key, raw);
      final controller = connection();
      expect(controller.totalSessionDraftCount, 0);
      expect(controller.sessionDraftStorageReadable, isFalse);
      await tester.binding.setSurfaceSize(const Size(390, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => kitStyleTheme(child: child!),
          home: PrivacySettingsScreen(controller: controller),
        ),
      );
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('clear-session-drafts'));
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      final confirm = find.byKey(
        const ValueKey('privacy-clear-drafts-confirm'),
      );
      expect(confirm, findsOneWidget);
      expect(prefs.getString(key), raw);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(prefs.getString(key), isNull);
      expect(controller.sessionDraftStorageReadable, isTrue);
      expect(tester.takeException(), isNull);
    });
  }
}
