import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/app_localizations.dart';
import '../../../state/connection.dart';
import '../../../state/launch_session.dart';
import '../../app_iconography.dart';
import '../../app_theme.dart' show AppStatusTone;
import '../../kit/kit.dart';
import '../../navigation/chat_route.dart';
import '../../widgets/product_states.dart' show productErrorText;
import '../chats/chats_host.dart';

/// The server has no project to start a conversation in.
class _NoProject implements Exception {
  const _NoProject();
}

/// The starts still in flight, by profile: one conversation per launch, even
/// when the root rebuilds under it (a connection event, a locale change) or
/// the page comes back while the first start is still running.
final _launching = <String, Future<String>>{};

/// The empty conversation the app opens into, one per arrival.
///
/// The first thing a person sees after the server answers is a chat, not a
/// list (the mock-up's order): this starts that conversation in the project
/// they were last in, or the server's own folder. Auto-disposed, so the next
/// arrival — a server chosen, a phone set up, a server removed — starts a
/// fresh one rather than reopening the conversation this launch already
/// used (which may since have been deleted).
final chatLaunchSessionProvider = FutureProvider.autoDispose
    .family<String, String>((ref, profileID) {
      return _launching[profileID] ??= () async {
        final conn = ref.read(connProvider);
        final host = ref.read(chatsHostProvider);
        final remembered = host.source.lastUsedProjectDirectory?.trim() ?? '';
        final directory = remembered.isNotEmpty
            ? remembered
            : (conn.directory?.trim() ?? '');
        if (directory.isEmpty) throw const _NoProject();

        // Last launch's conversation, if the process was killed before its
        // page could delete it: an empty one goes now, so the history never
        // grows a row nobody wrote. Not awaited — this launch's chat must
        // not wait on it.
        final previous = LaunchSessionRecord.read(conn.store.prefs);
        if (previous != null && previous.profileID == profileID) {
          unawaited(_discardIfEmpty(conn, previous.sessionID));
        }

        final sessionID = await host.source.startChatIn(directory);
        await LaunchSessionRecord.remember(
          conn.store.prefs,
          LaunchSessionRecord(profileID: profileID, sessionID: sessionID),
        );
        return sessionID;
      }().whenComplete(() => _launching.remove(profileID));
    });

/// Deletes [sessionID] when it still holds nothing. Best effort: when the
/// server cannot say, or cannot delete, the row stays as an ordinary empty
/// conversation and nothing interrupts the person.
Future<void> _discardIfEmpty(
  ConnectionController conn,
  String sessionID,
) async {
  if (conn.isIsolated) return;
  try {
    final api = await conn.prepareActionTransport();
    if (api == null) return;
    final page = await api.messagePage(sessionID, limit: 1);
    if (page.items.isNotEmpty || page.hasMore) return;
    await api.deleteSession(sessionID);
  } catch (_) {
    // See above: an empty conversation is harmless.
  }
}

/// The app's first screen once the server answers: a new conversation, open
/// and ready for the first message.
///
/// It draws nothing of its own for long — a line while the conversation is
/// being made, then the chat replaces this route — and it never flashes a
/// list. When there is no project to start in, it says so and offers the two
/// ways forward: open a project, or try again.
class ChatLaunchScreen extends ConsumerStatefulWidget {
  const ChatLaunchScreen({super.key});

  @override
  ConsumerState<ChatLaunchScreen> createState() => _ChatLaunchScreenState();
}

class _ChatLaunchScreenState extends ConsumerState<ChatLaunchScreen> {
  bool _leaving = false;

  @override
  Widget build(BuildContext context) {
    final conn = ref.watch(connProvider);
    final profile = conn.profile;
    final l10n = AppLocalizations.of(context);
    if (profile == null) return const SizedBox.shrink();
    final launch = ref.watch(chatLaunchSessionProvider(profile.id));
    if (launch case AsyncData(:final value)) {
      _leaveFor(value, profile.id);
      return _frame(
        KitProgressView(
          progress: KitProgress.waiting(caption: l10n.chatLaunchStarting),
        ),
      );
    }
    if (launch case AsyncError(:final error)) {
      final noProject = error is _NoProject;
      return _frame(
        KitStateView(
          key: const ValueKey('chat-launch-state'),
          icon: noProject ? AppIconography.folderOpen : AppIconography.warning,
          title: noProject
              ? l10n.chatLaunchNoProjectTitle
              : l10n.chatLaunchFailedTitle,
          tone: noProject ? AppStatusTone.neutral : AppStatusTone.failure,
          body: noProject
              ? l10n.chatLaunchNoProjectBody
              : productErrorText(error, l10n: l10n),
          // Without a project the way forward is picking one; a failed
          // start only has trying again.
          primary: noProject
              ? KitAction(
                  key: const ValueKey('chat-launch-open-project'),
                  label: l10n.chatLaunchOpenProject,
                  icon: AppIconography.folderOpen,
                  onPressed: () => unawaited(_openProject(profile.id)),
                )
              : KitAction(
                  key: const ValueKey('chat-launch-retry'),
                  label: l10n.commonRetry,
                  icon: AppIconography.restart,
                  onPressed: () => _retry(profile.id),
                ),
          secondary: noProject
              ? KitAction(
                  key: const ValueKey('chat-launch-retry'),
                  label: l10n.commonRetry,
                  icon: AppIconography.restart,
                  onPressed: () => _retry(profile.id),
                )
              : null,
        ),
      );
    }
    return _frame(
      KitProgressView(
        progress: KitProgress.waiting(caption: l10n.chatLaunchStarting),
      ),
    );
  }

  /// One page frame for every state here: a page with no bar, so the ground
  /// and the safe area are the app's and the wait is centred. Scrollable, so
  /// a long failure at large text still fits.
  Widget _frame(Widget child) => KitScreen(
    page: true,
    body: Center(child: SingleChildScrollView(child: child)),
  );

  /// Replaces this route with the conversation once it exists. Guarded so a
  /// rebuild (a connection event) cannot push twice, and so a profile that
  /// changed under it is never opened.
  void _leaveFor(String sessionID, String profileID) {
    if (_leaving) return;
    _leaving = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (ref.read(connProvider).profile?.id != profileID) return;
      unawaited(
        Navigator.of(context).pushReplacementNamed(
          '/chat/$sessionID',
          arguments: const ChatRouteArguments.newlyCreated(),
        ),
      );
    });
  }

  void _retry(String profileID) {
    _leaving = false;
    ref.invalidate(chatLaunchSessionProvider(profileID));
  }

  /// No project to start in: the person picks one, then this page tries
  /// again with it.
  Future<void> _openProject(String profileID) async {
    final host = ref.read(chatsHostProvider);
    final directory = await host.openProject(context);
    if (!mounted || directory == null || directory.trim().isEmpty) return;
    // The chosen folder becomes the one this launch starts in, even when a
    // remembered one from another day would otherwise win.
    try {
      await host.source.rememberLastUsedProject(directory);
    } catch (_) {
      // Not fatal: the connection's own folder is the fallback.
    }
    if (!mounted) return;
    _retry(profileID);
  }
}
