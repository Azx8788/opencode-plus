import 'dart:async';

import 'package:flutter/material.dart';

import '../../../builtin/builtin_server.dart' show looksLikeInAppServer;
import '../../../channels/channel_hub.dart';
import '../../../channels/channel_tasks.dart';
import '../../../channels/manager/manager_config.dart';
import '../../../domain/model_name_order.dart';
import '../../../domain/models.dart' show ModelRef;
import '../../../domain/provider_presentation.dart';
import '../../../domain/server_gateway.dart' show CatalogModel;
import '../../../state/connection.dart';
import '../../app_iconography.dart';
import '../../app_theme.dart' show AppStatusTone;
import '../../kit/kit.dart';
import '../custom_providers_screen.dart';

/// The manager model's settings, and what the channels have been doing.
class ManagerAgentScreen extends StatefulWidget {
  const ManagerAgentScreen({super.key, required this.controller});

  final ConnectionController controller;

  @override
  State<ManagerAgentScreen> createState() => _ManagerAgentScreenState();
}

class _ManagerAgentScreenState extends State<ManagerAgentScreen> {
  ConnectionController get _controller => widget.controller;
  late final ChannelHub _hub = _controller.channels;
  final _steps = TextEditingController(text: '6');

  bool _enabled = false;
  bool _loaded = false;
  bool _busy = false;
  ModelRef? _draft;
  String? _draftOwner;
  String? _notice;
  String? _error;

  bool get _zh => Localizations.localeOf(context).languageCode == 'zh';
  String _text(String en, String zh) => _zh ? zh : en;

  @override
  void initState() {
    super.initState();
    _hub.addListener(_changed);
    _controller.addListener(_changed);
    unawaited(_hub.initialize().then((_) => _load()));
    if (_controller.channelManagerProfileID != null) {
      unawaited(_controller.ensureCatalog());
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _load() {
    if (!mounted) return;
    final config = _hub.managerAgentConfig;
    setState(() {
      _steps.text = '${config.maxSteps}';
      _enabled = config.enabled;
      _loaded = true;
    });
  }

  @override
  void dispose() {
    _hub.removeListener(_changed);
    _controller.removeListener(_changed);
    _steps.dispose();
    super.dispose();
  }

  static ModelRef _ref(CatalogModel model) =>
      ModelRef(providerID: model.providerID, modelID: model.id);

  static CatalogModel? _find(Iterable<CatalogModel> models, ModelRef? ref) =>
      models
          .where(
            (model) =>
                model.providerID == ref?.providerID && model.id == ref?.modelID,
          )
          .firstOrNull;

  String _providerName(String id) => presentedProviderRouteName(
    id,
    _controller.catalog?.providers
        .where((provider) => provider.id == id)
        .firstOrNull
        ?.name,
  );

  ModelRef? _selection(String? owner, List<CatalogModel> models) {
    if (owner == null) return null;
    if (_draft != null) return _draftOwner == owner ? _draft : null;
    final saved = _hub.managerAgentConfig;
    if (saved.providerModel != null) {
      return saved.profileID == owner ? saved.providerModel : null;
    }
    // Prefill a new setup, but never replace an existing provider automatically.
    if (saved.usesLegacy) return null;
    final current = _find(models, _controller.selectedModel?.normalized);
    if (current != null) return _ref(current);
    return models.length == 1 ? _ref(models.single) : null;
  }

  Future<void> _pickModel() async {
    final owner = _controller.channelManagerProfileID;
    final models = _controller.channelManagerModels.toList();
    if (owner == null || models.isEmpty) return;
    final providers = {
      for (final provider in _controller.catalog?.providers ?? [])
        provider.id: presentedProviderRouteName(provider.id, provider.name),
    };
    String providerName(CatalogModel model) =>
        providers[model.providerID] ?? model.providerID;
    models.sort((a, b) {
      final providers = compareModelNames(providerName(a), providerName(b));
      return providers == 0 ? compareModelNames(a.name, b.name) : providers;
    });
    final title = _text('Choose manager model', '选择管理模型');
    final selected = _find(models, _selection(owner, models));
    final searchable = KitSearchField.worthShowing(models.length);
    var query = '';
    final choice = await showKitSheet<CatalogModel>(
      context,
      title: title,
      subtitle: _text('Models from your configured providers', '来自已配置的供应商'),
      height: searchable ? KitSheetHeight.full : KitSheetHeight.content,
      body: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          final visible = models
              .where(
                (model) => '${model.name} ${model.id} ${providerName(model)}'
                    .toLowerCase()
                    .contains(query),
              )
              .toList();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (searchable)
                KitSearchField(
                  label: _text('Search models or providers', '搜索模型或供应商'),
                  resultCount: visible.length,
                  onChanged: (value) =>
                      setSheetState(() => query = value.trim().toLowerCase()),
                ),
              KitChoiceList<CatalogModel>.single(
                semanticsLabel: title,
                choices: [
                  for (final model in visible)
                    KitChoice(
                      key: ValueKey(
                        'manager-pick-${model.providerID}/${model.id}',
                      ),
                      value: model,
                      title: model.name,
                      supporting: '${providerName(model)} · ${model.id}',
                    ),
                ],
                selected: selected,
                onSelected: (model) => Navigator.of(sheetContext).pop(model),
                empty: KitStateView(
                  size: KitStateSize.inline,
                  icon: AppIconography.search,
                  title: _text('No matching models', '没有匹配的模型'),
                ),
              ),
            ],
          );
        },
      ),
    );
    if (!mounted ||
        choice == null ||
        owner != _controller.channelManagerProfileID) {
      return;
    }
    final ref = _ref(choice);
    if (_find(_controller.channelManagerModels, ref) == null) return;
    setState(() {
      _draft = ref;
      _draftOwner = owner;
      _notice = null;
      _error = null;
    });
  }

  Future<void> _openProviders() async {
    await Navigator.of(context).push<void>(
      KitPageRoute<void>(
        builder: (_) => CustomProvidersScreen(controller: _controller),
      ),
    );
    if (mounted && _controller.channelManagerProfileID != null) {
      await _controller.ensureCatalog();
    }
  }

  Future<void> _save() async {
    if (_busy || !_loaded) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final saved = _hub.managerAgentConfig;
      final owner = _controller.channelManagerProfileID;
      final models = _controller.channelManagerModels.toList();
      final selected = _find(models, _selection(owner, models));
      final keepLegacy = saved.usesLegacy && saved.enabled && _draft == null;
      if (_enabled && selected == null && !keepLegacy) {
        throw FormatException(
          owner == null
              ? _text(
                  'Connect to this phone’s OpenCode server first.',
                  '请先连接本机 OpenCode 服务器。',
                )
              : _text(
                  'Choose a model from a configured provider first.',
                  '请先从已配置的供应商中选择模型。',
                ),
        );
      }
      final steps = _steps.text.trim();
      final maxSteps = steps.isEmpty ? 6 : int.tryParse(steps);
      if (maxSteps == null || maxSteps < 1) {
        throw FormatException(
          _text('Tool steps must be a positive whole number.', '工具步数必须是正整数。'),
        );
      }
      final next = selected != null && (_enabled || _draft != null)
          ? ManagerAgentConfig(
              enabled: _enabled,
              providerModel: _ref(selected),
              profileID: owner,
              maxSteps: maxSteps,
            )
          : saved.copyWith(enabled: _enabled, maxSteps: maxSteps);
      await _hub.saveManagerAgent(next);
      if (!mounted) return;
      setState(() {
        _notice = _text('Saved.', '已保存。');
        _draft = null;
        _draftOwner = null;
      });
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Object {
      if (mounted) {
        setState(() {
          _error = _text('Could not save the manager settings.', '无法保存管理代理设置。');
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KitTokens.of(context);
    final tasks = _hub.tasks.recent(limit: 12);
    final owner = _controller.channelManagerProfileID;
    final models = _controller.channelManagerModels.toList();
    final selection = _selection(owner, models);
    final selected = _find(models, selection);
    final editing = _loaded && !_busy;

    return KitScreen(
      topBar: KitTopBar(title: _text('Manager agent', '管理代理')),
      width: KitScreenWidth.reading,
      body: ListView(
        padding: KitScreen.padding(context),
        children: [
          KitText(
            _text(
              'The manager reviews QQ messages and decides what to hand to the executor and what to send back. Choose a model from Providers; its endpoint and credentials are reused, and it can differ from the executor’s model.',
              '管理代理处理 QQ 消息，决定哪些交给执行 Agent、哪些回复给用户。直接选择「供应商」里的模型即可，无需重复填写接口地址和密钥，也可以选择与执行 Agent 不同的模型。',
            ),
            role: KitTextRole.body,
          ),
          SizedBox(height: tokens.space4),
          KitSwitchRow(
            key: const ValueKey('manager-enabled'),
            title: _text('Use a manager agent', '启用管理代理'),
            supporting: _text(
              'Off: QQ channels relay the executor’s last message, as before.',
              '关闭时：QQ 渠道照常转发执行 Agent 的最后一条消息。',
            ),
            value: _enabled,
            onChanged: editing
                ? (value) => setState(() => _enabled = value)
                : null,
          ),
          SizedBox(height: tokens.space4),
          KitRowGroup(
            margin: EdgeInsets.zero,
            children: [
              KitRow(
                key: const ValueKey('manager-model'),
                title: _text('Manager model', '管理模型'),
                supporting: TextSpan(
                  text: switch ((selected, selection)) {
                    (final model?, _) =>
                      '${model.name} · ${_providerName(model.providerID)}',
                    (_, final ref?) => _text(
                      '${ref.wireName} (unavailable)',
                      '${ref.wireName}（不可用）',
                    ),
                    _ when owner == null => _text(
                      'Connect to this phone’s OpenCode server',
                      '请先连接本机 OpenCode 服务器',
                    ),
                    _ when _controller.catalogLoading => _text(
                      'Loading models…',
                      '正在读取模型…',
                    ),
                    _ when _controller.catalogError != null => _text(
                      'Could not load models. Refresh to try again.',
                      '未能读取模型，请刷新重试',
                    ),
                    _ when models.isEmpty => _text(
                      'No models from configured providers',
                      '暂无可用的供应商模型',
                    ),
                    _ => _text('Choose from your providers', '从已有供应商中选择'),
                  },
                ),
                leading: KitRow.icon(context, AppIconography.model),
                onTap: editing && models.isNotEmpty ? _pickModel : null,
              ),
            ],
          ),
          if (_hub.managerAgentConfig.usesLegacy)
            KitGroupNote(
              message: _text(
                'The old independent configuration is kept until you select and save a provider model.',
                '旧版独立配置仍保留；选择供应商模型并保存后才会切换。',
              ),
            ),
          if (looksLikeInAppServer(_controller.profile))
            KitButton.tertiary(
              key: const ValueKey('manager-providers'),
              label: _text('Provider settings', '供应商设置'),
              onPressed: editing ? _openProviders : null,
            ),
          if (owner != null && models.isEmpty && !_controller.catalogLoading)
            KitButton.tertiary(
              label: _text('Refresh models', '刷新模型'),
              onPressed: editing ? _controller.refreshCatalog : null,
            ),
          SizedBox(height: tokens.space3),
          KitField(
            key: const ValueKey('manager-steps'),
            label: _text('Tool steps per request', '每次请求的工具步数上限'),
            kind: KitFieldKind.number,
            controller: _steps,
            enabled: editing,
            disabledReason: editing
                ? null
                : _text('Settings not ready', '设置尚未就绪'),
            hint: '6',
            helper: _text(
              'A manager that keeps calling tools is a bug, not a conversation.',
              '反复调用工具不收敛属于缺陷，不能让它一直循环。',
            ),
          ),
          if (_error != null) ...[
            SizedBox(height: tokens.space3),
            KitNotice(message: _error!, tone: AppStatusTone.failure),
          ],
          if (_notice != null) ...[
            SizedBox(height: tokens.space3),
            KitNotice(message: _notice!, tone: AppStatusTone.ok),
          ],
          SizedBox(height: tokens.space4),
          KitButton.primary(
            key: const ValueKey('manager-save'),
            label: _text('Save', '保存'),
            onPressed: editing ? _save : null,
            working: _busy,
          ),
          SizedBox(height: tokens.space6),
          KitText(
            _text('What the channels have done', '渠道任务记录'),
            role: KitTextRole.label,
          ),
          SizedBox(height: tokens.space2),
          KitText(
            _text(
              'An answer that the agent produced but the platform refused is listed as "not delivered" — the two failures are different.',
              'Agent 已产出但平台拒绝发送的答复会标为「未送达」——两种失败不是一回事。',
            ),
            role: KitTextRole.caption,
          ),
          SizedBox(height: tokens.space3),
          if (tasks.isEmpty)
            KitGroupNote(message: _text('No tasks recorded yet.', '还没有任务记录。'))
          else
            for (final task in tasks) ...[
              _TaskRow(task: task),
              SizedBox(height: tokens.space2),
            ],
          SizedBox(height: tokens.space5),
          KitGroupNote(
            message: _text(
              'The manager cannot approve permissions, cannot reach another conversation, and cannot send a file. Those stay in the app and in the channel\'s own limits.',
              '管理代理不能批准权限、不能联系其它会话、不能发送文件。这些仍由应用和渠道自身的限制决定。',
            ),
          ),
        ],
      ),
    );
  }
}

class _TaskRow extends StatelessWidget {
  const _TaskRow({required this.task});

  final ChannelTaskRecord task;

  @override
  Widget build(BuildContext context) {
    final tokens = KitTokens.of(context);
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    String text(String en, String value) => zh ? value : en;

    final failed = task.answeredButUndelivered;
    return KitRow(
      key: ValueKey('manager-task-${task.id}'),
      title: task.prompt.isEmpty ? task.id : task.prompt,
      supporting: TextSpan(
        text:
            '${task.status.name} · ${task.delivery.name}'
            '${task.result != null && task.result!.isNotEmpty ? ' · ${_trim(task.result!)}' : ''}',
      ),
      leading: KitRow.icon(
        context,
        failed ? AppIconography.warning : AppIconography.chat,
      ),
      trailing: KitStatusTag(
        label: failed ? text('not delivered', '未送达') : task.status.name,
        tone: failed
            ? KitStatusTagTone.needsYou
            : task.status == ChannelTaskStatus.completed
            ? KitStatusTagTone.done
            : KitStatusTagTone.failed,
      ),
      onTap: null,
      padding: EdgeInsets.symmetric(vertical: tokens.space1),
    );
  }

  static String _trim(String value) =>
      value.length <= 40 ? value : '${value.substring(0, 40)}…';
}
