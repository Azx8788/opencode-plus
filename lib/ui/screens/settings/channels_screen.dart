import 'dart:async';

import 'package:flutter/material.dart';

import 'manager_agent_screen.dart';

import '../../../builtin/builtin_server.dart' show looksLikeInAppServer;
import '../../../builtin/llbot_deployment.dart';
import '../../../builtin/snowluma_deployment.dart';
import '../../../channels/channel_capabilities.dart';
import '../../../channels/channel_config.dart';
import '../../../channels/channel_hub.dart';
import '../../../channels/channel_provider.dart';
import '../../../channels/providers/onebot11_provider.dart' show OneBotGroup;
import '../../../platform/platform_capabilities.dart';
import '../../../state/connection.dart';
import '../../app_iconography.dart';
import '../../../telegram/telegram_bot.dart';
import '../../app_theme.dart' show AppStatusTone;
import '../../kit/kit.dart';
import 'local_llbot_screen.dart';
import 'local_snowluma_screen.dart';
import 'snowluma_setup_screen.dart';
import 'telegram_bot_screen.dart';

/// 消息渠道: the one door to every messaging channel.
///
/// Channel configuration, the phone's SnowLuma service, and a roster of
/// accounts that have actually confirmed their identity.
class ChannelsScreen extends StatefulWidget {
  const ChannelsScreen({
    super.key,
    required this.controller,
    this.snowLumaDeployment,
  });

  final ConnectionController controller;
  final SnowLumaDeployment? snowLumaDeployment;

  @override
  State<ChannelsScreen> createState() => _ChannelsScreenState();
}

class _ChannelsScreenState extends State<ChannelsScreen> {
  late final TelegramBotBridge _telegram = widget.controller.telegramBot;
  late final ChannelHub _channels = widget.controller.channels;

  bool get _zh => Localizations.localeOf(context).languageCode == 'zh';
  String _text(String en, String zh) => _zh ? zh : en;

  @override
  void initState() {
    super.initState();
    _telegram.addListener(_changed);
    _channels.addListener(_changed);
    widget.controller.addListener(_changed);
    unawaited(_telegram.initialize());
    unawaited(_channels.initialize());
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _telegram.removeListener(_changed);
    _channels.removeListener(_changed);
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => screen));
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KitTokens.of(context);
    final localServer = looksLikeInAppServer(widget.controller.profile);
    final telegram = _telegram.snapshot;
    final official = _channels.snapshotFor(ChannelProviderIds.officialQq);
    final oneBot = _channels.snapshotFor(ChannelProviderIds.oneBot11);
    final managerReady = _channels.managerReady;
    final managerEnabled = _channels.managerAgentConfig.enabled;
    final implementation = switch (_channels.oneBotConfig.backend) {
      OneBotBackend.snowLuma => 'SnowLuma',
      OneBotBackend.napcat => 'NapCat',
      OneBotBackend.llbot => 'LLBot',
    };
    final accounts = [
      if (telegram.botVerified)
        _accountCard(
          ChannelProviderIds.telegram,
          AppIconography.chat,
          telegram.verifiedBotUsername == null
              ? _text('Telegram bot', 'Telegram 机器人')
              : '@${telegram.verifiedBotUsername}',
          _text('Telegram · Bot API', 'Telegram · Bot API'),
          _telegramPhaseLabel(telegram.phase),
          _telegramTone(telegram.phase),
          () => _open(TelegramBotScreen(controller: widget.controller)),
        ),
      if (official.verifiedAccountId case final id?)
        _accountCard(
          ChannelProviderIds.officialQq,
          AppIconography.server,
          _text('QQ official bot', 'QQ 官方机器人'),
          'AppID $id',
          _stateLabel(official.state, official.enabled),
          _stateTone(official.state),
          () => _open(OfficialQqScreen(controller: widget.controller)),
        ),
      if (oneBot.verifiedAccountId case final id?)
        _accountCard(
          ChannelProviderIds.oneBot11,
          AppIconography.terminal,
          'QQ $id',
          '$implementation · OneBot 11',
          oneBot.online && oneBot.enabled
              ? _text('Connected', '已连接')
              : _stateLabel(oneBot.state, oneBot.enabled),
          _stateTone(oneBot.state),
          () => _open(OneBot11Screen(controller: widget.controller)),
        ),
    ];

    return KitScreen(
      topBar: KitTopBar(title: _text('Message channels', '消息渠道')),
      width: KitScreenWidth.reading,
      body: ListView(
        padding: KitScreen.padding(context),
        children: [
          KitText(
            _text(
              'Connect Telegram and QQ to your local agent. Replies return to the original chat.',
              '将 Telegram 和 QQ 接入本机 Agent，回复会发回原会话。',
            ),
            role: KitTextRole.body,
          ),
          if (!localServer) ...[
            SizedBox(height: tokens.space3),
            KitGroupNote(
              message: _text(
                'Select and connect the OpenCode server hosted by this phone before enabling a channel.',
                '请先选择并连接此手机内置的 OpenCode 服务器，再启用消息渠道。',
              ),
            ),
          ],
          if (platformCapabilities.isAndroid) ...[
            SizedBox(height: tokens.space4),
            KitSurface.panel(
              padding: KitSurfacePadding.none,
              child: KitRow(
                key: const ValueKey('channel-local-snowluma'),
                title: _text('Local SnowLuma', '本机 SnowLuma'),
                supporting: TextSpan(
                  text: _text(
                    'Import, run and manage WebUI access',
                    '导入、启停与管理页令牌',
                  ),
                ),
                supportingMaxLines: 2,
                leading: const KitSurface.tile(
                  AppIconography.terminal,
                  tone: KitTextTone.accent,
                ),
                trailing: KitStatusTag(
                  label: _text('Experimental', '实验性'),
                  tone: KitStatusTagTone.needsYou,
                ),
                onTap: () => _open(
                  LocalSnowLumaScreen(deployment: widget.snowLumaDeployment),
                ),
              ),
            ),
          ],
          KitRowGroup(
            label: _text('Channel settings', '渠道设置'),
            margin: EdgeInsets.zero,
            children: [
              KitRow(
                key: const ValueKey('channel-row-telegram'),
                title: 'Telegram',
                supporting: TextSpan(
                  text: _text(
                    'Official Bot API, long polling',
                    '官方 Bot API，长轮询',
                  ),
                ),
                leading: KitRow.icon(context, AppIconography.chat),
                trailing: KitStatusTag(
                  label: _telegramPhaseLabel(telegram.phase),
                  tone: _telegramTone(telegram.phase),
                ),
                onTap: () =>
                    _open(TelegramBotScreen(controller: widget.controller)),
              ),
              KitRow(
                key: const ValueKey('channel-row-qq-official'),
                title: _text('QQ official bot', 'QQ 官方机器人'),
                supporting: TextSpan(
                  text: _text(
                    'Tencent Open Platform, gateway + OpenAPI',
                    '腾讯开放平台，Gateway + OpenAPI',
                  ),
                ),
                leading: KitRow.icon(context, AppIconography.server),
                trailing: KitStatusTag(
                  label: _stateLabel(official.state, official.enabled),
                  tone: _stateTone(official.state),
                ),
                onTap: () =>
                    _open(OfficialQqScreen(controller: widget.controller)),
              ),
              KitRow(
                key: const ValueKey('channel-row-qq-onebot'),
                title: _text('QQ personal account', 'QQ 普通账号'),
                supporting: TextSpan(
                  text: _text(
                    'SnowLuma, NapCat or LLBot · OneBot 11',
                    'SnowLuma、NapCat 或 LLBot · OneBot 11',
                  ),
                ),
                leading: KitRow.icon(context, AppIconography.terminal),
                trailing: KitStatusTag(
                  label: _stateLabel(oneBot.state, oneBot.enabled),
                  tone: _stateTone(oneBot.state),
                ),
                onTap: () =>
                    _open(OneBot11Screen(controller: widget.controller)),
              ),
              KitRow(
                key: const ValueKey('channel-row-manager'),
                title: _text('Manager agent', '管理代理'),
                supporting: TextSpan(
                  text: _text(
                    'Use a configured provider to manage QQ replies',
                    '复用已配置的供应商处理 QQ 渠道回复',
                  ),
                ),
                leading: KitRow.icon(context, AppIconography.sparkle),
                trailing: KitStatusTag(
                  label: managerReady
                      ? _text('On', '已启用')
                      : managerEnabled
                      ? _text('Model unavailable', '模型不可用')
                      : _text('Off', '未启用'),
                  tone: managerReady
                      ? KitStatusTagTone.done
                      : managerEnabled
                      ? KitStatusTagTone.needsYou
                      : KitStatusTagTone.failed,
                ),
                onTap: () =>
                    _open(ManagerAgentScreen(controller: widget.controller)),
              ),
            ],
          ),
          SizedBox(height: tokens.space5),
          Semantics(
            header: true,
            child: KitText(
              _text('Verified accounts', '已验证账号'),
              role: KitTextRole.headline,
            ),
          ),
          SizedBox(height: tokens.space2),
          if (accounts.isEmpty)
            KitSurface.panel(
              key: const ValueKey('channel-accounts-empty'),
              title: _text('No verified accounts yet', '暂无已验证账号'),
              icon: AppIconography.person,
              child: KitText(
                _text(
                  'Accounts appear here after a channel connects successfully or you save a verified connection.',
                  '渠道连接成功，或测试通过并保存后，账号会显示在这里。',
                ),
                role: KitTextRole.secondary,
              ),
            )
          else
            for (final (index, account) in accounts.indexed) ...[
              if (index > 0) SizedBox(height: tokens.space2),
              account,
            ],
          SizedBox(height: tokens.space4),
          KitGroupNote(
            message: _text(
              'QQ personal accounts use third-party OneBot services, not a Tencent-authorised connection.',
              'QQ 普通账号通过第三方 OneBot 服务接入，并非腾讯授权渠道。',
            ),
          ),
        ],
      ),
    );
  }

  Widget _accountCard(
    String id,
    IconData icon,
    String title,
    String detail,
    String status,
    KitStatusTagTone tone,
    VoidCallback edit,
  ) {
    final tokens = KitTokens.of(context);
    return KitSurface.panel(
      key: ValueKey('channel-account-$id'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              KitSurface.tile(icon, tone: KitTextTone.accent),
              SizedBox(width: tokens.space3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    KitText(title, role: KitTextRole.headline),
                    KitText(detail, role: KitTextRole.caption),
                  ],
                ),
              ),
            ],
          ),
          SizedBox(height: tokens.space2),
          Wrap(
            spacing: tokens.space2,
            runSpacing: tokens.space1,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              KitStatusTag(label: status, tone: tone),
              KitButton.secondary(
                key: ValueKey('channel-edit-$id'),
                label: _text('Edit', '编辑'),
                icon: AppIconography.edit,
                onPressed: edit,
                expand: false,
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _telegramPhaseLabel(TelegramBotPhase phase) => switch (phase) {
    TelegramBotPhase.disabled => _text('Off', '已关闭'),
    TelegramBotPhase.needsSetup => _text('Needs setup', '待配置'),
    TelegramBotPhase.starting => _text('Connecting', '连接中'),
    TelegramBotPhase.polling => _text('Listening', '接收中'),
    TelegramBotPhase.error => _text('Error', '异常'),
  };

  KitStatusTagTone _telegramTone(TelegramBotPhase phase) => switch (phase) {
    TelegramBotPhase.polling => KitStatusTagTone.done,
    TelegramBotPhase.error => KitStatusTagTone.failed,
    TelegramBotPhase.starting => KitStatusTagTone.running,
    TelegramBotPhase.disabled ||
    TelegramBotPhase.needsSetup => KitStatusTagTone.failed,
  };

  String _stateLabel(ProviderState state, bool enabled) {
    if (!enabled) return _text('Off', '已关闭');
    return switch (state) {
      ProviderState.disabled => _text('Off', '已关闭'),
      ProviderState.needsSetup => _text('Needs setup', '待配置'),
      ProviderState.connecting => _text('Connecting', '连接中'),
      ProviderState.online => _text('Online', '在线'),
      ProviderState.reconnecting => _text('Reconnecting', '重连中'),
      ProviderState.error => _text('Error', '异常'),
      ProviderState.closed => _text('Closed', '已关闭'),
    };
  }

  KitStatusTagTone _stateTone(ProviderState state) => switch (state) {
    ProviderState.online => KitStatusTagTone.done,
    ProviderState.error ||
    ProviderState.reconnecting => KitStatusTagTone.failed,
    ProviderState.connecting => KitStatusTagTone.running,
    _ => KitStatusTagTone.failed,
  };
}

/// The official QQ bot: AppID, secret, scene permissions and the honest list of
/// what the platform will refuse without an approval.
class OfficialQqScreen extends StatefulWidget {
  const OfficialQqScreen({super.key, required this.controller});

  final ConnectionController controller;

  @override
  State<OfficialQqScreen> createState() => _OfficialQqScreenState();
}

class _OfficialQqScreenState extends State<OfficialQqScreen> {
  late final ChannelHub _hub = widget.controller.channels;
  late final TextEditingController _appId = TextEditingController();
  late final TextEditingController _secret = TextEditingController();
  late final TextEditingController _users = TextEditingController();
  late final TextEditingController _groups = TextEditingController();
  bool _enabled = false;
  bool _sandbox = false;
  bool _allowDirect = true;
  bool _allowGroup = true;
  bool _requireMention = true;
  bool _replacingSecret = false;
  bool _hasSecret = false;
  int _secretRevision = 0;
  (String, bool, int)? _verifiedDraft;
  bool _busy = false;
  String? _notice;
  String? _error;
  String? _loadedFor;

  bool get _zh => Localizations.localeOf(context).languageCode == 'zh';
  String _text(String en, String zh) => _zh ? zh : en;

  @override
  void initState() {
    super.initState();
    _hub.addListener(_changed);
    widget.controller.addListener(_changed);
    unawaited(_hub.initialize().then((_) => _load()));
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _load() {
    if (!mounted) return;
    final config = _hub.officialConfig;
    if (_loadedFor == config.appId && _appId.text.isNotEmpty) return;
    _loadedFor = config.appId;
    _appId.text = config.appId;
    _users.text = config.allowedUsers.join(', ');
    _groups.text = config.allowedGroups.join(', ');
    _enabled = config.enabled;
    _sandbox = config.sandbox;
    _allowDirect = config.allowDirect;
    _allowGroup = config.allowGroup;
    _requireMention = config.requireMentionInGroups;
    setState(() {});
    unawaited(
      _hub.config.readOfficialQqSecret().then((value) {
        if (!mounted) return;
        setState(() => _hasSecret = value != null && value.isNotEmpty);
      }),
    );
  }

  @override
  void dispose() {
    _hub.removeListener(_changed);
    widget.controller.removeListener(_changed);
    _appId.dispose();
    _secret.dispose();
    _users.dispose();
    _groups.dispose();
    super.dispose();
  }

  OfficialQqConfig _candidate() => OfficialQqConfig(
    appId: _appId.text.trim(),
    enabled: _enabled,
    sandbox: _sandbox,
    allowedUsers: _splitIds(_users.text),
    allowedGroups: _splitIds(_groups.text),
    allowDirect: _allowDirect,
    allowGroup: _allowGroup,
    requireMentionInGroups: _requireMention,
  );

  static Set<String> _splitIds(String raw) => {
    for (final part in raw.split(RegExp(r'[\s,，;；]+')))
      if (part.trim().isNotEmpty) part.trim(),
  };

  Future<void> _save() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final candidate = _candidate();
      await _hub.saveOfficialQq(
        candidate,
        clientSecret: _replacingSecret ? _secret.text : null,
        verifiedByTest:
            _verifiedDraft ==
            (candidate.appId, candidate.sandbox, _secretRevision),
      );
      if (!mounted) return;
      _secret.clear();
      _replacingSecret = false;
      _verifiedDraft = null;
      if (mounted) {
        setState(() {
          _notice = _text('QQ official bot settings saved.', 'QQ 官方机器人设置已保存。');
        });
      }
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Object {
      if (mounted) {
        setState(() {
          _error = _text('Could not save the QQ settings.', '无法保存 QQ 设置。');
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _test() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
      _verifiedDraft = null;
    });
    try {
      final candidate = _candidate();
      final revision = _secretRevision;
      final notice = await _hub.testOfficialQq(
        candidate: candidate,
        clientSecret: _replacingSecret ? _secret.text : null,
      );
      if (mounted) {
        setState(() {
          _notice = notice;
          _verifiedDraft = (candidate.appId, candidate.sandbox, revision);
        });
      }
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Object {
      if (mounted) {
        setState(() {
          _error = _text(
            'The connection test failed. Check AppID, ClientSecret and network.',
            '连接测试失败，请检查 AppID、ClientSecret 和网络。',
          );
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clear() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await _hub.clearOfficialQq();
      _appId.clear();
      _secret.clear();
      _users.clear();
      _groups.clear();
      _enabled = false;
      _hasSecret = false;
      _replacingSecret = false;
      _verifiedDraft = null;
      _loadedFor = null;
      if (mounted) {
        setState(() {
          _notice = _text(
            'QQ official bot configuration removed.',
            'QQ 官方机器人配置已删除。',
          );
        });
      }
    } on Object {
      if (mounted) {
        setState(() {
          _error = _text('Could not remove the configuration.', '无法删除配置。');
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KitTokens.of(context);
    final snapshot = _hub.snapshotFor(ChannelProviderIds.officialQq);

    return KitScreen(
      topBar: KitTopBar(title: _text('QQ official bot', 'QQ 官方机器人')),
      width: KitScreenWidth.reading,
      body: ListView(
        padding: KitScreen.padding(context),
        children: [
          KitText(
            _text(
              'Connect a bot created on the Tencent QQ Open Platform. Messages arrive over the official gateway; replies go through the official OpenAPI. Private chat, group chat and channels are separate permissions granted in the console.',
              '接入在腾讯 QQ 开放平台创建的机器人。消息通过官方网关接收，回复通过官方 OpenAPI 发送。单聊、群聊和频道是在控制台分别授权的独立能力。',
            ),
            role: KitTextRole.body,
          ),
          SizedBox(height: tokens.space3),
          KitText(
            '${_text('Status', '状态')}：${_stateText(snapshot.state, snapshot.enabled)}',
            role: KitTextRole.secondary,
            tone: _stateTextTone(snapshot.state),
          ),
          if (snapshot.detail != null && snapshot.detail!.isNotEmpty) ...[
            SizedBox(height: tokens.space1),
            KitText(snapshot.detail!, role: KitTextRole.caption),
          ],
          if (snapshot.lastError != null) ...[
            SizedBox(height: tokens.space2),
            KitText(
              snapshot.lastError!,
              role: KitTextRole.caption,
              tone: KitTextTone.attention,
            ),
          ],
          SizedBox(height: tokens.space5),
          KitField(
            key: const ValueKey('qq-official-app-id'),
            label: _text('AppID', 'AppID'),
            kind: KitFieldKind.number,
            controller: _appId,
            enabled: !_busy,
            disabledReason: _busy ? _text('Saving', '正在保存') : null,
            hint: '1020****',
            helper: _text(
              'The numeric AppID from the QQ Open Platform console.',
              'QQ 开放平台管理端的数字 AppID。',
            ),
          ),
          SizedBox(height: tokens.space3),
          KitField.secret(
            key: const ValueKey('qq-official-secret'),
            label: _text('ClientSecret', 'ClientSecret'),
            controller: _secret,
            saved: _hasSecret && !_replacingSecret,
            onReplace: () => setState(() {
              _replacingSecret = true;
              _secretRevision++;
            }),
            onChanged: (_) {
              _replacingSecret = true;
              _secretRevision++;
            },
            enabled: !_busy,
            disabledReason: _busy ? _text('Saving', '正在保存') : null,
            helper: _text(
              'Stored in secure storage and exchanged for an access token. Never written to logs.',
              '保存在安全存储中，用于换取 access token，不会写入日志。',
            ),
          ),
          SizedBox(height: tokens.space3),
          KitField(
            key: const ValueKey('qq-official-users'),
            label: _text('Allowed openids', '允许的 openid'),
            controller: _users,
            maxLines: 3,
            minLines: 1,
            enabled: !_busy,
            disabledReason: _busy ? _text('Saving', '正在保存') : null,
            helper: _text(
              'One openid per line or comma. Empty means nobody can drive the agent.',
              '每行一个或用逗号分隔。留空表示任何人都不能驱动 Agent。',
            ),
          ),
          SizedBox(height: tokens.space3),
          KitField(
            key: const ValueKey('qq-official-groups'),
            label: _text('Allowed group openids', '允许的群 openid'),
            controller: _groups,
            maxLines: 3,
            minLines: 1,
            enabled: !_busy,
            disabledReason: _busy ? _text('Saving', '正在保存') : null,
            helper: _text(
              'A group must be listed here before the bot answers in it.',
              '只有列在这里的群，机器人才能回复。',
            ),
          ),
          SizedBox(height: tokens.space3),
          KitSwitchRow(
            key: const ValueKey('qq-official-sandbox'),
            title: _text('Sandbox environment', '沙箱环境'),
            supporting: _text(
              'Sandbox bots talk to the sandbox API and cannot reach real users.',
              '沙箱机器人连接沙箱 API，无法触达真实用户。',
            ),
            value: _sandbox,
            onChanged: _busy
                ? null
                : (value) => setState(() => _sandbox = value),
          ),
          KitSwitchRow(
            key: const ValueKey('qq-official-direct'),
            title: _text('Allow private chat', '允许私聊'),
            supporting: _text(
              'Requires the C2C permission on the bot.',
              '需要机器人已获得单聊（C2C）权限。',
            ),
            value: _allowDirect,
            onChanged: _busy
                ? null
                : (value) => setState(() => _allowDirect = value),
          ),
          KitSwitchRow(
            key: const ValueKey('qq-official-group'),
            title: _text('Allow group chat', '允许群聊'),
            supporting: _text(
              'Requires the group permission and the bot being added to the group.',
              '需要群聊权限，且机器人已被加入该群。',
            ),
            value: _allowGroup,
            onChanged: _busy
                ? null
                : (value) => setState(() => _allowGroup = value),
          ),
          KitSwitchRow(
            key: const ValueKey('qq-official-mention'),
            title: _text('Require @ or a command in groups', '群聊需要 @ 或命令'),
            supporting: _text(
              'Without this every group message becomes an agent prompt.',
              '关闭后群内每条消息都会成为 Agent 指令。',
            ),
            value: _requireMention,
            onChanged: _busy
                ? null
                : (value) => setState(() => _requireMention = value),
          ),
          SizedBox(height: tokens.space3),
          KitSwitchRow(
            key: const ValueKey('qq-official-enabled'),
            title: _text('Enable this channel', '启用该渠道'),
            supporting: _text(
              'Connects the gateway while the app is running. Android may stop background work; it is not a permanent server.',
              'App 运行期间保持网关连接。Android 可能暂停后台进程，这不是永久在线服务。',
            ),
            value: _enabled,
            onChanged: _busy
                ? null
                : (value) => setState(() => _enabled = value),
          ),
          if (_error != null)
            KitNotice(message: _error!, tone: AppStatusTone.failure),
          if (_notice != null)
            KitNotice(message: _notice!, tone: AppStatusTone.ok),
          KitButton.primary(
            key: const ValueKey('qq-official-save'),
            label: _enabled
                ? _text('Save and enable', '保存并启用')
                : _text('Save settings', '保存设置'),
            onPressed: _busy ? null : _save,
            working: _busy,
          ),
          SizedBox(height: tokens.space2),
          KitButton.secondary(
            key: const ValueKey('qq-official-test'),
            label: _text('Test credentials', '测试凭据'),
            onPressed: _busy ? null : _test,
            working: _busy,
          ),
          if (snapshot.configured) ...[
            SizedBox(height: tokens.space2),
            KitButton.tertiary(
              key: const ValueKey('qq-official-remove'),
              label: _text('Remove configuration', '删除配置'),
              destructive: true,
              onPressed: _busy ? null : _clear,
            ),
          ],
          SizedBox(height: tokens.space4),
          _CapabilityList(
            title: _text('What this channel can do', '该渠道的能力'),
            capabilities: snapshot.capabilities,
            zh: _zh,
          ),
          SizedBox(height: tokens.space3),
          KitGroupNote(
            message: _text(
              'Platform limits: a passive reply must be sent within 5 minutes of the message and at most 5 times per message; long tasks therefore cannot keep one window open. Active messages and media need approvals this app cannot grant. Permissions without approval show as unavailable rather than silently failing.',
              '平台限制：被动回复必须在收到消息后 5 分钟内发送，且每条消息最多 5 次；长任务无法一直占用同一个回复窗口。主动消息与媒体能力需要本应用无法代为申请的平台审批。未获授权的场景显示为不可用，而不是静默失败。',
            ),
          ),
        ],
      ),
    );
  }

  String _stateText(ProviderState state, bool enabled) {
    if (!enabled) return _text('Off', '已关闭');
    return switch (state) {
      ProviderState.disabled => _text('Off', '已关闭'),
      ProviderState.needsSetup => _text('Needs setup', '待配置'),
      ProviderState.connecting => _text('Connecting…', '正在连接…'),
      ProviderState.online => _text('Connected', '已连接'),
      ProviderState.reconnecting => _text('Reconnecting…', '正在重连…'),
      ProviderState.error => _text('Connection problem', '连接异常'),
      ProviderState.closed => _text('Closed', '已关闭'),
    };
  }

  KitTextTone _stateTextTone(ProviderState state) => switch (state) {
    ProviderState.online => KitTextTone.success,
    ProviderState.error || ProviderState.reconnecting => KitTextTone.attention,
    ProviderState.connecting => KitTextTone.accent,
    _ => KitTextTone.secondary,
  };
}

/// The personal-QQ channel: an existing OneBot service or legacy local LLBot.
class OneBot11Screen extends StatefulWidget {
  const OneBot11Screen({
    super.key,
    required this.controller,
    this.llbotDeployment,
  });

  final ConnectionController controller;
  final LlbotDeployment? llbotDeployment;

  @override
  State<OneBot11Screen> createState() => _OneBot11ScreenState();
}

typedef _OneBotCredentialTarget = (OneBotBackend, OneBotTransport, String, int);

class _OneBot11ScreenState extends State<OneBot11Screen> {
  late final ChannelHub _hub = widget.controller.channels;
  late final TextEditingController _url = TextEditingController();
  late final TextEditingController _port = TextEditingController(
    text: '${OneBot11Config.defaultListenPort}',
  );
  OneBotBackend _backend = OneBot11Config.defaultBackend;
  OneBotTransport _transport = OneBotTransport.forward;
  late final TextEditingController _token = TextEditingController();
  late final TextEditingController _selfId = TextEditingController();
  late final TextEditingController _users = TextEditingController();
  late final TextEditingController _groups = TextEditingController();
  bool _enabled = false;
  bool _allowDirect = true;
  bool _allowGroup = true;
  bool _requireMention = true;
  bool _replacingToken = false;
  bool _hasToken = false;
  bool _busy = false;
  bool _loaded = false;
  String? _localToken;
  _OneBotCredentialTarget? _localTokenTarget;
  _OneBotCredentialTarget? _typedTokenTarget;
  _OneBotCredentialTarget? _savedTokenTarget;
  bool _savedTokenLoaded = false;
  bool _mustReplaceToken = false;
  int _tokenRevision = 0;
  (_OneBotCredentialTarget, String, int, String)? _verifiedDraft;
  String? _notice;
  String? _error;
  String? _loadedFor;

  bool get _zh => Localizations.localeOf(context).languageCode == 'zh';
  String _text(String en, String zh) => _zh ? zh : en;
  bool get _isSnowLuma => _backend == OneBotBackend.snowLuma;

  @override
  void initState() {
    super.initState();
    _hub.addListener(_changed);
    widget.controller.addListener(_changed);
    unawaited(_hub.initialize().then((_) => _load()));
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _load() {
    if (!mounted) return;
    final config = _hub.oneBotConfig;
    if (_loadedFor == config.webSocketUrl && _url.text.isNotEmpty) return;
    _loadedFor = config.webSocketUrl;
    _backend = config.backend;
    _transport = config.transport;
    _port.text = '${config.listenPort}';
    _url.text = config.webSocketUrl;
    _selfId.text = config.expectedSelfId;
    _users.text = config.allowedUsers.join(', ');
    _groups.text = config.allowedGroups.join(', ');
    _enabled = config.enabled;
    _allowDirect = config.allowDirect;
    _allowGroup = config.allowGroup;
    _requireMention = config.requireMentionInGroups;
    _savedTokenTarget = _credentialTarget;
    final tokenRevision = ++_tokenRevision;
    _loaded = true;
    setState(() {});
    unawaited(
      _hub.config.readOneBot11Token().then((value) {
        if (!mounted || tokenRevision != _tokenRevision) return;
        setState(() {
          _hasToken = value != null && value.isNotEmpty;
          _savedTokenLoaded = true;
        });
      }),
    );
  }

  @override
  void dispose() {
    _hub.removeListener(_changed);
    widget.controller.removeListener(_changed);
    _url.dispose();
    _port.dispose();
    _token.dispose();
    _selfId.dispose();
    _users.dispose();
    _groups.dispose();
    super.dispose();
  }

  OneBot11Config _candidate() => OneBot11Config(
    backend: _backend,
    transport: _transport,
    webSocketUrl: _url.text.trim(),
    listenPort: int.tryParse(_port.text.trim()) ?? 0,
    expectedSelfId: _selfId.text.trim(),
    enabled: _enabled,
    allowedUsers: _splitIds(_users.text),
    allowedGroups: _splitIds(_groups.text),
    allowDirect: _allowDirect,
    allowGroup: _allowGroup,
    requireMentionInGroups: _requireMention,
  );

  _OneBotCredentialTarget get _credentialTarget => (
    _backend,
    _transport,
    _url.text.trim(),
    int.tryParse(_port.text.trim()) ?? 0,
  );

  String get _replacementTokenHint => _text(
    'Enter a token for this connection, or import the local connection again.',
    '请填写当前连接的 Token，或重新导入本机连接。',
  );

  bool get _needsReplacementToken =>
      _mustReplaceToken ||
      (_credentialTarget != _savedTokenTarget &&
          (!_savedTokenLoaded || _hasToken));

  // Endpoint edits discard credentials entered for another target. The same
  // checks also run at Test/Save, independent of field callbacks.
  void _invalidateChangedCredentials() {
    final target = _credentialTarget;
    if ((_localToken != null && _localTokenTarget != target) ||
        (_token.text.isNotEmpty && _typedTokenTarget != target)) {
      _tokenRevision++;
      _localToken = null;
      _localTokenTarget = null;
      _typedTokenTarget = null;
      _token.clear();
      _mustReplaceToken = true;
      _replacingToken = true;
    }
    if (_needsReplacementToken) _notice = _replacementTokenHint;
  }

  void _replaceToken() {
    _tokenRevision++;
    // An empty replacement must never fall back to an unrelated saved token.
    _mustReplaceToken = true;
    _localToken = null;
    _localTokenTarget = null;
    _typedTokenTarget = null;
    _token.clear();
    _replacingToken = true;
  }

  String? _candidateAccessToken() {
    final target = _credentialTarget;
    if (_localToken != null) {
      if (_localTokenTarget != target) {
        throw FormatException(_replacementTokenHint);
      }
      return _localToken;
    }
    if (_replacingToken && _token.text.trim().isNotEmpty) {
      if (_typedTokenTarget != target) {
        throw FormatException(_replacementTokenHint);
      }
      return _token.text;
    }
    if (_needsReplacementToken) {
      throw FormatException(_replacementTokenHint);
    }
    return null;
  }

  Future<void> _openSnowLumaSetup() async {
    if (_busy || !_loaded) return;
    final url = await Navigator.of(context).push<String>(
      KitPageRoute<String>(builder: (_) => const SnowLumaSetupScreen()),
    );
    if (!mounted || url == null) return;
    setState(() {
      final previousTarget = _credentialTarget;
      _transport = OneBotTransport.forward;
      _url.text = url;
      if (_credentialTarget != previousTarget) _selfId.clear();
      _enabled = false;
      _error = null;
      _invalidateChangedCredentials();
      _notice = _text(
        'Local address filled in, not saved. Enter its OneBot token and test to verify the QQ account.',
        '本机地址已填入，尚未保存。请填写该连接的 OneBot Token，再测试确认 QQ 账号。',
      );
    });
  }

  Future<void> _openLocalLlbot() async {
    if (_busy || !_loaded) return;
    final connection = await Navigator.of(context).push<LlbotLocalConnection>(
      KitPageRoute<LlbotLocalConnection>(
        builder: (_) => LocalLlbotScreen(
          deployment: widget.llbotDeployment,
          returnConnection: true,
        ),
      ),
    );
    if (!mounted || connection == null) return;
    KitRedact.registerKnownSecret(connection.accessToken);
    KitRedact.registerKnownSecret(connection.webUiPassword);
    setState(() {
      _tokenRevision++;
      _backend = OneBotBackend.llbot;
      _transport = OneBotTransport.forward;
      _url.text = connection.webSocketUrl;
      _selfId.text = connection.accountId ?? '';
      // Keep generated credentials in the draft, never in the secret input or
      // secure storage until the person presses the normal Save button.
      _localToken = connection.accessToken;
      _localTokenTarget = _credentialTarget;
      _typedTokenTarget = null;
      _mustReplaceToken = false;
      _token.clear();
      _replacingToken = false;
      _enabled = false;
      _error = null;
      _notice = _text(
        'Local connection filled in, not saved. Review QQ sign-in and the allowlists, then enable and save when ready.',
        '本机连接已填入，尚未保存。确认 QQ 登录和允许列表后，按需启用并保存。',
      );
    });
  }

  String _backendHint(OneBotBackend backend) => switch (backend) {
    OneBotBackend.llbot => _text(
      'Legacy option for people who already have a valid LLBot Auth Token. New registrations are closed. Existing connections are not migrated automatically.',
      '仅推荐已有有效 LLBot Auth Token 的用户继续使用。新用户注册已关闭，已有连接不会自动迁移。',
    ),
    OneBotBackend.napcat => _text(
      'NapCat logs in the QQ NT client. Its WebUI is on port 6099; add a WebSocket client there that points at this phone.',
      'NapCat 登录 QQ NT 客户端。WebUI 在 6099 端口；在它的网络配置里加一个 WebSocket 客户端，指向这台手机。',
    ),
    OneBotBackend.snowLuma => _text(
      'Run SnowLuma with desktop QQ on a separate host. Connect to its OneBot WebSocket (usually port 3001), not its WebUI (5099). No LLBot Auth Token is needed.',
      '在你管理的电脑或服务器上运行 SnowLuma 和桌面 QQ。请连接 OneBot WebSocket（通常是 3001），不是 WebUI（5099）。无需 LLBot Auth Token。',
    ),
  };

  /// Reads the real group list from the connected implementation and writes
  /// the chosen groups into the allowlist. Typing nine-digit numbers is how an
  /// allowlist ends up wrong without anyone noticing.
  Future<void> _fetchGroups() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    List<OneBotGroup> groups = const [];
    try {
      groups = await _hub.fetchOneBotGroups();
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
      return;
    } on Object {
      if (mounted) {
        setState(() {
          _error = _text(
            'Could not read the group list from the bot.',
            '无法从机器人读取群列表。',
          );
        });
      }
      return;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    if (groups.isEmpty) {
      setState(() {
        _notice = _text('The bot is not in any group.', '机器人目前不在任何群里。');
      });
      return;
    }
    final selected = {..._splitIds(_groups.text)};
    final chosen = await showDialog<Set<String>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(_text('Groups the bot is in', '机器人所在的群')),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final group in groups)
                  CheckboxListTile(
                    key: ValueKey('onebot-group-${group.id}'),
                    value: selected.contains(group.id),
                    title: Text(group.name),
                    subtitle: Text(
                      group.memberCount == null
                          ? group.id
                          : '${group.id} · ${group.memberCount}',
                    ),
                    onChanged: (value) => setDialogState(() {
                      if (value == true) {
                        selected.add(group.id);
                      } else {
                        selected.remove(group.id);
                      }
                    }),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(_text('Cancel', '取消')),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(selected),
              child: Text(_text('Use these', '使用这些群')),
            ),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    setState(() {
      _groups.text = chosen.join(', ');
      _notice = _text(
        'Allowed groups updated. Save to apply.',
        '允许的群已更新，保存后生效。',
      );
    });
  }

  static Set<String> _splitIds(String raw) => {
    for (final part in raw.split(RegExp(r'[\s,，;；]+')))
      if (part.trim().isNotEmpty) part.trim(),
  };

  Future<void> _save() async {
    if (_busy || !_loaded) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final accessToken = _candidateAccessToken();
      final candidate = _candidate();
      final tested = _verifiedDraft;
      await _hub.saveOneBot11(
        candidate,
        accessToken: accessToken,
        verifiedAccountId:
            tested != null &&
                tested.$1 == _credentialTarget &&
                tested.$2 == candidate.expectedSelfId &&
                tested.$3 == _tokenRevision
            ? tested.$4
            : null,
      );
      if (mounted) {
        setState(() {
          _tokenRevision++;
          if (accessToken != null) _hasToken = true;
          _savedTokenTarget = _credentialTarget;
          _savedTokenLoaded = true;
          _localToken = null;
          _localTokenTarget = null;
          _typedTokenTarget = null;
          _mustReplaceToken = false;
          _token.clear();
          _replacingToken = false;
          _verifiedDraft = null;
          _notice = _text('OneBot 11 settings saved.', 'OneBot 11 设置已保存。');
        });
      }
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Object {
      if (mounted) {
        setState(() {
          _error = _text(
            'Could not save the OneBot settings.',
            '无法保存 OneBot 设置。',
          );
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _test() async {
    if (_busy || !_loaded) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
      _verifiedDraft = null;
    });
    try {
      final candidate = _candidate();
      final target = _credentialTarget;
      final revision = _tokenRevision;
      final result = await _hub.testOneBot11(
        candidate: candidate,
        accessToken: _candidateAccessToken(),
      );
      if (!mounted) return;
      setState(() {
        if (candidate.backend == OneBotBackend.snowLuma &&
            candidate.expectedSelfId.isEmpty) {
          _selfId.text = result.selfId;
        }
        _verifiedDraft = (target, _selfId.text.trim(), revision, result.selfId);
        if (candidate.backend != OneBotBackend.snowLuma) {
          _notice = result.notice;
          return;
        }
        _notice = _text(
          'SnowLuma reports QQ ${result.selfId} online and the connection healthy. No message was sent. Review the account and allowlists before saving.',
          'SnowLuma 报告 QQ ${result.selfId} 在线，收发链路正常。测试没有发送消息，请核对账号和允许列表后再保存。',
        );
      });
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Object {
      if (mounted) {
        setState(() {
          _error = _text(
            'The connection test failed. Check the address, token and whether the QQ service is running.',
            '连接测试失败，请检查地址、Token 和 QQ 协议端的运行状态。',
          );
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clear() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await _hub.clearOneBot11();
      if (!mounted) return;
      _backend = OneBot11Config.defaultBackend;
      _transport = OneBotTransport.forward;
      _port.text = '${OneBot11Config.defaultListenPort}';
      _url.clear();
      _token.clear();
      _selfId.clear();
      _users.clear();
      _groups.clear();
      _enabled = false;
      _hasToken = false;
      _tokenRevision++;
      _savedTokenLoaded = true;
      _savedTokenTarget = _credentialTarget;
      _replacingToken = false;
      _localToken = null;
      _localTokenTarget = null;
      _typedTokenTarget = null;
      _mustReplaceToken = false;
      _loadedFor = null;
      if (mounted) {
        setState(() {
          _notice = _text(
            'OneBot 11 configuration removed.',
            'OneBot 11 配置已删除。',
          );
        });
      }
    } on Object {
      if (mounted) {
        setState(() {
          _error = _text('Could not remove the configuration.', '无法删除配置。');
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KitTokens.of(context);
    final snapshot = _hub.snapshotFor(ChannelProviderIds.oneBot11);
    final insecure = _candidate().isInsecureTransport;

    return KitScreen(
      topBar: KitTopBar(title: _text('QQ personal account', 'QQ 普通账号')),
      width: KitScreenWidth.reading,
      body: ListView(
        padding: KitScreen.padding(context),
        children: [
          KitText(
            _text(
              'Connect a QQ account through a OneBot 11 service you manage. For a new connection, start with the SnowLuma setup guide.',
              '通过你自行管理的 OneBot 11 服务连接普通 QQ 账号。首次接入可先查看 SnowLuma 配置指南。',
            ),
            role: KitTextRole.body,
          ),
          SizedBox(height: tokens.space3),
          KitText(
            '${_text('Status', '状态')}：${_stateText(snapshot.state, snapshot.enabled)}',
            role: KitTextRole.secondary,
            tone: _stateTextTone(snapshot.state),
          ),
          if (snapshot.detail != null && snapshot.detail!.isNotEmpty) ...[
            SizedBox(height: tokens.space1),
            KitText(snapshot.detail!, role: KitTextRole.caption),
          ],
          if (snapshot.lastError != null) ...[
            SizedBox(height: tokens.space2),
            KitText(
              snapshot.lastError!,
              role: KitTextRole.caption,
              tone: KitTextTone.attention,
            ),
          ],
          SizedBox(height: tokens.space5),
          KitSegmented<OneBotBackend>(
            key: const ValueKey('onebot-backend'),
            segments: const [
              KitSegment(value: OneBotBackend.snowLuma, label: 'SnowLuma'),
              KitSegment(value: OneBotBackend.napcat, label: 'NapCat'),
              KitSegment(value: OneBotBackend.llbot, label: 'LLBot'),
            ],
            selected: _backend,
            onChanged: _busy
                ? null
                : (value) => setState(() {
                    _backend = value;
                    _invalidateChangedCredentials();
                  }),
            disabledReason: _busy ? _text('Saving', '正在保存') : null,
            semanticsLabel: _text('Protocol implementation', '协议端'),
          ),
          SizedBox(height: tokens.space2),
          KitText(_backendHint(_backend), role: KitTextRole.caption),
          if (_isSnowLuma) ...[
            SizedBox(height: tokens.space2),
            KitButton.secondary(
              key: const ValueKey('onebot-snowluma-guide'),
              label: _text('SnowLuma setup guide', 'SnowLuma 配置指南'),
              onPressed: _busy || !_loaded ? null : _openSnowLumaSetup,
            ),
          ],
          if (_backend == OneBotBackend.llbot &&
              platformCapabilities.isAndroid) ...[
            SizedBox(height: tokens.space2),
            KitButton.secondary(
              key: const ValueKey('onebot-local-llbot'),
              label: _text('Manage local LLBot', '管理本机 LLBot'),
              onPressed: _busy || !_loaded ? null : _openLocalLlbot,
            ),
          ],
          SizedBox(height: tokens.space4),
          KitSegmented<OneBotTransport>(
            key: const ValueKey('onebot-transport'),
            segments: [
              KitSegment(
                value: OneBotTransport.forward,
                label: _text('App connects out', '应用主动连接'),
              ),
              KitSegment(
                value: OneBotTransport.reverse,
                label: _text('Bot connects in', '协议端连入'),
              ),
            ],
            selected: _transport,
            onChanged: _busy
                ? null
                : (value) => setState(() {
                    _transport = value;
                    _invalidateChangedCredentials();
                  }),
            disabledReason: _busy ? _text('Saving', '正在保存') : null,
            semanticsLabel: _text('Connection direction', '连接方向'),
          ),
          SizedBox(height: tokens.space3),
          if (_transport == OneBotTransport.forward) ...[
            KitField(
              key: const ValueKey('onebot-url'),
              label: _text('WebSocket address', 'WebSocket 地址'),
              controller: _url,
              onChanged: (_) => setState(_invalidateChangedCredentials),
              enabled: !_busy,
              disabledReason: _busy ? _text('Saving', '正在保存') : null,
              hint:
                  _backend == OneBotBackend.llbot &&
                      platformCapabilities.isAndroid
                  ? 'ws://127.0.0.1:3001/'
                  : 'wss://qq.example.com/onebot',
              helper: _isSnowLuma
                  ? _text(
                      'Use the account’s OneBot WebSocket server address (Universal). Enter the token separately.',
                      '填写该账号的 OneBot WebSocket 服务端地址（Universal），Token 单独填写。',
                    )
                  : _text(
                      'Enter the service’s forward WebSocket address. For managed local LLBot, use the deployment page to import it.',
                      '填写协议端的正向 WebSocket 地址。本机 LLBot 可在部署页导入。',
                    ),
            ),
            if (insecure) ...[
              SizedBox(height: tokens.space2),
              KitNotice(
                message: _text(
                  'This is a plain ws:// address, so the access token travels unencrypted. Use wss:// or a trusted private network.',
                  '当前是明文 ws:// 地址，Access Token 会以明文传输。请使用 wss:// 或可信私有网络。',
                ),
                tone: AppStatusTone.failure,
              ),
            ],
          ] else ...[
            KitField(
              key: const ValueKey('onebot-listen-port'),
              label: _text('Listening port', '监听端口'),
              kind: KitFieldKind.number,
              controller: _port,
              onChanged: (_) => setState(_invalidateChangedCredentials),
              enabled: !_busy,
              disabledReason: _busy ? _text('Saving', '正在保存') : null,
              hint: '8082',
              helper: _text(
                'This phone listens; the bot dials ws://<phone-ip>:port with the token below. 8082 is what NapCat suggests.',
                '由这台手机监听，协议端带着下面的 Token 连接 ws://<手机地址>:端口。NapCat 默认填 8082。',
              ),
            ),
            SizedBox(height: tokens.space2),
            KitNotice(
              message: _text(
                'Anyone who can reach this port with the token can drive the agent. Keep the phone on a trusted network, and the token is required — the listener will not start without one.',
                '能访问该端口并持有 Token 的人即可驱动 Agent。请只在可信网络使用；Token 是必填项，没有 Token 不会开始监听。',
              ),
              tone: AppStatusTone.attention,
            ),
          ],
          SizedBox(height: tokens.space3),
          if (_localToken != null)
            KitRow(
              key: const ValueKey('onebot-local-token'),
              title: _text('Access token', 'Access Token'),
              supporting: TextSpan(
                text: _text(
                  'Generated local token · pending save',
                  '已填入本机随机 Token · 待保存',
                ),
              ),
              trailing: KitButton.tertiary(
                key: const ValueKey('onebot-replace-local-token'),
                label: _text('Replace', '替换'),
                onPressed: _busy ? null : () => setState(_replaceToken),
              ),
            )
          else
            KitField.secret(
              key: const ValueKey('onebot-token'),
              label: _text('Access token', 'Access Token'),
              controller: _token,
              saved: _hasToken && !_replacingToken && !_needsReplacementToken,
              onReplace: () => setState(_replaceToken),
              onChanged: (_) {
                _tokenRevision++;
                _replacingToken = true;
                _typedTokenTarget = _credentialTarget;
              },
              enabled: !_busy,
              disabledReason: _busy ? _text('Saving', '正在保存') : null,
              helper: _needsReplacementToken
                  ? _replacementTokenHint
                  : _isSnowLuma
                  ? _text(
                      'Use the OneBot network access token, not the WebUI password or a QQ password.',
                      '填写 OneBot 网络连接的 Access Token，不是 WebUI 密码或 QQ 密码。',
                    )
                  : _text(
                      'Sent as an Authorization: Bearer header, never in the URL.',
                      '通过 Authorization: Bearer 请求头发送，不放在 URL 中。',
                    ),
            ),
          SizedBox(height: tokens.space3),
          KitField(
            key: const ValueKey('onebot-self-id'),
            label: _text('Expected QQ account', '预期 QQ 账号'),
            kind: KitFieldKind.number,
            controller: _selfId,
            enabled: !_busy,
            disabledReason: _busy ? _text('Saving', '正在保存') : null,
            hint: '10001',
            helper: _isSnowLuma
                ? _text(
                    'The test can fill this in if blank. Check the QQ number before enabling the relay.',
                    '可留空并通过测试连接自动填入。启用前请核对 QQ 号。',
                  )
                : _text(
                    'Checked against the OneBot account. A mismatch disconnects instead of answering as the wrong account.',
                    '与 OneBot 上报的账号核对；不一致会断开，避免用错账号回复。',
                  ),
          ),
          SizedBox(height: tokens.space3),
          KitField(
            key: const ValueKey('onebot-users'),
            label: _text('Allowed QQ numbers', '允许的 QQ 号'),
            controller: _users,
            maxLines: 3,
            minLines: 1,
            enabled: !_busy,
            disabledReason: _busy ? _text('Saving', '正在保存') : null,
            helper: _text(
              'One number per line or comma. Empty means nobody.',
              '每行一个或用逗号分隔。留空表示任何人都不能驱动 Agent。',
            ),
          ),
          SizedBox(height: tokens.space3),
          KitField(
            key: const ValueKey('onebot-groups'),
            label: _text('Allowed group numbers', '允许的群号'),
            controller: _groups,
            maxLines: 3,
            minLines: 1,
            enabled: !_busy,
            disabledReason: _busy ? _text('Saving', '正在保存') : null,
            helper: _text(
              'A group must be listed here before the bot answers in it.',
              '只有列在这里的群，机器人才能回复。',
            ),
          ),
          SizedBox(height: tokens.space2),
          KitButton.secondary(
            key: const ValueKey('onebot-groups-fetch'),
            label: _text('Choose from the bot\'s groups', '从机器人拉取群列表'),
            onPressed: _busy ? null : _fetchGroups,
            working: _busy,
          ),
          SizedBox(height: tokens.space3),
          KitSwitchRow(
            key: const ValueKey('onebot-direct'),
            title: _text('Allow private chat', '允许私聊'),
            value: _allowDirect,
            onChanged: _busy
                ? null
                : (value) => setState(() => _allowDirect = value),
          ),
          KitSwitchRow(
            key: const ValueKey('onebot-group'),
            title: _text('Allow group chat', '允许群聊'),
            value: _allowGroup,
            onChanged: _busy
                ? null
                : (value) => setState(() => _allowGroup = value),
          ),
          KitSwitchRow(
            key: const ValueKey('onebot-mention'),
            title: _text('Require @ or a command in groups', '群聊需要 @ 或命令'),
            supporting: _text(
              'Without this every group message becomes an agent prompt.',
              '关闭后群内每条消息都会成为 Agent 指令。',
            ),
            value: _requireMention,
            onChanged: _busy
                ? null
                : (value) => setState(() => _requireMention = value),
          ),
          SizedBox(height: tokens.space3),
          KitSwitchRow(
            key: const ValueKey('onebot-enabled'),
            title: _text('Enable this channel', '启用该渠道'),
            supporting: _text(
              'Connects while the app runs. Android may stop background work; this is not a permanent service.',
              'App 运行期间保持连接。Android 可能暂停后台进程，这不是永久在线服务。',
            ),
            value: _enabled,
            onChanged: _busy
                ? null
                : (value) => setState(() => _enabled = value),
          ),
          if (_error != null)
            KitNotice(
              key: const ValueKey('onebot-error'),
              message: _error!,
              tone: AppStatusTone.failure,
            ),
          if (_notice != null)
            KitNotice(message: _notice!, tone: AppStatusTone.ok),
          KitButton.primary(
            key: const ValueKey('onebot-save'),
            label: _enabled
                ? _text('Save and enable', '保存并启用')
                : _text('Save settings', '保存设置'),
            onPressed: _busy || !_loaded ? null : _save,
            working: _busy,
          ),
          SizedBox(height: tokens.space2),
          KitButton.secondary(
            key: const ValueKey('onebot-test'),
            label: _isSnowLuma
                ? _text('Test connection and QQ account', '测试连接与 QQ 账号')
                : _text('Test connection', '测试连接'),
            onPressed: _busy || !_loaded ? null : _test,
            working: _busy,
          ),
          if (snapshot.configured) ...[
            SizedBox(height: tokens.space2),
            KitButton.tertiary(
              key: const ValueKey('onebot-remove'),
              label: _text('Remove configuration', '删除配置'),
              destructive: true,
              onPressed: _busy ? null : _clear,
            ),
          ],
          SizedBox(height: tokens.space4),
          _CapabilityList(
            title: _text('What this channel can do', '该渠道的能力'),
            capabilities: snapshot.capabilities,
            zh: _zh,
          ),
          SizedBox(height: tokens.space3),
          KitGroupNote(
            message: _text(
              'This is a third-party QQ connection. Use a trusted host; messages sent through it leave the app. A ready WebUI is not proof that QQ is online. Permission requests still have to be handled in OpenCode Plus.',
              '这是第三方 QQ 接入。请使用可信主机，通过此渠道收发的消息会离开 App。WebUI 就绪并不代表 QQ 在线；Agent 权限确认仍需在 OpenCode Plus 中处理。',
            ),
          ),
        ],
      ),
    );
  }

  String _stateText(ProviderState state, bool enabled) {
    if (!enabled) return _text('Off', '已关闭');
    return switch (state) {
      ProviderState.disabled => _text('Off', '已关闭'),
      ProviderState.needsSetup => _text('Needs setup', '待配置'),
      ProviderState.connecting => _text('Connecting…', '正在连接…'),
      ProviderState.online => _text('Connected', '已连接'),
      ProviderState.reconnecting => _text('Reconnecting…', '正在重连…'),
      ProviderState.error => _text('Connection problem', '连接异常'),
      ProviderState.closed => _text('Closed', '已关闭'),
    };
  }

  KitTextTone _stateTextTone(ProviderState state) => switch (state) {
    ProviderState.online => KitTextTone.success,
    ProviderState.error || ProviderState.reconnecting => KitTextTone.attention,
    ProviderState.connecting => KitTextTone.accent,
    _ => KitTextTone.secondary,
  };
}

/// The honest capability table: everything the channel cannot do, with the
/// provider's own reason. Shown on every channel page so "why can't it send an
/// image?" is answerable without reading code.
class _CapabilityList extends StatelessWidget {
  const _CapabilityList({
    required this.title,
    required this.capabilities,
    required this.zh,
  });

  final String title;
  final ChannelCapabilities capabilities;
  final bool zh;

  static const _labels = {
    ChannelCapability.directMessage: ('Direct messages', '私聊'),
    ChannelCapability.groupMessage: ('Group messages', '群聊'),
    ChannelCapability.activeMessage: ('Active messages', '主动消息'),
    ChannelCapability.passiveReply: ('Passive replies', '被动回复'),
    ChannelCapability.image: ('Images', '图片'),
    ChannelCapability.file: ('Files', '文件'),
    ChannelCapability.voice: ('Voice', '语音'),
    ChannelCapability.messageReply: ('Message quotes', '消息引用'),
    ChannelCapability.messageEdit: ('Message editing', '消息编辑'),
    ChannelCapability.messageRecall: ('Message recall', '消息撤回'),
    ChannelCapability.messageQuery: ('Message lookup', '消息查询'),
    ChannelCapability.longText: ('Long text', '长文本'),
  };

  static const _statusLabels = {
    CapabilityStatus.native: ('native', '原生'),
    CapabilityStatus.extension: ('extension', '扩展'),
    CapabilityStatus.application: ('application', '应用层实现'),
    CapabilityStatus.unsupported: ('unsupported', '不支持'),
    CapabilityStatus.unverified: ('unverified', '未验证'),
  };

  @override
  Widget build(BuildContext context) {
    final tokens = KitTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        KitText(title, role: KitTextRole.body, tone: KitTextTone.primary),
        SizedBox(height: tokens.space2),
        for (final entry in capabilities.all.entries)
          Padding(
            padding: EdgeInsets.only(bottom: tokens.space2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 96,
                  child: KitText(
                    zh ? _labels[entry.key]!.$2 : _labels[entry.key]!.$1,
                    role: KitTextRole.caption,
                    tone: entry.value.usable
                        ? KitTextTone.secondary
                        : KitTextTone.attention,
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      KitText(
                        '${zh ? _statusLabels[entry.value.status]!.$2 : _statusLabels[entry.value.status]!.$1}'
                        '${entry.value.requiresPermission ? (zh ? ' · 需要平台授权' : ' · needs platform permission') : ''}',
                        role: KitTextRole.caption,
                        tone: entry.value.usable
                            ? KitTextTone.secondary
                            : KitTextTone.attention,
                      ),
                      if (entry.value.note != null)
                        KitText(entry.value.note!, role: KitTextRole.caption),
                      if (entry.value.limit != null)
                        KitText(
                          entry.value.limit!,
                          role: KitTextRole.caption,
                          tone: KitTextTone.secondary,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
