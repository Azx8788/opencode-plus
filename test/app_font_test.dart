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
import 'package:opencode_mobile/state/app_fonts.dart';
import 'package:opencode_mobile/state/connection.dart';
import 'package:opencode_mobile/state/profiles.dart';
import 'package:opencode_mobile/ui/app_theme.dart';
import 'package:opencode_mobile/ui/kit/kit.dart';
import 'package:opencode_mobile/ui/kit/style/kit_style_theme.dart';
import 'package:opencode_mobile/ui/screens/chat_screen.dart';
import 'package:opencode_mobile/ui/screens/settings/app_font_screen.dart';
import 'package:opencode_mobile/ui/screens/settings_screen.dart';
import 'package:opencode_mobile/ui/search/search_index.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:xterm/xterm.dart' as xterm;

const _fixturePath = 'assets/fonts/geist/GeistMono-Variable.ttf';
const _legacyId = 'e98e2ffbb4e548269f69420f7e24c08a';

AppFontFile _source(String name, List<int> bytes) => (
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

/// A valid TTC with the bundled TTF as its first face. Table offsets in TTC
/// are from the start of the collection, not the face directory.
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

Widget _app(
  Widget home, {
  String? family,
  Locale locale = const Locale('en'),
}) => MaterialApp(
  locale: locale,
  theme: AppTheme.dark(null, null, family),
  themeAnimationDuration: Duration.zero,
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
    if (span.text?.toLowerCase().contains(phrase.toLowerCase()) ?? false) {
      families.add(family);
    }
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

  group('device font library', () {
    late SharedPreferences prefs;
    late _RefusingPreferences backend;
    late Directory temporary;
    late Directory private;
    late Uint8List ttf;
    late List<String> registrations;
    late bool accepts;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      backend = _RefusingPreferences();
      SharedPreferencesStorePlatform.instance = backend;
      prefs = await SharedPreferences.getInstance();
      temporary = await Directory.systemTemp.createTemp('app-font-test-');
      addTearDown(() => temporary.delete(recursive: true));
      private = Directory('${temporary.path}/fonts');
      ttf = await File(_fixturePath).readAsBytes();
      registrations = [];
      accepts = true;
    });

    AppFontStore open({bool useEngine = false}) {
      final store = AppFontStore(
        prefs,
        directory: () async => private,
        validate: (_) async => accepts,
        register: useEngine
            ? null
            : (_, family) async => registrations.add(family),
      );
      addTearDown(store.dispose);
      return store;
    }

    test(
      'default and presets persist without loading local font files',
      () async {
        final store = open();
        expect(store.value.family, isNull);
        await store.select(AppFontPreset.serif.name);
        expect(store.value.family, 'serif');
        await store.select(AppFontPreset.monospace.name);
        expect(open().value.family, 'monospace');
        expect(await private.exists(), isFalse);
      },
    );

    test(
      'the last release’s active custom font migrates without reimport',
      () async {
        await prefs.setString(
          AppFontStore.legacyKey,
          jsonEncode({
            'mode': 'custom',
            'id': _legacyId,
            'name': 'Old font.ttf',
          }),
        );
        await private.create();
        final file = await File(
          '${private.path}/$_legacyId.font',
        ).writeAsBytes(ttf);
        final store = open();
        await store.ready;
        expect(store.value.selected, _legacyId);
        expect(store.value.fonts, [(id: _legacyId, name: 'Old font.ttf')]);
        expect(store.value.family, registrations.single);
        await store.select(AppFontPreset.serif.name);
        expect(open().value.fonts.single.id, _legacyId);
        expect(await file.exists(), isTrue);
        await store.remove(_legacyId);
        expect(
          open().value.fonts,
          isEmpty,
        ); // The legacy key cannot recreate it.
        expect(await file.exists(), isFalse);
      },
    );

    test(
      'a font kept while a preset was active migrates without being applied',
      () async {
        await prefs.setString(
          AppFontStore.legacyKey,
          jsonEncode({'mode': 'monospace', 'id': _legacyId, 'name': 'Old.ttf'}),
        );
        final store = open();
        await store.ready;
        expect(store.value.family, 'monospace');
        expect(store.value.fonts.single.id, _legacyId);
        expect(registrations, isEmpty);
      },
    );

    test(
      'a mixed batch retains good files, activates one and loads others lazily',
      () async {
        final store = open();
        final original = await File(
          '${temporary.path}/Original.TTF',
        ).writeAsBytes(ttf);
        final result = await store.importFonts([
          _source('invalid.ttf', [1, 2]),
          (
            name: 'Original.TTF',
            length: original.length,
            read: original.openRead,
          ),
          _source('Second.ttc', _collection(ttf)),
        ]);
        expect(result.added, 2);
        expect(result.failures, [AppFontFailure.invalidFile]);
        final [first, second] = store.value.fonts;
        expect([first.name, second.name], ['Original.TTF', 'Second.ttc']);
        expect(store.value.selected, first.id);
        expect(store.value.family, registrations.single);
        await store.select(second.id);
        final secondFamily = store.value.family;
        expect(registrations, hasLength(2));
        expect(secondFamily, isNot(registrations.first));
        await original.delete();
        final restarted = open();
        await restarted.ready;
        expect(restarted.value.fonts, [first, second]);
        expect(restarted.value.family, secondFamily);
        expect(
          registrations,
          hasLength(3),
        ); // Only the selected font on restart.
        await restarted.select(first.id);
        expect(restarted.value.family, registrations.first);
      },
    );

    test(
      'failed files and refused writes leave the acknowledged library intact',
      () async {
        final store = open();
        await store.importFonts([_source('kept.ttf', ttf)]);
        final saved = store.value;
        accepts = false;
        final invalid = await store.importFonts([
          _source('wrong.png', ttf),
          _source('truncated.ttf', ttf.sublist(0, 24)),
          _source('rejected-by-parser.ttf', ttf),
          (
            name: 'oversize.ttf',
            length: () async => AppFontStore.maxBytes + 1,
            read: () => throw StateError('must not stream oversized files'),
          ),
        ]);
        expect(invalid.added, 0);
        expect(invalid.failures, [
          AppFontFailure.invalidFile,
          AppFontFailure.invalidFile,
          AppFontFailure.invalidFile,
          AppFontFailure.tooLarge,
        ]);
        expect(registrations, hasLength(1));
        accepts = true;
        backend.refuse = true;
        await expectLater(
          store.importFonts([_source('a.ttf', ttf), _source('b.ttf', ttf)]),
          throwsA(AppFontFailure.saveFailed),
        );
        expect(store.value, same(saved));
        expect(await private.list().length, 1);
        final reopened = open();
        await reopened.ready;
        expect(reopened.value.fonts, saved.fonts);
        expect(reopened.value.family, saved.family);
      },
    );

    test(
      'remove only its own copy; removing the selected font restores Default',
      () async {
        final store = open();
        final source = await File(
          '${temporary.path}/Source.ttf',
        ).writeAsBytes(ttf);
        await store.importFonts([
          (name: 'Source.ttf', length: source.length, read: source.openRead),
          _source('kept.ttf', ttf),
          _source('remove.ttf', ttf),
        ]);
        final [active, kept, inactive] = store.value.fonts;
        await store.remove(inactive.id);
        expect(store.value.selected, active.id);
        await store.remove(active.id);
        expect(store.value.selected, AppFontPreset.defaultFont.name);
        expect(store.value.family, isNull);
        expect(store.value.fonts, [kept]);
        expect(await private.list().length, 1);
        expect(await source.exists(), isTrue);
      },
    );

    test(
      'missing files fall back; malformed IDs cannot address outside files',
      () async {
        final store = open();
        await store.importFonts([_source('a.ttf', ttf), _source('b.ttf', ttf)]);
        final [missing, good] = store.value.fonts;
        await File('${private.path}/${missing.id}.font').delete();
        final reopened = open();
        await reopened.ready;
        expect(reopened.value.family, isNull);
        expect(reopened.value.unavailable, {missing.id});
        await reopened.select(good.id);
        await expectLater(
          reopened.select(missing.id),
          throwsA(AppFontFailure.unavailable),
        );
        expect(reopened.value.selected, good.id);
        await prefs.setString(
          AppFontStore.preferenceKey,
          jsonEncode({
            'selected': '../outside',
            'fonts': [
              {'id': '../outside', 'name': 'a.ttf'},
            ],
          }),
        );
        expect(open().value.fonts, isEmpty);
        expect(open().value.family, isNull);
      },
    );

    test('a full library does not read new files', () async {
      await prefs.setString(
        AppFontStore.preferenceKey,
        jsonEncode({
          'selected': 'defaultFont',
          'fonts': [
            for (var i = 0; i < AppFontStore.maxFonts; i++)
              {'id': i.toRadixString(16).padLeft(32, '0'), 'name': '$i.ttf'},
          ],
        }),
      );
      final store = open();
      final result = await store.importFonts([
        (
          name: 'extra.ttf',
          length: () => throw StateError('must not open the file'),
          read: () => throw StateError('must not stream the file'),
        ),
      ]);
      expect(result.failures, [AppFontFailure.libraryFull]);
      expect(await private.exists(), isFalse);
    });

    test('Flutter actually renders a registered TTC face', () async {
      final store = open(useEngine: true);
      await store.importFonts([_source('collection.ttc', _collection(ttf))]);
      final builder = ui.ParagraphBuilder(
        ui.ParagraphStyle(
          fontSize: 20,
          fontFamily: store.value.family,
          textDirection: TextDirection.ltr,
        ),
      )..addText('WWWW');
      final paragraph = builder.build()
        ..layout(const ui.ParagraphConstraints(width: 1000));
      // Geist Mono's 0.6-em advance, not the test engine's 1-em fallback.
      expect(paragraph.maxIntrinsicWidth, closeTo(48, 1));
      paragraph.dispose();
    });
  });

  testWidgets(
    'one theme font reaches the transcript, code, forms, labels and live terminal',
    (tester) async {
      final terminal = xterm.Terminal()..write('W│ 字');
      Future<void> mount(String? family) async {
        await tester.pumpWidget(
          _app(
            KitEffectsScope(
              effects: KitEffects.defaults.copyWith(
                surfaceStyle: KitSurfaceStyle.paper,
              ),
              child: kitStyleTheme(
                child: Scaffold(
                  body: SingleChildScrollView(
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
                        const KitSectionLabel('Section probe.'),
                        const Text('Material probe.'),
                        const TextField(
                          decoration: InputDecoration(
                            labelText: 'Field probe.',
                          ),
                        ),
                        SizedBox(
                          height: 160,
                          child: KitTerminalView.live(
                            terminal: terminal,
                            semanticsLabel: 'Terminal probe',
                            autofocus: false,
                            readOnly: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            family: family,
          ),
        );
        // Material surfaces animate their inherited text style separately
        // from the MaterialApp theme transition.
        await tester.pump(const Duration(milliseconds: 300));
      }

      xterm.TerminalStyle style() => tester
          .widget<xterm.TerminalView>(find.byType(xterm.TerminalView))
          .textStyle;
      await mount(null);
      expect(style().fontFamily, AppTheme.monoFamily);
      expect(style().fitGlyphsToCells, isFalse);
      expect(_familiesFor(tester, 'InlineProbe'), [AppTheme.monoFamily]);
      const family = 'ImportedAppFont_probe';
      await mount(family);
      for (final phrase in [
        'Prompt probe.',
        'Answer probe.',
        'InlineProbe',
        'FencedProbe',
        'Section probe.',
        'Material probe.',
      ]) {
        expect(_familiesFor(tester, phrase), [family], reason: phrase);
      }
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).style.fontFamily,
        family,
      );
      expect(style().fontFamily, family);
      expect(style().fitGlyphsToCells, isTrue);
      expect(terminal.buffer.getText(), contains('W│ 字'));
      await mount(null);
      expect(_familiesFor(tester, 'InlineProbe'), [AppTheme.monoFamily]);
    },
  );

  testWidgets(
    'preview reacts to selection; canceled or invalid batches don’t apply',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final store = AppFontStore(await SharedPreferences.getInstance());
      addTearDown(store.dispose);
      var picks = 0;
      await tester.binding.setSurfaceSize(const Size(390, 1030));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ValueListenableBuilder(
          valueListenable: store,
          builder: (context, library, _) => _app(
            AppFontScreen(
              store: store,
              pickFonts: () async =>
                  ++picks == 1 ? [] : [_source('invalid.otf', [])],
            ),
            locale: const Locale('zh'),
            family: library.family,
          ),
        ),
      );
      await tester.tap(find.text('衬线'));
      await tester.pumpAndSettle();
      expect(store.value.family, 'serif');
      expect(_familiesFor(tester, '敏捷的棕色狐狸'), ['serif']);
      final import = find.byKey(const ValueKey('app-font-import'));
      await tester.tap(import);
      await tester.pumpAndSettle();
      expect(store.value.family, 'serif');
      expect(find.textContaining('请选择可读取的'), findsNothing);
      await tester.tap(import);
      await tester.pumpAndSettle();
      expect(picks, 2);
      expect(store.value.family, 'serif');
      expect(find.textContaining('请选择可读取的'), findsOneWidget);
    },
  );

  testWidgets('This app and bilingual search route to the same library', (
    tester,
  ) async {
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
    final scope = SearchScope(controller: controller);
    final copy = lookupAppLocalizations(const Locale('en'));
    for (final query in ['custom font', '自定义字体', '聊天字体']) {
      expect(
        searchEntries(copy, scope, query).map((e) => e.id),
        contains('settings-app-fonts'),
      );
    }
    await tester.pumpWidget(
      _app(
        SettingsGroupScreen(
          controller: controller,
          group: SettingsGroup.thisApp,
        ),
      ),
    );
    await tester.tap(find.text('App font'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<AppFontScreen>(find.byType(AppFontScreen)).store,
      same(controller.store.appFonts),
    );
  });
}
