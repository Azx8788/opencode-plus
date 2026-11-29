import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/background/live_background.dart';
import 'package:opencode_mobile/domain/models.dart';
import 'package:opencode_mobile/l10n/app_localizations.dart';
import 'package:opencode_mobile/state/chat_font.dart';
import 'package:opencode_mobile/state/connection.dart';
import 'package:opencode_mobile/state/profiles.dart';
import 'package:opencode_mobile/ui/app_theme.dart';
import 'package:opencode_mobile/ui/kit/kit.dart';
import 'package:opencode_mobile/ui/screens/chat_screen.dart';
import 'package:opencode_mobile/ui/screens/settings/chat_font_screen.dart';
import 'package:opencode_mobile/ui/screens/settings_screen.dart';
import 'package:opencode_mobile/ui/search/search_index.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

const _fixturePath = 'assets/fonts/geist/GeistMono-Variable.ttf';

ChatFontFile _source(String name, List<int> bytes) => (
  name: name,
  length: () async => bytes.length,
  read: () => Stream.value(bytes),
);

class _RefusingPreferences extends InMemorySharedPreferencesStore {
  _RefusingPreferences() : super.empty();

  bool refuse = false;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async =>
      refuse ? false : super.setValue(valueType, key, value);
}

/// A real, single-face TTC using the bundled test TTF. SFNT table offsets
/// are relative to the collection, not the face directory inside it.
Uint8List _collection(Uint8List ttf) {
  const offset = 16;
  final bytes = Uint8List(offset + ttf.length)..setAll(offset, ttf);
  final data = ByteData.sublistView(bytes)
    ..setUint32(0, 0x74746366)
    ..setUint32(4, 0x00010000)
    ..setUint32(8, 1)
    ..setUint32(12, offset);
  final count = data.getUint16(offset + 4);
  for (var i = 0; i < count; i++) {
    final field = offset + 12 + 16 * i + 8;
    data.setUint32(field, data.getUint32(field) + offset);
  }
  return bytes;
}

Widget _app(Widget home, {Locale locale = const Locale('en')}) => MaterialApp(
  locale: locale,
  theme: AppTheme.dark(),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: home,
);

MessageWithParts _message(String id, String role, String text) =>
    MessageWithParts(
      info: MessageInfo(id: id, sessionID: 'local', role: role),
      parts: [Part(id: '$id-text', type: 'text', text: text, ended: true)],
    );

List<String?> _familiesFor(WidgetTester tester, String phrase) {
  final families = <String?>[];
  void walk(InlineSpan span, String? inherited) {
    if (span is! TextSpan) return;
    final family = span.style?.fontFamily ?? inherited;
    if (span.text?.contains(phrase) ?? false) families.add(family);
    for (final child in span.children ?? const <InlineSpan>[]) {
      walk(child, family);
    }
  }

  for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
    walk(rich.text, null);
  }
  return families;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('chat font store', () {
    late SharedPreferences prefs;
    late _RefusingPreferences backend;
    late Directory temporary;
    late Directory private;
    late Uint8List ttf;
    late bool acceptFont;
    late List<String> registrations;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      backend = _RefusingPreferences();
      SharedPreferencesStorePlatform.instance = backend;
      prefs = await SharedPreferences.getInstance();
      temporary = await Directory.systemTemp.createTemp('chat-font-test-');
      addTearDown(() => temporary.delete(recursive: true));
      private = Directory('${temporary.path}/fonts');
      ttf = await File(_fixturePath).readAsBytes();
      acceptFont = true;
      registrations = [];
    });

    ChatFontStore store({bool useEngine = false}) {
      final owner = ChatFontStore(
        prefs,
        directory: () async => private,
        validate: (_) async => acceptFont,
        register: useEngine
            ? null
            : (_, family) async => registrations.add(family),
      );
      addTearDown(owner.dispose);
      return owner;
    }

    test('defaults do not touch disk and presets persist per device', () async {
      final initial = store();
      expect(initial.value.mode, ChatFontMode.defaultFont);
      expect(initial.value.family, isNull);
      await initial.select(ChatFontMode.serif);
      expect(initial.value.family, 'serif');
      await initial.select(ChatFontMode.monospace);
      expect(store().value.family, 'monospace');
      expect(await private.exists(), isFalse);
    });

    test('uses its own copy after restart; switching preserves it', () async {
      final font = store();
      final original = File('${temporary.path}/Original.TTF');
      await original.writeAsBytes(ttf);
      await font.importFont((
        name: 'Original.TTF',
        length: original.length,
        read: original.openRead,
      ));
      final family = font.value.family;
      expect(family, isNotNull);
      await original.delete();
      final reopened = store();
      await reopened.ready;
      expect(reopened.value.family, family);
      expect(reopened.value.customName, 'Original.TTF');
      expect(registrations, [family, family]);
      await reopened.select(ChatFontMode.serif);
      await reopened.select(ChatFontMode.custom);
      expect(reopened.value.family, family);
      expect(registrations, hasLength(2));
      await reopened.removeCustom();
      expect(reopened.value.mode, ChatFontMode.defaultFont);
      expect(reopened.value.customName, isNull);
      expect(await private.list().toList(), isEmpty);
    });

    test('real TTC reaches the Flutter engine under its own family', () async {
      final font = store(useEngine: true);
      await font.importFont(_source('collection.ttc', _collection(ttf)));
      final builder = ui.ParagraphBuilder(
        ui.ParagraphStyle(
          fontSize: 20,
          fontFamily: font.value.family,
          textDirection: TextDirection.ltr,
        ),
      )..addText('WWWW');
      final paragraph = builder.build()
        ..layout(const ui.ParagraphConstraints(width: 1000));
      // Geist Mono uses a 0.6 em cell; Flutter's Ahem test fallback uses 1 em.
      expect(paragraph.maxIntrinsicWidth, closeTo(48, 1));
    });

    test(
      'invalid, oversized or refused replacements keep the previous font',
      () async {
        final font = store();
        await font.importFont(_source('first.ttf', ttf));
        final before = font.value;
        final original = (await private.list().toList()).single.path;
        await expectLater(
          font.importFont(_source('wrong.png', ttf)),
          throwsA(ChatFontFailure.invalidFile),
        );
        await expectLater(
          font.importFont(_source('truncated.ttf', ttf.sublist(0, 24))),
          throwsA(ChatFontFailure.invalidFile),
        );
        await expectLater(
          font.importFont((
            name: 'large.otf',
            length: () async => ChatFontStore.maxBytes + 1,
            read: () =>
                throw StateError('an oversized file must not be streamed'),
          )),
          throwsA(ChatFontFailure.tooLarge),
        );
        acceptFont = false;
        await expectLater(
          font.importFont(_source('rejected.ttf', ttf)),
          throwsA(ChatFontFailure.invalidFile),
        );
        expect(registrations, hasLength(1));
        acceptFont = true;
        backend.refuse = true;
        await expectLater(
          font.importFont(_source('not-saved.ttf', ttf)),
          throwsA(ChatFontFailure.saveFailed),
        );
        expect(font.value, before);
        expect((await private.list().toList()).single.path, original);
        final reopened = store();
        await reopened.ready;
        expect(reopened.value, before);
      },
    );

    test(
      'successfully replacing and removing clean up only private copies',
      () async {
        final font = store();
        final source = await File(
          '${temporary.path}/Font.ttf',
        ).writeAsBytes(ttf);
        final picked = (
          name: 'Font.ttf',
          length: source.length,
          read: source.openRead,
        );
        await font.importFont(picked);
        final first = font.value.family;
        final oldCopy = (await private.list().toList()).single.path;
        await font.importFont(picked);
        expect(font.value.family, isNot(first));
        expect((await private.list().toList()).single.path, isNot(oldCopy));
        await font.select(ChatFontMode.monospace);
        await font.removeCustom();
        expect(font.value.family, 'monospace');
        expect(font.value.customName, isNull);
        expect(await private.list().toList(), isEmpty);
        expect(await source.exists(), isTrue);
      },
    );

    test(
      'missing files fall back and path-like metadata is not opened',
      () async {
        final font = store();
        await font.importFont(_source('custom.ttf', ttf));
        await private.delete(recursive: true);
        final missing = store();
        await missing.ready;
        expect(missing.value.family, isNull);
        expect(missing.value.customUnavailable, isTrue);
        await prefs.setString(
          ChatFontStore.preferenceKey,
          jsonEncode({
            'mode': 'custom',
            'id': '../outside',
            'name': 'custom.ttf',
          }),
        );
        final unsafe = store();
        await unsafe.ready;
        expect(unsafe.value.mode, ChatFontMode.defaultFont);
        expect(unsafe.value.customName, isNull);
        expect(registrations, hasLength(1));
      },
    );
  });

  testWidgets(
    'chat prose changes without retheming code, documents or controls',
    (tester) async {
      Future<void> mount(String? family) => tester.pumpWidget(
        _app(
          Scaffold(
            body: KitChatFont(
              family: family,
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    debugConversationTranscript(
                      messages: [
                        _message('prompt', 'user', 'Prompt probe.'),
                        _message(
                          'reply',
                          'assistant',
                          'Answer probe. `InlineProbe`\n\n```text\nFencedProbe\n```',
                        ),
                      ],
                    ),
                    const KitText('Control probe.'),
                    const KitMarkdown('Document probe.'),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      await mount(null);
      final before = _familiesFor(tester, 'FencedProbe');
      expect(before, isNotEmpty);
      await mount('serif');
      expect(_familiesFor(tester, 'Prompt probe.'), ['serif']);
      expect(_familiesFor(tester, 'Answer probe.'), ['serif']);
      expect(_familiesFor(tester, 'InlineProbe'), [AppTheme.monoFamily]);
      expect(_familiesFor(tester, 'FencedProbe'), before);
      expect(_familiesFor(tester, 'Document probe.'), [AppTheme.sansFamily]);
      expect(_familiesFor(tester, 'Control probe.'), [AppTheme.sansFamily]);
    },
  );

  testWidgets(
    'localized settings preview updates; cancel and invalid files do not apply',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final store = ChatFontStore(await SharedPreferences.getInstance());
      addTearDown(store.dispose);
      var picks = 0;
      await tester.binding.setSurfaceSize(const Size(390, 850));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        _app(
          ChatFontScreen(
            store: store,
            pickFont: () async =>
                ++picks == 1 ? null : _source('invalid.otf', []),
          ),
          locale: const Locale('zh'),
        ),
      );
      await tester.tap(find.text('衬线'));
      await tester.pumpAndSettle();
      expect(store.value.mode, ChatFontMode.serif);
      expect(_familiesFor(tester, '敏捷的棕色狐狸'), ['serif']);
      await tester.tap(find.text('自定义'));
      await tester.pumpAndSettle();
      expect(store.value.mode, ChatFontMode.serif);
      expect(find.textContaining('无法读取此'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('chat-font-import')));
      await tester.pumpAndSettle();
      expect(picks, 2);
      expect(store.value.mode, ChatFontMode.serif);
      expect(find.textContaining('原有设置未改变'), findsOneWidget);
    },
  );

  testWidgets(
    'the Conversations settings and bilingual search expose the same font page',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final controller = ConnectionController(
        ProfileStore(prefs: prefs),
        isIsolated: true,
        backgroundLive: BackgroundLiveController(
          preferences: prefs,
          invoke: (method, [arguments]) async => const {},
        ),
      );
      addTearDown(controller.dispose);
      const id = 'settings-chat-font';
      final scope = SearchScope(controller: controller);
      final copy = lookupAppLocalizations(const Locale('en'));
      for (final query in ['custom font', '自定义字体']) {
        expect(
          searchEntries(copy, scope, query).map((entry) => entry.id),
          contains(id),
        );
      }
      await tester.pumpWidget(
        _app(
          SettingsGroupScreen(
            controller: controller,
            group: SettingsGroup.chat,
          ),
        ),
      );
      await tester.tap(find.text('Chat font'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<ChatFontScreen>(find.byType(ChatFontScreen)).store,
        same(controller.store.chatFont),
      );
    },
  );
}
