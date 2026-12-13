import 'package:flutter/foundation.dart';

import '../domain/models.dart';
import 'channel_identity.dart';
import 'channel_message.dart';
import 'channel_sessions.dart';

/// A prompt on its way to the agent, with the conversation it belongs to.
@immutable
class ChannelPromptRequest {
  const ChannelPromptRequest({
    required this.conversation,
    required this.message,
    required this.text,
    this.binding,
  });

  final ConversationKey conversation;
  final ChannelMessage message;
  final String text;

  /// The session this conversation was already bound to, when there is one.
  /// The port reuses it instead of opening a second session for the same chat.
  final ChannelSessionBinding? binding;
}

/// One finished assistant message, with the identity needed to deliver it
/// exactly once.
///
/// The text alone is not enough: the same sentence can be produced by two
/// turns, and a turn that is followed immediately by another must not have its
/// answer mistaken for the next one's. [messageId] is the server's own id; it
/// is empty only on gateways that do not expose one.
@immutable
class ChannelAgentReply {
  const ChannelAgentReply({required this.text, this.messageId = ''});

  final String text;
  final String messageId;

  bool get isEmpty => text.trim().isEmpty;
}

/// One model a channel may switch a conversation to.
///
/// The list comes from the app's configured providers: the channel never
/// invents a model, an endpoint or a credential.
@immutable
class ChannelModelOption {
  const ChannelModelOption({
    required this.ref,
    required this.name,
    required this.providerName,
  });

  final ModelRef ref;
  final String name;
  final String providerName;

  String get label => '$name · $providerName';
}

/// What the channel layer is allowed to ask of the agent.
///
/// This is the only door between messaging and the agent core. It has no
/// method that creates a session out of nothing, no tool access and no way to
/// approve a permission request: those stay in the app, where the person is.
abstract class ChannelAgentPort {
  /// Sends [request] as an ordinary agent prompt and returns the session it
  /// landed in. Throws when the app is not connected or no project is open.
  Future<String> sendPrompt(ChannelPromptRequest request);

  /// Interrupts the task running in [sessionID]. A null session means "stop
  /// whatever this channel is currently driving", which is what a `/stop`
  /// typed before any conversation was bound needs.
  Future<void> stopTask(String? sessionID);

  /// The last finished assistant text of [sessionID], or null when the last
  /// turn produced none.
  Future<String?> latestReply(String sessionID);

  /// The same reply, with the server's message id when the gateway exposes
  /// one. The default keeps gateways that only have text working: they lose
  /// id-based de-duplication, not delivery.
  Future<ChannelAgentReply?> latestReplyInfo(String sessionID) async {
    final text = await latestReply(sessionID);
    return text == null ? null : ChannelAgentReply(text: text);
  }

  /// One line describing the local agent, for `/status`.
  String statusText();

  /// Whether [sessionID] is executing a turn right now.
  bool isBusy(String sessionID);

  /// False in this build: approvals happen in the app's own permission UI.
  /// A channel that cannot answer safely must not pretend it can.
  bool get supportsPermissionAnswers => false;

  Future<void> answerPermission(String sessionID, {required bool allow}) async {
    throw UnsupportedError('This app answers permissions in its own UI.');
  }

  /// The chat models this channel can switch to. Empty by default: a channel
  /// that has no model picker keeps sending `/model` to the agent as text.
  List<ChannelModelOption> get modelOptions => const [];

  /// The model [sessionID] sends with; the app's default when the session has
  /// no choice of its own. An empty [sessionID] means "before any session".
  ModelRef? modelFor(String sessionID) => null;

  /// Switches [sessionID] to [option]. Returns the model now in effect, or
  /// null when the choice was refused (unknown, disabled, not connected).
  Future<ModelRef?> selectModelFor(
    String sessionID,
    ChannelModelOption option,
  ) async => null;

  /// Drops the session's own choice and follows the app default again.
  Future<ModelRef?> resetModelFor(String sessionID) async => null;
}
