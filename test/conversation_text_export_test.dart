import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/domain/conversation_text_export.dart';
import 'package:opencode_mobile/domain/models.dart';

MessageWithParts message(
  String id,
  String role,
  List<Part> parts, {
  String? error,
}) => MessageWithParts(
  info: MessageInfo(
    id: id,
    sessionID: 'session',
    role: role,
    errorText: error,
  ),
  parts: parts,
);

Part text(String value, {bool synthetic = false}) =>
    Part(id: 'text', type: 'text', text: value, synthetic: synthetic);

void main() {
  test('keeps the person and model words in reading order', () {
    final out = conversationTextExport(
      title: 'Fix the header',
      messages: [
        message('u1', 'user', [text('Make it shorter.')]),
        message('a1', 'assistant', [text('Done. The header is one row now.')]),
      ],
      userLabel: 'You',
      assistantLabel: 'OpenCode',
    );

    expect(out, 'Fix the header\n\nYou\nMake it shorter.\n\n'
        'OpenCode\nDone. The header is one row now.\n');
  });

  test('leaves out synthetic prompts and hidden process by default', () {
    final out = conversationTextExport(
      title: 'Title',
      messages: [
        message('u1', 'user', [text('Hidden', synthetic: true)]),
        message('a1', 'assistant', [
          text('Visible.'),
          Part(id: 'r', type: 'reasoning', text: 'A private thought.'),
          Part(
            id: 't',
            type: 'tool',
            toolName: 'shell',
            toolState: ToolState(
              status: 'completed',
              inputJson: '{"command":"ls"}',
              output: 'a',
            ),
          ),
        ]),
      ],
      userLabel: 'You',
      assistantLabel: 'OpenCode',
    );

    expect(out, contains('Visible.'));
    expect(out, isNot(contains('Hidden')));
    expect(out, isNot(contains('private thought')));
    expect(out, isNot(contains('"command"')));
  });

  test('process adds reasoning, tool input and output, and errors', () {
    final out = conversationTextExport(
      title: 'Title',
      messages: [
        message(
          'a1',
          'assistant',
          [
            Part(id: 'r', type: 'reasoning', text: 'A private thought.'),
            Part(
              id: 't',
              type: 'tool',
              toolName: 'shell',
              toolState: ToolState(
                status: 'completed',
                inputJson: '{"command":"ls"}',
                output: 'a',
              ),
            ),
          ],
          error: 'The run stopped.',
        ),
      ],
      userLabel: 'You',
      assistantLabel: 'OpenCode',
      includeProcess: true,
    );

    expect(out, contains('A private thought.'));
    expect(out, contains('shell'));
    expect(out, contains('{"command":"ls"}'));
    expect(out, contains('The run stopped.'));
  });

  test('an empty message is not written as a blank section', () {
    final out = conversationTextExport(
      title: 'Title',
      messages: [message('a1', 'assistant', [])],
      userLabel: 'You',
      assistantLabel: 'OpenCode',
    );
    expect(out, 'Title\n');
  });
}