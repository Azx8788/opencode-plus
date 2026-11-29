import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/domain/models.dart';
import 'package:opencode_mobile/l10n/app_localizations.dart';
import 'package:opencode_mobile/ui/kit/kit.dart';
import 'package:opencode_mobile/ui/app_theme.dart';
import 'package:opencode_mobile/ui/kit/style/kit_style_theme.dart';
import 'package:opencode_mobile/ui/screens/chat_screen.dart' as chat;
import 'package:opencode_mobile/ui/widgets/file_preview.dart';
import 'package:opencode_mobile/ui/widgets/tool_card.dart';
import 'package:opencode_mobile/ui/widgets/provider_logo.dart';

MessageWithParts _message(
  String id,
  List<Part> parts, {
  String role = 'assistant',
  bool finished = true,
}) => MessageWithParts(
  info: MessageInfo(
    id: id,
    sessionID: 'session',
    role: role,
    modelID: role == 'assistant' ? 'model' : null,
    providerID: role == 'assistant' ? 'provider' : null,
    tokens: role == 'assistant' ? Tokens(input: 1000, output: 100) : null,
    time: MsgTime(
      created: 1000,
      firstToken: 1100,
      streamed: finished ? 2100 : null,
      completed: finished ? 2200 : null,
    ),
  ),
  parts: parts,
);

Part _text(String messageID, String text) => Part(
  id: 'text-0',
  messageID: messageID,
  type: 'text',
  text: text,
  ended: true,
);

Part _thought(String messageID) => Part(
  id: 'reasoning-0',
  messageID: messageID,
  type: 'reasoning',
  text: 'A private thought.\nCompare the alternatives.',
  ended: true,
  startedAt: DateTime.fromMillisecondsSinceEpoch(1100),
  completedAt: DateTime.fromMillisecondsSinceEpoch(1600),
);

Part _tool(
  String messageID,
  String id, {
  String status = 'completed',
  String output = 'fixture output',
  String command = 'python3 check.py',
}) => Part(
  id: id,
  callID: id,
  messageID: messageID,
  type: 'tool',
  toolName: 'shell',
  toolState: ToolState(
    status: status,
    input: {'command': command},
    output: output,
    startedAt: DateTime.fromMillisecondsSinceEpoch(1600),
    completedAt: status == 'running'
        ? null
        : DateTime.fromMillisecondsSinceEpoch(2200),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    ProviderLogo.logoLoaderOverride = (_) => Future<String?>.value(null);
    // The CI captures use the shipped fonts, rather than Flutter's Ahem test
    // font. These are the same asset families AppTheme and KitText request.
    for (final entry in const {
      'AppSans': 'assets/fonts/geist/Geist-Variable.ttf',
      'AppMono': 'assets/fonts/geist/GeistMono-Variable.ttf',
      'AppPhosphorRegular': 'assets/fonts/phosphor/Phosphor.ttf',
    }.entries) {
      await (FontLoader(
        entry.key,
      )..addFont(rootBundle.load(entry.value))).load();
    }
  });

  Future<void> mount(
    WidgetTester tester,
    List<MessageWithParts> messages, {
    Map<String, bool>? expansions,
    bool running = false,
    bool reasoningExpanded = false,
    bool dark = false,
    double scale = 1,
    double width = 390,
    Locale locale = const Locale('en'),
    KitTextSize textSize = KitTextSize.normal,
    KitSurfaceStyle style = KitSurfaceStyle.solid,
  }) async {
    final size = ValueNotifier(textSize);
    addTearDown(size.dispose);
    await tester.pumpWidget(
      MaterialApp(
        // Use the same theme factory as the app; the transcript must follow
        // the selected roles/fonts/surface style rather than stock Material.
        theme: dark ? AppTheme.dark() : AppTheme.light(),
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: true,
            textScaler: TextScaler.linear(scale),
          ),
          child: Theme(
            data: AppTheme.forLocale(Theme.of(context), locale),
            child: KitText.appScale(
              size: size,
              max: AppTheme.maxTextScale,
              child: KitEffectsScope(
                effects: KitEffects.defaults.copyWith(
                  motion: KitMotionLevel.off,
                  haptics: false,
                  surfaceStyle: style,
                ),
                child: kitStyleTheme(child: child!),
              ),
            ),
          ),
        ),
        home: RepaintBoundary(
          key: const ValueKey('conversation-preview'),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                child: SingleChildScrollView(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: chat.debugConversationTranscript(
                      messages: messages,
                      expansionStore: expansions,
                      running: running,
                      reasoningExpanded: reasoningExpanded,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  test('finishing a turn neither moves nor folds its prose', () {
    final messages = [
      _message('u1', [_text('u1', 'Check this.')], role: 'user'),
      _message('a1', [
        _text('a1', 'Let me check:'),
        _thought('a1'),
        _tool('a1', 'call-1'),
      ]),
      _message('a2', [
        _text('a2', 'Here is an explanation.'),
        _tool('a2', 'call-2'),
        _text('a2', 'The final answer.'),
      ]),
    ];
    final live = chat.debugTimelineDisplayParts(messages, liveTail: true);
    final done = chat.debugTimelineDisplayParts(messages);
    expect(
      done
          .map((parts) => parts.map((part) => (part.type, part.text)).toList())
          .toList(),
      live
          .map((parts) => parts.map((part) => (part.type, part.text)).toList())
          .toList(),
    );
    for (final message in messages) {
      for (final part in message.parts.where((part) => part.type == 'text')) {
        expect(chat.debugIsFoldedIntoWork(part), isFalse);
      }
    }
  });

  testWidgets(
    'prose is outside cards, shell preview inside, one footer for the reply',
    (tester) async {
      final messages = [
        _message('u1', [_text('u1', 'Check this.')], role: 'user'),
        _message('a1', [
          _text('a1', 'Let me check:'),
          _thought('a1'),
          _tool('a1', 'call-1'),
        ]),
        _message('a2', [
          _text('a2', 'Here is an explanation.'),
          _tool('a2', 'call-2'),
          _text('a2', 'The final answer.'),
        ]),
      ];
      await mount(tester, messages);
      final cards = find.byKey(const ValueKey('kit-work-card'));
      expect(cards, findsNWidgets(2));
      expect(
        find.descendant(
          of: cards,
          matching: find.byKey(const Key('assistant-text-block')),
        ),
        findsNothing,
      );
      expect(find.byType(KitTurnStatistics), findsOneWidget);
      final stats = tester.widget<KitTurnStatistics>(
        find.byType(KitTurnStatistics),
      );
      expect(stats.items.map((item) => item.text), contains('2 steps'));
      expect(
        stats.items.map((item) => item.text),
        contains('1.1k context 0.0% cache hit'),
      );
      expect(find.byKey(const ValueKey('message-meta-a1')), findsNothing);
      expect(find.byKey(const ValueKey('message-meta-a2')), findsOneWidget);
      final header = find.descendant(
        of: cards.first,
        matching: find.byKey(const Key('work-group-header')),
      );
      expect(
        find.byKey(const ValueKey('kit-work-stack-layer-1')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('assistant-reasoning-block')), findsNothing);
      await tester.tap(header);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('kit-work-stack-layer-1')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('assistant-reasoning-block')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: cards.first,
          matching: find.byKey(const ValueKey('kit-step-shell-preview')),
        ),
        findsOneWidget,
      );
      expect(find.text('fixture output'), findsNWidgets(2));
      await tester.tap(header);
      await tester.pumpAndSettle();
      expect(find.byType(ToolCard), findsNWidgets(2));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'a lone running tool uses its own heading without a second fold',
    (tester) async {
      final expansions = <String, bool>{};
      await mount(
        tester,
        [
          _message('a1', [
            _tool('a1', 'call-1', status: 'running'),
          ], finished: false),
        ],
        expansions: expansions,
        running: true,
      );
      expect(find.byKey(const ValueKey('kit-work-card')), findsOneWidget);
      expect(find.byType(ToolCard), findsOneWidget);
      expect(find.byType(KitTurnStatistics), findsOneWidget);
      expect(find.byKey(const Key('work-group-header')), findsNothing);
      expect(
        find.byKey(const ValueKey('kit-step-open-detail')),
        findsOneWidget,
      );
      await mount(tester, [
        _message('a1', [_tool('a1', 'call-1')]),
      ], expansions: expansions);
      expect(
        find.byType(ToolCard),
        findsOneWidget,
        reason:
            'the latest step stays accessible when earlier steps are collapsed',
      );
      expect(find.byType(KitTurnStatistics), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'thought expansion is namespaced across turns and respects the preference',
    (tester) async {
      final expansions = <String, bool>{};
      final messages = [
        _message('u1', [_text('u1', 'First prompt')], role: 'user'),
        _message('a1', [_thought('a1'), _text('a1', 'First answer')]),
        _message('u2', [_text('u2', 'Second prompt')], role: 'user'),
        _message('a2', [_thought('a2'), _text('a2', 'Second answer')]),
      ];
      await mount(tester, messages, expansions: expansions);
      final cards = find.byKey(const ValueKey('kit-thought-pill'));
      await tester.tap(
        find.descendant(
          of: cards.first,
          matching: find.byKey(const Key('reasoning-toggle')),
        ),
      );
      await tester.pumpAndSettle();
      expect(expansions['reasoning:a1/reasoning-0'], isTrue);
      expect(expansions['reasoning:a2/reasoning-0'], isNull);
      expect(
        find.byKey(const Key('assistant-reasoning-block')),
        findsNWidgets(2),
      );
      await mount(
        tester,
        messages,
        expansions: expansions,
        reasoningExpanded: true,
      );
      expect(
        find.byKey(const Key('assistant-reasoning-block')),
        findsNWidgets(2),
      );
      expect(
        find.byType(KitTurnStatistics),
        findsNWidgets(2),
        reason: 'older replies retain their statistics too',
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'a failed lone tool opens with its error, without hiding the answer',
    (tester) async {
      await mount(tester, [
        _message('a1', [
          _tool(
            'a1',
            'call-1',
            status: 'error',
            output: 'fixture command failed',
          ),
          _text('a1', 'An explanation of the failure.'),
        ]),
      ]);
      expect(find.byKey(const ValueKey('kit-work-card')), findsOneWidget);
      expect(find.byType(ToolCard), findsOneWidget);
      expect(find.text('fixture command failed'), findsWidgets);
      expect(find.byKey(const Key('assistant-text-block')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('statistics details are available with timestamps off', (
    tester,
  ) async {
    await mount(tester, [
      _message('a1', [_text('a1', 'Done.')]),
    ]);
    await tester.tap(find.byKey(const ValueKey('message-statistics-a1')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('reply-statistics-details-a1')),
      findsOneWidget,
    );
    expect(find.text('Final request context tokens'), findsOneWidget);
    expect(find.text('1100'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final dark in [false, true]) {
    testWidgets(
      'process cards and statistics fit 320dp at 200% text, dark=$dark',
      (tester) async {
        await mount(
          tester,
          [
            _message('a1', [
              _thought('a1'),
              _tool('a1', 'call-1'),
              _text('a1', 'A readable answer with its own prose.'),
            ]),
          ],
          reasoningExpanded: true,
          dark: dark,
          scale: 2,
          width: 320,
        );
        expect(find.byKey(const ValueKey('kit-work-card')), findsOneWidget);
        expect(find.byType(KitTurnStatistics), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('shell shows eight lines and opens complete output directly', (
    tester,
  ) async {
    await mount(tester, [
      _message('a1', [
        _tool(
          'a1',
          'call-1',
          output: List.generate(12, (index) => 'output-line-$index').join('\n'),
        ),
      ]),
    ]);
    final excerpt = find.byKey(const ValueKey('kit-step-shell-preview'));
    final text = tester.widget<KitText>(
      find.descendant(of: excerpt, matching: find.byType(KitText)),
    );
    expect(
      text.text,
      List.generate(8, (index) => 'output-line-$index').join('\n'),
    );
    await tester.tap(find.byKey(const ValueKey('kit-step-open-detail')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('kit-tool-detail-sheet')), findsOneWidget);
    expect(
      tester.widget<KitCodeBlock>(find.byType(KitCodeBlock)).text,
      endsWith('output-line-11'),
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('long scripts stay compact and open intact in the reader', (
    tester,
  ) async {
    final command = [
      "python3 - <<'PY'",
      ...List.generate(80, (index) => 'print("line-$index")'),
      'PY',
    ].join('\n');
    await mount(tester, [
      _message('a1', [_tool('a1', 'call-1', command: command)]),
    ]);
    final preview = tester.widget<KitText>(
      find.byKey(const ValueKey('kit-step-summary-title')),
    );
    expect(preview.maxLines, 2);
    expect(preview.text, startsWith('Shell: '));
    expect(preview.text.substring('Shell: '.length).characters.length, 41);
    expect(preview.text, endsWith('…'));
    final card = find.byKey(const ValueKey('kit-operation-card'));
    expect(card, findsOneWidget);
    expect(tester.getSize(card).height, lessThan(380));
    expect(tester.getSize(card).width, greaterThan(280));
    final open = find.byKey(const ValueKey('kit-step-open-detail'));
    await tester.ensureVisible(open);
    await tester.tap(open);
    await tester.pumpAndSettle();
    final viewer = find.byType(KitViewer);
    expect(viewer, findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('kit-shell-detail-command-tab')),
    );
    await tester.pumpAndSettle();
    final code = tester.widget<KitCodeBlock>(
      find.descendant(of: viewer, matching: find.byType(KitCodeBlock)),
    );
    expect(code.text, command);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final entry in {
    'line limit': [
      ...List.generate(201, (index) => 'output-line-$index'),
      'password=fixture-sensitive-value',
    ].join('\n'),
    'character limit': '${''.padRight(20001, 'x')}\nlast-output-line',
  }.entries) {
    testWidgets('shell output beyond the ${entry.key} opens the full reader', (
      tester,
    ) async {
      await mount(tester, [
        _message('a1', [_tool('a1', 'call-1', output: entry.value)]),
      ]);
      expect(find.byType(KitViewer), findsNothing);
      expect(find.text('output-line-6'), findsNothing);
      final open = find.byKey(const ValueKey('kit-step-open-detail'));
      expect(open, findsOneWidget);
      await tester.ensureVisible(open);
      await tester.tap(open);
      await tester.pumpAndSettle();

      final viewer = find.byType(KitViewer);
      expect(viewer, findsOneWidget);
      final code = tester.widget<KitCodeBlock>(
        find.descendant(of: viewer, matching: find.byType(KitCodeBlock)),
      );
      expect(code.text, KitRedact.text(entry.value));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'shell detail remains available as streaming output grows past the cap',
    (tester) async {
      final initial = List.generate(
        12,
        (index) => 'output-line-$index',
      ).join('\n');
      final complete = List.generate(
        201,
        (index) => 'output-line-$index',
      ).join('\n');
      await mount(tester, [
        _message('a1', [
          _tool('a1', 'call-1', status: 'running', output: initial),
        ], finished: false),
      ], running: true);
      final open = find.byKey(const ValueKey('kit-step-open-detail'));
      await tester.ensureVisible(open);
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(
        tester.widget<KitCodeBlock>(find.byType(KitCodeBlock)).text,
        initial,
      );
      Navigator.of(tester.element(find.byType(KitViewer))).pop();
      await tester.pumpAndSettle();

      await mount(tester, [
        _message('a1', [_tool('a1', 'call-1', output: complete)]),
      ]);
      expect(open, findsOneWidget);
      await tester.ensureVisible(open);
      await tester.tap(open);
      await tester.pumpAndSettle();
      final viewer = find.byType(KitViewer);
      expect(viewer, findsOneWidget);
      final code = tester.widget<KitCodeBlock>(
        find.descendant(of: viewer, matching: find.byType(KitCodeBlock)),
      );
      expect(code.text, complete);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final entry in {
    'line limit': List.generate(
      200,
      (index) => 'output-line-$index',
    ).join('\n'),
    'character limit': ''.padRight(20000, 'x'),
  }.entries) {
    testWidgets('shell keeps the full payload at the ${entry.key}', (
      tester,
    ) async {
      await mount(tester, [
        _message('a1', [_tool('a1', 'call-1', output: entry.value)]),
      ]);
      final command = tester
          .widget<KitToolRow>(find.byType(KitToolRow))
          .command!;
      expect(command.output, entry.value);
      expect(command.fullOutput, isNull);
      expect(
        find.byKey(const ValueKey('kit-step-open-detail')),
        findsOneWidget,
      );
      expect(find.byType(KitViewer), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'show steps can be manually collapsed, collapse-all survives recycling',
    (tester) async {
      final expansions = <String, bool>{};
      final messages = [
        _message('a1', [
          _thought('a1'),
          _tool('a1', 'call-1'),
          _text('a1', 'An answer.'),
        ]),
      ];
      chat.debugSetTranscriptWorkExpanded(
        expansions,
        messages,
        true,
        reasoningExpanded: true,
      );
      await mount(
        tester,
        messages,
        expansions: expansions,
        reasoningExpanded: true,
      );
      expect(find.byType(ToolCard), findsOneWidget);
      // The card's own tap must win after the global Show steps action.
      await tester.tap(find.byKey(const Key('work-group-header')));
      await tester.pumpAndSettle();
      expect(find.byType(ToolCard), findsOneWidget);
      chat.debugSetTranscriptWorkExpanded(
        expansions,
        messages,
        false,
        reasoningExpanded: true,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await mount(
        tester,
        messages,
        expansions: expansions,
        reasoningExpanded: true,
      );
      expect(find.byType(ToolCard), findsOneWidget);
      await tester.tap(find.byKey(const Key('work-group-header')));
      await tester.pumpAndSettle();
      final thought = tester.widget<KitMessage>(
        find.byWidgetPredicate(
          (widget) =>
              widget is KitMessage && widget.kind == KitMessageKind.thought,
        ),
      );
      expect(thought.expanded, isFalse);
      expect(find.byKey(const ValueKey('kit-step-command')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('file steps preview only writes and at most ten diff lines', (
    tester,
  ) async {
    Part fileTool(
      String name,
      Map<String, dynamic> input, {
      Map<String, dynamic>? metadata,
    }) => Part(
      id: name,
      callID: name,
      messageID: 'a1',
      type: 'tool',
      toolName: name,
      toolState: ToolState(
        status: 'completed',
        input: input,
        output: 'tool receipt',
        metadata: metadata,
      ),
    );
    await mount(tester, [
      _message('a1', [
        fileTool('read', {'filePath': 'lib/read.dart'}),
        _text('a1', 'Read completed.'),
        fileTool('write', {
          'filePath': 'lib/written.dart',
          'content': 'void written() {}',
        }),
        _text('a1', 'File written.'),
        fileTool(
          'edit',
          {'filePath': 'lib/edited.dart'},
          metadata: {
            'filediff': {
              'additions': 12,
              'deletions': 1,
              'patch':
                  '@@ -1 +1,12 @@\n-old\n${List.generate(12, (i) => '+new-$i').join('\n')}',
            },
          },
        ),
      ]),
    ]);
    expect(find.text('Read: lib/read.dart'), findsOneWidget);
    expect(find.text('tool receipt'), findsNothing);
    expect(
      find.byKey(const ValueKey('kit-step-written-preview')),
      findsOneWidget,
    );
    final edit = tester.widgetList<KitToolRow>(find.byType(KitToolRow)).last;
    expect(edit.preview!.lines.length, 10);
    expect(edit.preview!.more, isTrue);
    expect((edit.added, edit.removed), (12, 1));
    final editTarget = find.byKey(const ValueKey('kit-step-open-detail')).last;
    await tester.ensureVisible(editTarget);
    await tester.tap(editTarget);
    await tester.pumpAndSettle();
    expect(find.byType(KitDiffView), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a produced Markdown file falls back to its project path', (
    tester,
  ) async {
    const file = ToolOutputFile(
      path: 'notes/result.md',
      url: 'https://example.invalid/result.md',
      mimeType: 'text/markdown',
      filename: 'result.md',
    );
    ToolOutputFile? requested;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ToolCard(
            toolName: 'write',
            state: ToolState(status: 'completed', outputFiles: [file]),
            filePreviewLoader: (value) async {
              requested = value;
              return FilePreviewData(
                name: value.displayName,
                text: '# Result loaded',
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tool-output-file')));
    await tester.pumpAndSettle();
    expect(requested, same(file));
    expect(find.byType(KitViewer), findsOneWidget);
    expect(find.text('Result loaded'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('fenced code opens a reader without treating it as a file link', (
    tester,
  ) async {
    final code = List.generate(15, (i) => 'print($i);').join('\n');
    await mount(tester, [
      _message('a1', [_text('a1', 'Example:\n\n```dart\n$code\n```')]),
    ]);
    final block = tester.widget<KitCodeBlock>(find.byType(KitCodeBlock));
    expect(block.caption, 'dart');
    expect(block.maxLines, 10);
      expect(block.copyText?.trimRight(), code);
    final open = find.text(
      lookupAppLocalizations(const Locale('en')).kitCodeOpenFull,
    );
    await tester.ensureVisible(open);
    await tester.tap(open);
    await tester.pumpAndSettle();
    final sheet = find.byKey(const ValueKey('chat-code-reader-sheet'));
    expect(sheet, findsOneWidget);
    final reader = tester.widget<KitCodeBlock>(
      find.descendant(of: sheet, matching: find.byType(KitCodeBlock)),
    );
    expect(reader.fill, isTrue);
      expect(reader.text.trimRight(), code);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final style in KitSurfaceStyle.values) {
    testWidgets(
      'Chinese conversation follows the app $style style and text-size setting',
      (tester) async {
        await mount(
          tester,
          [
            _message('a1', [
              _thought('a1'),
              _tool('a1', 'call-1'),
              _text('a1', '检查完成，正文独立展示。'),
            ]),
          ],
          locale: const Locale('zh'),
          textSize: KitTextSize.large,
          style: style,
          reasoningExpanded: true,
        );
        final context = tester.element(find.byType(KitTurnStatistics));
        expect(KitEffects.of(context).surfaceStyle, style);
        expect(MediaQuery.textScalerOf(context).scale(1), closeTo(1.15, .001));
        expect(
          KitText.styleOf(context, KitTextRole.body).fontFamily,
          AppTheme.sansFamily,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final dark in [false, true]) {
    testWidgets(
      'capture process-card layout with the shipped app theme, dark=$dark',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await mount(
          tester,
          [
            _message('u1', [
              _text('u1', 'Run the checks and explain the result.'),
            ], role: 'user'),
            _message('a1', [
              _text('a1', 'The reply stays readable above the process card.'),
              _thought('a1'),
              _tool('a1', 'call-1', output: 'All 12 checks passed.\nexit 0'),
              _text('a1', 'Done. The result is ready to review.'),
            ]),
          ],
          dark: dark,
          reasoningExpanded: true,
        );
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('conversation-preview')),
        );
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 2);
          try {
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            final output = File(
              'build/qa/conversation-${dark ? 'dark' : 'light'}.png',
            );
            await output.parent.create(recursive: true);
            await output.writeAsBytes(bytes!.buffer.asUint8List());
          } finally {
            image.dispose();
          }
        });
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
