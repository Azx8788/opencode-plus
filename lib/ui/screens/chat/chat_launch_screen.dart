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

/// How long a start may take before the page says it is slow. Not a deadline:
/// a cold start on a phone can honestly take this long (the in-app server is
/// still coming up), so the wait goes on — the line just stops pretending it
/// is about to finish, and the way out is already on screen either way.
const _slowAfter = Duration(seconds: 12);

/// The conversation this process has already opened, by server.
///
/// One per launch, and never a second one. The page beneath is rebuilt by
/// connection events, locale changes and the root's own branches, and a
/// start that lived in an auto-disposed provider made a fresh conversation
/// on every one of those rebuilds — the app could sit on "Preparing a new
/// conversation…" for good. A server's conversation is remembered here for
/// as long as the process lives; the next process starts over.
final _opened = <String, String>{};

/// The starts still running, by server, so a rebuild waits on the one that
/// is already going instead of starting another.
final _opening = <String, Future<String>>{};

/// Whether [profileID]'s conversation is still being made.
///
/// The root keeps the launch page up while it is, so a connection event in
/// the middle of the start — `startChatIn` re-opens the project, which
/// briefly takes the connection down — cannot swap the page for the
/// connecting card and back. That swap is what made the app look stuck on
/// "Preparing a new conversation…": every arrival started another
/// conversation.
bool chatLaunchIsStarting(String? profileID) =>
    profileID != null && _opening.containsKey(profileID);

/// The app's first screen once the server answers: a new conversation, open
/// and ready for the first message.
///
/// It draws nothing of its own for long — a line while the conversation is
/// being made, then the chat replaces this route — and it never flashes a
/// list. When there is no project to start in, or the server does not
/// answer, it says so and offers the ways forward: open a project, try
/// again, or go to the conversations already there. It never becomes a page
/// with nothing to press.
class ChatLaunchScreen extends ConsumerStatefulWidget {
  const ChatLaunchScreen({super.key});

  @override
  ConsumerState<ChatLaunchScreen> createState() => _ChatLaunchScreenState();
}

class _ChatLaunchScreenState extends ConsumerState<ChatLaunchScreen> {
  /// The server this page is starting a conversation for.
  String? _profileID;
  String? _sessionID;
  Object? _error;
  bool _asked = false;
  bool _leaving = false;

  /// The start has taken long enough that the line should stop promising it
  /// is about to finish. The wait itself goes on.
  bool _slow = false;
  Timer? _slowTimer;

  @override
  void initState() {
    super.initState();
    // Read here rather than in build: the first frame must not schedule the
    // start twice.
    _begin();
  }

  @override
  void dispose() {
    _slowTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final conn = ref.watch(connProvider);
    final profile = conn.profile;
    final l10n = AppLocalizations.of(context);
    if (profile == null) {
      // No server to start in: the root shows the servers page, so this is
      // only a frame or two. Still give the person a way forward.
      return _frame(_failed(l10n, const _NoProject(), canOpenProject: false));
    }
    if (_profileID != profile.id) {
      // Another server took over: what this page opened is not its.
      _profileID = profile.id;
      _sessionID = null;
      _error = null;
      _asked = false;
      _leaving = false;
      _slow = false;
    }
    if (!_asked) _begin();
    if (_sessionID != null) {
      _leaveSoon();
      return _frame(_waiting(l10n));
    }
    final error = _error;
    if (error != null) {
      return _frame(_failed(l10n, error, canOpenProject: error is _NoProject));
    }
    return _frame(_waiting(l10n));
  }

  /// Starts the conversation once per server. The result is kept in
  /// [_opened], so every later rebuild — a connection event, a locale
  /// change, this page being built again — reuses it instead of making
  /// another conversation.
  void _begin() {
    if (_asked) return;
    final conn = ref.read(connProvider);
    final profile = conn.profile;
    if (profile == null) return;
    _asked = true;
    _profileID = profile.id;
    _slow = false;
    _slowTimer?.cancel();
    _slowTimer = Timer(_slowAfter, () {
      if (!mounted) return;
      setState(() => _slow = true);
    });
    final opened = _opened[profile.id];
    if (opened != null) {
      _stopSlowClock();
      _sessionID = opened;
      return;
    }
    final start = _opening[profile.id] ??= _start(
      profile.id,
      conn,
      ref.read(chatsHostProvider),
    );
    unawaited(
      start.then(
        (sessionID) {
          if (!mounted || _profileID != profile.id) return;
          _stopSlowClock();
          setState(() => _sessionID = sessionID);
        },
        onError: (Object error) {
          if (!mounted || _profileID != profile.id) return;
          _stopSlowClock();
          setState(() => _error = error);
        },
      ),
    );
  }

  void _stopSlowClock() {
    _slowTimer?.cancel();
    _slowTimer = null;
    _slow = false;
  }

  /// The start, with the in-flight entry cleared only when it is still this
  /// start's.
  Future<String> _start(
    String profileID,
    ConnectionController conn,
    ChatsHost host,
  ) {
    late final Future<String> guarded;
    guarded = _create(profileID, conn, host).whenComplete(() {
      if (identical(_opening[profileID], guarded)) {
        _opening.remove(profileID);
      }
    });
    return guarded;
  }

  Future<String> _create(
    String profileID,
    ConnectionController conn,
    ChatsHost host,
  ) async {
    final remembered = host.source.lastUsedProjectDirectory?.trim() ?? '';
    final directory = remembered.isNotEmpty
        ? remembered
        : (conn.directory?.trim() ?? '');
    if (directory.isEmpty) throw const _NoProject();

    // Last launch's conversation, if the process was killed before its page
    // could delete it: an empty one goes now, so the history never grows a
    // row nobody wrote. Not awaited — this launch's chat must not wait on it.
    final previous = LaunchSessionRecord.read(conn.store.prefs);
    if (previous != null && previous.profileID == profileID) {
      unawaited(_discardIfEmpty(conn, previous.sessionID));
    }

    final sessionID = await host.source.startChatIn(directory);
    _opened[profileID] = sessionID;
    await LaunchSessionRecord.remember(
      conn.store.prefs,
      LaunchSessionRecord(profileID: profileID, sessionID: sessionID),
    );
    return sessionID;
  }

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

  /// Replaces this route with the conversation once it exists. Guarded so a
  /// rebuild cannot push twice, and so a profile that changed under it is
  /// never opened.
  void _leaveSoon() {
    if (_leaving) return;
    _leaving = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final sessionID = _sessionID;
      if (sessionID == null) return;
      final profile = ref.read(connProvider).profile;
      if (profile == null || profile.id != _profileID) {
        // Another server took over while the page was leaving: start over
        // on its own conversation rather than opening someone else's.
        setState(() {
          _leaving = false;
          _asked = false;
          _sessionID = null;
        });
        return;
      }
      try {
        unawaited(
          Navigator.of(context)
              .pushReplacementNamed<void, void>(
                '/chat/$sessionID',
                arguments: const ChatRouteArguments.newlyCreated(),
              )
              .catchError((Object error) {
                if (!mounted) return;
                // The route could not be opened (a page it needs is gone):
                // say so and let the person pick another way forward. The
                // conversation id goes, so the page stops trying to open it
                // on every frame.
                setState(() {
                  _leaving = false;
                  _sessionID = null;
                  _error = error;
                });
              }),
        );
      } catch (error) {
        setState(() {
          _leaving = false;
          _sessionID = null;
          _error = error;
        });
      }
    });
  }

  void _retry() {
    final profileID = _profileID;
    if (profileID != null) {
      _opened.remove(profileID);
      _opening.remove(profileID);
    }
    _slowTimer?.cancel();
    _slowTimer = null;
    setState(() {
      _error = null;
      _sessionID = null;
      _asked = false;
      _leaving = false;
      _slow = false;
    });
  }

  /// No project to start in: the person picks one, then this page tries
  /// again with it.
  Future<void> _openProject() async {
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
    _retry();
  }

  /// The way out that always works: the conversations already on this
  /// server, where a new one is one tap away.
  void _openHistory() {
    unawaited(Navigator.of(context).pushReplacementNamed('/history'));
  }

  Widget _waiting(AppLocalizations l10n) => KitStateView(
    key: const ValueKey('chat-launch-waiting'),
    icon: AppIconography.chat,
    title: _slow ? l10n.chatLaunchSlowTitle : l10n.chatLaunchStarting,
    body: _slow ? l10n.chatLaunchSlowBody : null,
    progress: const KitProgress.waiting(),
    tertiary: [
      KitAction(
        key: const ValueKey('chat-launch-history'),
        label: l10n.chatLaunchOpenHistory,
        onPressed: _openHistory,
      ),
    ],
  );

  Widget _failed(
    AppLocalizations l10n,
    Object error, {
    required bool canOpenProject,
  }) {
    final noProject = error is _NoProject;
    return KitStateView(
      key: const ValueKey('chat-launch-state'),
      icon: noProject ? AppIconography.folderOpen : AppIconography.warning,
      title: noProject
          ? l10n.chatLaunchNoProjectTitle
          : l10n.chatLaunchFailedTitle,
      tone: noProject ? AppStatusTone.neutral : AppStatusTone.failure,
      body: noProject
          ? l10n.chatLaunchNoProjectBody
          : productErrorText(error, l10n: l10n),
      // Without a project the way forward is picking one; anything else
      // only has trying again.
      primary: canOpenProject
          ? KitAction(
              key: const ValueKey('chat-launch-open-project'),
              label: l10n.chatLaunchOpenProject,
              icon: AppIconography.folderOpen,
              onPressed: () => unawaited(_openProject()),
            )
          : KitAction(
              key: const ValueKey('chat-launch-retry'),
              label: l10n.commonRetry,
              icon: AppIconography.restart,
              onPressed: _retry,
            ),
      secondary: canOpenProject
          ? KitAction(
              key: const ValueKey('chat-launch-retry'),
              label: l10n.commonRetry,
              icon: AppIconography.restart,
              onPressed: _retry,
            )
          : KitAction(
              key: const ValueKey('chat-launch-history'),
              label: l10n.chatLaunchOpenHistory,
              onPressed: _openHistory,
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
}
