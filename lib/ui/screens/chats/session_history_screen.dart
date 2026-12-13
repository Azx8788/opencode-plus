import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/chat_feed.dart';
import '../../../domain/relative_age.dart';
import '../../../l10n/app_localizations.dart';
import '../../../state/connection.dart';
import '../../../state/temporary_chats.dart';
import '../../app_iconography.dart';
import '../../app_theme.dart';
import '../../kit/kit.dart';
import '../../widgets/product_states.dart' show productErrorText;
import '../../widgets/server_switcher_sheet.dart';
import '../../widgets/session_title.dart';
import '../session_destination_sheet.dart';
import '../settings_screen.dart';
import 'chats_host.dart';

/// Every conversation in one full-screen list: opened from the chat's menu
/// (hamburger), it is the history the mock-up asks for — a title that switches
/// the agent, a search over titles, one project tab per project, a funnel for
/// the time window and the project, and Settings under the list.
///
/// The rows are the conversations feed's own, so a row says what the Chats
/// list says: the title in the person's words, the project, the agent, the
/// state and when it last moved. A temporary chat never shows here.
class SessionHistoryScreen extends ConsumerStatefulWidget {
  const SessionHistoryScreen({super.key});

  @override
  ConsumerState<SessionHistoryScreen> createState() =>
      _SessionHistoryScreenState();
}

enum _HistoryTime { all, today, week, month }

class _HistoryFilter {
  const _HistoryFilter(this.time, this.project);

  final _HistoryTime time;
  final String? project;
}

class _SessionHistoryScreenState extends ConsumerState<SessionHistoryScreen> {
  static final _noChanges = ValueNotifier<int>(0);

  final _search = TextEditingController();
  String _query = '';
  _HistoryTime _time = _HistoryTime.all;
  String? _project;
  String? _openingID;
  String? _notice;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final host = ref.watch(chatsHostProvider);
    return ListenableBuilder(
      listenable: host.listenable ?? _noChanges,
      builder: (context, _) => _body(context, host),
    );
  }

  Widget _body(BuildContext context, ChatsHost host) {
    final conn = ref.watch(connProvider);
    final l10n = AppLocalizations.of(context);
    final projects = host.source.projectSummaries
        .where((project) => project.chatCount > 0)
        .toList();
    final snapshot = host.source.chatFeed(const ChatFeedFilter());
    final now = clock.now();
    final items = snapshot.items
        .where((item) => !TemporaryChats.isActive(item.sessionID))
        .where((item) => _matchesProject(item))
        .where((item) => _matchesTime(item, now))
        .where((item) => _matchesQuery(item))
        .toList();

    final pinned = <ChatFeedItem>[];
    final todays = <ChatFeedItem>[];
    final earlier = <ChatFeedItem>[];
    for (final item in items) {
      if (_isPinned(conn, item)) {
        pinned.add(item);
      } else if (_isToday(item, now)) {
        todays.add(item);
      } else {
        earlier.add(item);
      }
    }
    int newestFirst(ChatFeedItem a, ChatFeedItem b) =>
        b.lastActivity.compareTo(a.lastActivity);
    pinned.sort(newestFirst);
    todays.sort(newestFirst);
    earlier.sort(newestFirst);

    return KitScreen(
      width: KitScreenWidth.reading,
      topBar: KitTopBar(
        title: l10n.historyTitle,
        subtitle: conn.profile?.name,
        exit: KitTopBarExit.close,
        onTitleTap: () => unawaited(_switchAgent(conn)),
        titleTapLabel: l10n.historySwitchAgent,
        titleKey: const ValueKey('history-title'),
        actions: [
          KitAction(
            key: const ValueKey('history-filters'),
            icon: AppIconography.filter,
            label: l10n.kitSearchFilter,
            onPressed: () => unawaited(_showFilters(projects)),
          ),
        ],
      ),
      search: KitSearchField(
        label: l10n.historySearchLabel,
        controller: _search,
        onChanged: (value) =>
            setState(() => _query = value.trim().toLowerCase()),
        resultCount: _query.isEmpty ? null : items.length,
        fieldKey: const ValueKey('history-search'),
      ),
      header: [
        if (projects.isNotEmpty)
          KitFilterChips(
            chips: [
              KitFilterChip(
                key: const ValueKey('history-tab-all'),
                label: l10n.historyAll,
                selected: _project == null,
                onPressed: () => setState(() => _project = null),
              ),
              for (final project in projects)
                KitFilterChip(
                  key: ValueKey('history-tab-${project.directory}'),
                  label: KitBidi.auto(project.name),
                  selected: _project == project.directory,
                  onPressed: () =>
                      setState(() => _project = project.directory),
                ),
            ],
          ),
      ],
      loading: snapshot.loading && items.isEmpty,
      loadingLabel: l10n.historyTitle,
      body: KitRefresh(
        onRefresh: host.source.refreshChatFeed,
        child: _list(context, host, conn, l10n, items, pinned, todays, earlier),
      ),
      bottom: _bottomBar(context, host, conn, l10n),
    );
  }

  Widget _list(
    BuildContext context,
    ChatsHost host,
    ConnectionController conn,
    AppLocalizations l10n,
    List<ChatFeedItem> items,
    List<ChatFeedItem> pinned,
    List<ChatFeedItem> todays,
    List<ChatFeedItem> earlier,
  ) {
    final tokens = KitTokens.of(context);
    if (items.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.only(bottom: KitScreen.endPadding(context)),
        children: [
          if (_notice != null) _noticeRow(context, l10n),
          KitStateView(
            key: const ValueKey('history-empty'),
            icon: AppIconography.history,
            title: _query.isEmpty
                ? l10n.chatsHomeEmptyTitle
                : l10n.chatsHomeNoMatchTitle,
            body: _query.isEmpty ? null : l10n.chatsHomeNoMatchBody,
            primary: _query.isEmpty
                ? null
                : KitAction(
                    key: const ValueKey('history-clear-search'),
                    label: l10n.commonClearSearch,
                    onPressed: () {
                      _search.clear();
                      setState(() => _query = '');
                    },
                  ),
          ),
        ],
      );
    }
    final now = clock.now();
    Widget rowFor(ChatFeedItem item) => _row(context, host, conn, item, now);
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.only(bottom: KitScreen.endPadding(context)),
      children: [
        if (_notice != null) _noticeRow(context, l10n),
        if (pinned.isNotEmpty)
          KitRowGroup(
            key: const ValueKey('history-group-pinned'),
            label: l10n.historyPinned,
            children: [for (final item in pinned) rowFor(item)],
          ),
        if (todays.isNotEmpty)
          KitRowGroup(
            key: const ValueKey('history-group-today'),
            label: l10n.chatsHomeToday,
            children: [for (final item in todays) rowFor(item)],
          ),
        if (earlier.isNotEmpty)
          KitRowGroup(
            key: const ValueKey('history-group-earlier'),
            label: l10n.chatsHomeEarlier,
            children: [for (final item in earlier) rowFor(item)],
          ),
        SizedBox(height: tokens.space3),
      ],
    );
  }

  Widget _noticeRow(BuildContext context, AppLocalizations l10n) {
    final tokens = KitTokens.of(context);
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        tokens.gutter,
        tokens.space2,
        tokens.gutter,
        0,
      ),
      child: KitNotice(
        key: const ValueKey('history-notice'),
        message: _notice!,
        tone: AppStatusTone.failure,
        icon: AppIconography.warning,
        onDismiss: () => setState(() => _notice = null),
      ),
    );
  }

  Widget _row(
    BuildContext context,
    ChatsHost host,
    ConnectionController conn,
    ChatFeedItem item,
    DateTime now,
  ) {
    final l10n = AppLocalizations.of(context);
    final opening = _openingID == item.sessionID;
    final (String? state, KitFeedStateTone tone) = opening
        ? (l10n.chatsHomeOpening, KitFeedStateTone.running)
        : switch (item.status) {
            ChatStatus.needsYou => (
              l10n.chatsHomeNeedsYou,
              KitFeedStateTone.needsYou,
            ),
            ChatStatus.running => (
              l10n.chatsHomeRowWorking,
              KitFeedStateTone.running,
            ),
            ChatStatus.failed => (
              l10n.chatsHomeFailed,
              KitFeedStateTone.quiet,
            ),
            _ when item.finishedUnseen && item.stoppedByPerson => (
              l10n.chatsHomeStopped,
              KitFeedStateTone.quiet,
            ),
            _ when item.finishedUnseen => (
              l10n.chatsHomeDone,
              KitFeedStateTone.done,
            ),
            _ => (null, KitFeedStateTone.quiet),
          };
    final facts = <String>[
      if (item.projectName.isNotEmpty) KitBidi.auto(item.projectName),
      relativeAgeLabel(
        now.difference(item.lastActivity),
        at: item.lastActivity,
        l10n: l10n,
      ),
    ];
    final title = presentedSessionTitleText(item.title, l10n: l10n);
    final owner = conn.connectionForRow(item);
    final pinned = _isPinned(conn, item);
    final canPin = _canPin(conn, item);
    final canMove =
        owner != null &&
        identical(owner, conn) &&
        conn.capabilities.projectManagement;
    final row = KitRow(
      key: ValueKey('history-row-${item.sessionID}'),
      leading: item.status == ChatStatus.needsYou
          ? KitNeedsYou.mark(
              key: ValueKey('history-needs-you-${item.sessionID}'),
            )
          : item.status == ChatStatus.running
          ? const KitTaskMark(state: KitTaskState.working)
          : KitRow.icon(context, AppIconography.chat),
      title: title,
      titleMaxLines: 2,
      supporting: state == null && facts.isEmpty
          ? null
          : TextSpan(
              children: [
                if (state != null)
                  TextSpan(
                    text: state,
                    style: KitText.styleOf(
                      context,
                      KitTextRole.label,
                      tone: tone == KitFeedStateTone.needsYou
                          ? KitTextTone.attention
                          : KitTextTone.primary,
                    ),
                  ),
                if (facts.isNotEmpty)
                  TextSpan(
                    text: state == null
                        ? facts.join(' · ')
                        : ' · ${facts.join(' · ')}',
                  ),
              ],
            ),
      supportingMaxLines: 2,
      onTap: opening ? null : () => unawaited(_open(host, item)),
      menuLabel: l10n.globalSessionsActions,
      menu: [
        KitMenuItem(
          key: ValueKey('history-open-${item.sessionID}'),
          label: l10n.globalSessionsOpen,
          icon: AppIconography.externalLink,
          onSelected: () => unawaited(_open(host, item)),
        ),
        if (owner != null)
          KitMenuItem(
            key: ValueKey('history-rename-${item.sessionID}'),
            label: l10n.chatUiRenameSession,
            icon: AppIconography.text,
            onSelected: () =>
                unawaited(_rename(context, host, conn, item)),
          ),
        if (canPin)
          KitMenuItem(
            key: ValueKey('history-pin-${item.sessionID}'),
            label: pinned
                ? l10n.sessionRelationsUnpin(title)
                : l10n.sessionRelationsPin(title),
            icon: AppIconography.pin,
            onSelected: () => unawaited(_togglePin(conn, item, pinned)),
          ),
        if (canMove)
          KitMenuItem(
            key: ValueKey('history-move-${item.sessionID}'),
            label: l10n.e7SharedMoveSession,
            icon: AppIconography.folders,
            onSelected: () => unawaited(_move(host, conn, item)),
          ),
        if (host.canDeleteConversation(item))
          KitMenuItem(
            key: ValueKey('history-delete-${item.sessionID}'),
            label: l10n.sessionMenuDelete,
            icon: AppIconography.delete,
            destructive: true,
            onSelected: () => unawaited(
              _confirmDelete(context, host, item),
            ),
          ),
      ],
    );
    if (!host.canDeleteConversation(item)) return row;
    return Dismissible(
      key: ValueKey('history-dismiss-${item.sessionID}'),
      direction: DismissDirection.endToStart,
      background: _deleteBackground(context),
      confirmDismiss: (_) async {
        await _confirmDelete(context, host, item);
        // The refreshed feed takes the row out; the swipe itself never
        // removes it, so a failed delete leaves the row in place.
        return false;
      },
      child: row,
    );
  }

  Widget _deleteBackground(BuildContext context) {
    final tokens = KitTokens.of(context);
    return Container(
      color: tokens.roles.surface2,
      alignment: AlignmentDirectional.centerEnd,
      padding: EdgeInsetsDirectional.only(end: tokens.gutter),
      child: Icon(AppIconography.delete, color: tokens.roles.text2),
    );
  }

  Widget _bottomBar(
    BuildContext context,
    ChatsHost host,
    ConnectionController conn,
    AppLocalizations l10n,
  ) {
    final tokens = KitTokens.of(context);
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        tokens.gutter,
        tokens.space2,
        tokens.gutter,
        tokens.space3,
      ),
      child: Row(
        children: [
          KitIconButton(
            key: const ValueKey('history-settings'),
            icon: AppIconography.settingsGear,
            tooltip: l10n.librarySettingsTitle,
            round: true,
            onPressed: () => unawaited(_openSettings(conn)),
          ),
          SizedBox(width: tokens.space2),
          Expanded(
            child: KitButton.primary(
              key: const ValueKey('history-new-chat'),
              label: l10n.chatsHomeNewChat,
              icon: AppIconography.add,
              onPressed: () => unawaited(_newChat(host, conn)),
            ),
          ),
        ],
      ),
    );
  }

  bool _isToday(ChatFeedItem item, DateTime now) {
    final at = item.lastActivity.toLocal();
    final n = now.toLocal();
    return at.year == n.year && at.month == n.month && at.day == n.day;
  }

  bool _matchesQuery(ChatFeedItem item) =>
      _query.isEmpty || item.title.toLowerCase().contains(_query);

  bool _matchesProject(ChatFeedItem item) =>
      _project == null ||
      ConnectionController.sameDirectoryPath(item.directory, _project!);

  bool _matchesTime(ChatFeedItem item, DateTime now) => switch (_time) {
    _HistoryTime.all => true,
    _HistoryTime.today => _isToday(item, now),
    _HistoryTime.week =>
      now.difference(item.lastActivity) <= const Duration(days: 7),
    _HistoryTime.month =>
      now.difference(item.lastActivity) <= const Duration(days: 30),
  };

  /// Pins are kept per project folder, so only a row in the folder the
  /// connection sits in can carry one.
  bool _canPin(ConnectionController conn, ChatFeedItem item) =>
      conn.canPinSessions &&
      item.directory.isNotEmpty &&
      ConnectionController.sameDirectoryPath(
        conn.directory ?? '',
        item.directory,
      );

  bool _isPinned(ConnectionController conn, ChatFeedItem item) =>
      _canPin(conn, item) && conn.isSessionPinned(item.sessionID);

  Future<void> _open(ChatsHost host, ChatFeedItem item) async {
    if (_openingID != null) return;
    setState(() {
      _openingID = item.sessionID;
      _notice = null;
    });
    final problem = await host.openChat(context, item);
    if (!mounted) return;
    setState(() {
      _openingID = null;
      _notice = problem;
    });
  }

  Future<void> _rename(
    BuildContext context,
    ChatsHost host,
    ConnectionController conn,
    ChatFeedItem item,
  ) async {
    final owner = conn.connectionForRow(item);
    if (owner == null) return;
    final l10n = AppLocalizations.of(context);
    await showKitInputDialog(
      context,
      title: l10n.chatUiRenameSession,
      label: l10n.chatUiTitle,
      confirmLabel: l10n.chatUiRename,
      initial: item.title,
      dialogKey: const ValueKey('history-rename-dialog'),
      fieldKey: const ValueKey('history-rename-title'),
      validate: (value) =>
          value.trim().isEmpty ? l10n.chatRenameEmpty : null,
      onSubmit: (value) async {
        try {
          await owner.renameSession(item.sessionID, value.trim());
          await host.source.refreshChatFeed();
          return null;
        } catch (error) {
          return productErrorText(error, l10n: l10n);
        }
      },
    );
    if (mounted) setState(() {});
  }

  Future<void> _togglePin(
    ConnectionController conn,
    ChatFeedItem item,
    bool pinned,
  ) async {
    try {
      await conn.setSessionPinned(
        item.sessionID,
        !pinned,
        locationRevision: conn.locationRevision,
      );
      if (mounted) setState(() {});
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _notice = AppLocalizations.of(
          context,
        ).e7SharedCouldNotUpdateThePinReturnAnd,
      );
    }
  }

  Future<void> _move(
    ChatsHost host,
    ConnectionController conn,
    ChatFeedItem item,
  ) async {
    final owner = conn.connectionForRow(item);
    if (owner == null) return;
    await showSessionDestinationSheet(
      context,
      controller: owner,
      sessionID: item.sessionID,
      mode: SessionDestinationMode.move,
    );
    if (!mounted) return;
    unawaited(host.source.refreshChatFeed());
  }

  Future<bool> _confirmDelete(
    BuildContext context,
    ChatsHost host,
    ChatFeedItem item,
  ) async {
    final l10n = AppLocalizations.of(context);
    final title = presentedSessionTitleText(item.title, l10n: l10n);
    final done = await showKitConfirm(
      context,
      title: l10n.sessionDeleteTitle(title),
      body: l10n.sessionDeleteBody,
      confirmLabel: l10n.sessionMenuDelete,
      kind: KitConfirmKind.destructive,
      icon: AppIconography.delete,
      confirmKey: const ValueKey('history-delete-confirm'),
      action: () => host.deleteConversation(item),
    );
    if (mounted) setState(() => _notice = null);
    return done;
  }

  Future<void> _newChat(ChatsHost host, ConnectionController conn) async {
    final l10n = AppLocalizations.of(context);
    final directory =
        _project ??
        host.source.lastUsedProjectDirectory ??
        conn.directory ??
        '';
    if (directory.trim().isEmpty) {
      setState(() => _notice = l10n.chatsHomeOpenFailed);
      return;
    }
    try {
      final sessionID = await host.source.startChatIn(directory);
      if (!mounted) return;
      await Navigator.of(context).pushNamed('/chat/$sessionID');
    } catch (error) {
      if (!mounted) return;
      setState(() => _notice = productErrorText(error, l10n: l10n));
    }
  }

  Future<void> _openSettings(ConnectionController conn) => pushKitPage<void>(
    context,
    (_) => SettingsScreen(controller: conn),
  );

  /// The title is the agent switcher the mock-up points at: the same sheet
  /// the shell's server pill opens.
  Future<void> _switchAgent(ConnectionController conn) async {
    final navigator = Navigator.of(context);
    final choice = await showServerSwitcher(context, conn);
    if (choice == null || !mounted || !navigator.mounted) return;
    if (choice is ServerSwitcherOpenServers) {
      unawaited(navigator.pushNamed('/servers', arguments: choice.request));
    } else if (choice is ServerSwitcherOpenChat) {
      final host = ref.read(chatsHostProvider);
      final problem = await host.openChat(context, choice.item);
      if (!mounted) return;
      if (problem != null) setState(() => _notice = problem);
    }
  }

  Future<void> _showFilters(List<ProjectSummary> projects) async {
    final l10n = AppLocalizations.of(context);
    final choice = await showKitSheet<_HistoryFilter>(
      context,
      title: l10n.historyFilterTitle,
      icon: AppIconography.filter,
      sheetKey: const ValueKey('history-filter-sheet'),
      body: (_) => _HistoryFilterSheet(
        time: _time,
        project: _project,
        projects: projects,
      ),
    );
    if (choice == null || !mounted) return;
    setState(() {
      _time = choice.time;
      _project = choice.project;
    });
  }
}

class _HistoryFilterSheet extends StatelessWidget {
  const _HistoryFilterSheet({
    required this.time,
    required this.project,
    required this.projects,
  });

  final _HistoryTime time;
  final String? project;
  final List<ProjectSummary> projects;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tokens = KitTokens.of(context);
    void pick({_HistoryTime? nextTime, String? nextProject, bool all = false}) {
      Navigator.of(context).pop(
        _HistoryFilter(
          nextTime ?? time,
          all ? null : (nextProject ?? project),
        ),
      );
    }

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          KitRowGroup(
            label: l10n.historyTimeLabel,
            children: [
              _filterRow(
                context,
                key: const ValueKey('history-filter-all-time'),
                icon: AppIconography.history,
                label: l10n.historyTimeAll,
                selected: time == _HistoryTime.all,
                onTap: () => pick(nextTime: _HistoryTime.all),
              ),
              _filterRow(
                context,
                key: const ValueKey('history-filter-today'),
                icon: AppIconography.timer,
                label: l10n.chatsHomeToday,
                selected: time == _HistoryTime.today,
                onTap: () => pick(nextTime: _HistoryTime.today),
              ),
              _filterRow(
                context,
                key: const ValueKey('history-filter-week'),
                icon: AppIconography.timer,
                label: l10n.historyTimeWeek,
                selected: time == _HistoryTime.week,
                onTap: () => pick(nextTime: _HistoryTime.week),
              ),
              _filterRow(
                context,
                key: const ValueKey('history-filter-month'),
                icon: AppIconography.timer,
                label: l10n.historyTimeMonth,
                selected: time == _HistoryTime.month,
                onTap: () => pick(nextTime: _HistoryTime.month),
              ),
            ],
          ),
          SizedBox(height: tokens.space3),
          KitRowGroup(
            label: l10n.historyProjectLabel,
            children: [
              _filterRow(
                context,
                key: const ValueKey('history-filter-all-projects'),
                icon: AppIconography.folders,
                label: l10n.chatsHomeAllProjects,
                selected: project == null,
                onTap: () => pick(all: true),
              ),
              for (final entry in projects)
                _filterRow(
                  context,
                  key: ValueKey('history-filter-project-${entry.directory}'),
                  icon: AppIconography.folderOpen,
                  label: KitBidi.auto(entry.name),
                  selected: project == entry.directory,
                  onTap: () => pick(nextProject: entry.directory),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _filterRow(
    BuildContext context, {
    required Key key,
    required IconData icon,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) => KitRow(
    key: key,
    leading: KitRowIcon(icon, current: selected),
    title: label,
    onTap: onTap,
  );
}
