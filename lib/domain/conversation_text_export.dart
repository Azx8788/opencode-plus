import 'models.dart';

/// The person's readable conversation, not a server transfer/backup document.
/// Text is kept verbatim; export is explicit and the UI warns about privacy.
String conversationTextExport({
  required String title,
  required Iterable<MessageWithParts> messages,
  required String userLabel,
  required String assistantLabel,
  bool includeProcess = false,
}) {
  final out = StringBuffer('$title\n');
  for (final message in messages) {
    final content = conversationMessageText(
      message,
      includeProcess: includeProcess,
    );
    if (content.isEmpty) continue;
    final role = message.info.role == 'user' ? userLabel : assistantLabel;
    out.write('\n$role\n$content\n');
  }
  return out.toString();
}

String conversationMessageText(
  MessageWithParts message, {
  bool includeProcess = false,
}) {
  final content = <String>[];
  for (final part in message.parts) {
    if (part.type == 'text' && !part.synthetic && part.text.trim().isNotEmpty) {
      content.add(part.text);
    } else if (includeProcess &&
        part.type == 'reasoning' &&
        part.text.isNotEmpty) {
      content.add(part.text);
    } else if (includeProcess && part.type == 'tool') {
      content.add(
        [
          part.toolName ?? 'Tool',
          if (part.toolState.inputJson case final input? when input.isNotEmpty)
            input,
          if (part.toolState.output case final output? when output.isNotEmpty)
            output,
        ].join('\n'),
      );
    } else if (part.type == 'file' && part.filename != null) {
      content.add('[${part.filename}]');
    }
  }
  if (includeProcess && message.info.errorText != null) {
    content.add(message.info.errorText!);
  }
  return content.join('\n\n');
}
