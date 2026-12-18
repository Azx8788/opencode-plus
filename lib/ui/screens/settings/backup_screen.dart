import 'dart:async';

import 'package:flutter/material.dart';

import '../../../backup/app_backup.dart';
import '../../../backup/app_restore.dart';
import '../../../backup/backup_controller.dart';
import '../../../backup/backup_restore_controller.dart';
import '../../../backup/backup_wiring.dart';
import '../../../builtin/project_export.dart' show ProjectExportFailure;
import '../../../state/connection.dart';
import '../../app_theme.dart' show AppStatusTone;
import '../../kit/kit.dart';
import 'restored_chats_screen.dart';

/// "Backup and restore": one zip with the settings, the credentials and the
/// conversations of a window the person chooses — and the way back in.
///
/// This half only builds the controllers (they need plugins and the
/// connection); [BackupPage] draws them, so the page itself can be tested with
/// fakes.
class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key, required this.controller});

  final ConnectionController controller;

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  BackupController? _backup;
  RestoreController? _restore;
  Object? _openError;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    try {
      final backup = await createBackupController(widget.controller);
      final restore = await createRestoreController(widget.controller);
      if (!mounted) {
        backup.dispose();
        restore.dispose();
        return;
      }
      setState(() {
        _backup = backup;
        _restore = restore;
      });
      unawaited(backup.loadChoices());
      await restore.refreshRestored();
    } on Object catch (error) {
      if (mounted) setState(() => _openError = error);
    }
  }

  @override
  void dispose() {
    _backup?.dispose();
    _restore?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final backup = _backup;
    final restore = _restore;
    if (backup == null || restore == null) {
      return KitScreen(
        topBar: KitTopBar(title: _text(context, 'Backup and restore', '备份与恢复')),
        width: KitScreenWidth.reading,
        body: Center(
          child: _openError == null
              ? const CircularProgressIndicator()
              : KitText(
                  _text(
                    context,
                    'The backup page could not start on this build.',
                    '此版本无法启动备份页面。',
                  ),
                  role: KitTextRole.body,
                ),
        ),
      );
    }
    return ListenableBuilder(
      listenable: Listenable.merge([backup, restore]),
      builder: (context, _) => BackupPage(backup: backup, restore: restore),
    );
  }
}

bool _isZh(BuildContext context) =>
    Localizations.localeOf(context).languageCode == 'zh';

String _text(BuildContext context, String en, String zh) =>
    _isZh(context) ? zh : en;

/// The page, drawn from two controllers' state: what to export, and what to
/// put back.
class BackupPage extends StatelessWidget {
  const BackupPage({super.key, required this.backup, required this.restore});

  final BackupController backup;
  final RestoreController restore;

  String _daysLabel(BuildContext context, int days) => days <= 0
      ? _text(context, 'All', '全部')
      : _text(context, '$days days', '$days 天');

  Future<void> _chooseCustomRange(BuildContext context) async {
    final options = backup.options;
    final now = DateTime.now();
    final start = await showKitDatePicker(
      context,
      title: _text(context, 'Start date', '开始日期'),
      initial: options.customStart ?? now.subtract(const Duration(days: 30)),
      first: DateTime(2000),
      last: now,
      confirmLabel: _text(context, 'Next', '下一步'),
    );
    if (start == null || !context.mounted) return;
    final end = await showKitDatePicker(
      context,
      title: _text(context, 'End date', '结束日期'),
      initial: options.customEnd ?? now,
      first: DateTime(2000),
      last: now,
      confirmLabel: _text(context, 'Use range', '使用范围'),
    );
    if (end == null) return;
    backup.setOptions(
      options.copyWith(
        customStart: start.isBefore(end) ? start : end,
        customEnd: start.isBefore(end) ? end : start,
      ),
    );
  }

  Future<void> _chooseSessions(BuildContext context) async {
    await backup.loadChoices();
    final choices = backup.chatChoices;
    if (!context.mounted || choices.isEmpty) return;
    final selected = {
      for (final choice in choices)
        if (backup.chatSelected(choice)) choice.id,
    };
    String query = '';
    final result = await showKitSheet<Set<String>>(
      context,
      title: _text(context, 'Choose conversations', '选择对话'),
      subtitle: _text(
        context,
        'In-range conversations start selected. Search to add older ones or remove any conversation.',
        '范围内的对话默认选中。可搜索并添加更早的对话，也可取消任意对话。',
      ),
      height: KitSheetHeight.full,
      sheetKey: const ValueKey('backup-chat-picker'),
      body: (sheet) => StatefulBuilder(
        builder: (context, setSheetState) {
          final needle = query.trim().toLowerCase();
          final visible = choices.where((chat) {
            if (needle.isEmpty) return true;
            return '${chat.title ?? ''} ${chat.id}'.toLowerCase().contains(
              needle,
            );
          }).toList();
          return SizedBox(
            height: MediaQuery.sizeOf(sheet).height * 0.68,
            child: Column(
              children: [
                KitSearchField(
                  label: _text(context, 'Search conversations', '搜索对话'),
                  resultCount: visible.length,
                  onChanged: (value) => setSheetState(() => query = value),
                ),
                if (backup.chatChoicesTruncated)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: KitText(
                      _text(
                        context,
                        'Only the newest 5,000 conversations are listed.',
                        '列表仅包含最新的 5,000 段对话。',
                      ),
                      role: KitTextRole.caption,
                      tone: KitTextTone.attention,
                    ),
                  ),
                Expanded(
                  child: ListView(
                    children: [
                      for (final chat in visible)
                        KitSwitchRow(
                          key: ValueKey('backup-chat-choice-${chat.id}'),
                          title: (chat.title ?? '').trim().isEmpty
                              ? chat.id
                              : chat.title!.trim(),
                          supporting: _backupChatDateLabel(context, chat),
                          value: selected.contains(chat.id),
                          onChanged: (value) => setSheetState(() {
                            if (value) {
                              selected.add(chat.id);
                            } else {
                              selected.remove(chat.id);
                            }
                          }),
                        ),
                      if (visible.isEmpty)
                        KitSearchNoMatch(
                          query: query,
                          onClear: () => setSheetState(() => query = ''),
                        ),
                    ],
                  ),
                ),
                KitButton.primary(
                  label: _text(
                    context,
                    'Use ${selected.length} conversations',
                    '使用 ${selected.length} 段对话',
                  ),
                  onPressed: () => Navigator.of(sheet).pop({...selected}),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (result == null) return;
    for (final chat in choices) {
      backup.setChatSelected(chat, result.contains(chat.id));
    }
  }

  String _backupChatDateLabel(BuildContext context, BackupChatSummary chat) {
    final inRange = sessionSelectedInWindow(
      chat,
      backup.options.copyWith(
        includeSessionIDs: const {},
        excludeSessionIDs: const {},
      ),
      DateTime.now(),
    );
    final date = chat.activity == null
        ? _text(context, 'Undated', '无日期')
        : _day(DateTime.fromMillisecondsSinceEpoch(chat.activity!));
    return '$date · ${inRange ? _text(context, 'In range', '范围内') : _text(context, 'Exception', '例外')}';
  }

  String _size(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) return '${(bytes / 1024).round()} KB';
    return '$bytes B';
  }

  String _day(DateTime? at) {
    if (at == null) return '';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${at.year}-${two(at.month)}-${two(at.day)} '
        '${two(at.hour)}:${two(at.minute)}';
  }

  String _failure(BuildContext context, ProjectExportFailure? failure) =>
      switch (failure) {
        ProjectExportFailure.destination => _text(
          context,
          'The chosen place refused the file or went away. Try another folder.',
          '所选位置拒绝了文件或已断开，请换一个文件夹。',
        ),
        ProjectExportFailure.space => _text(
          context,
          'The chosen place is full. Free some room and try again.',
          '所选位置空间不足，请清理后重试。',
        ),
        ProjectExportFailure.source => _text(
          context,
          'A file could not be read. Try again, or choose fewer days.',
          '有文件读取失败，请重试或减少天数。',
        ),
        ProjectExportFailure.cancelled => _text(context, 'Stopped.', '已停止。'),
        ProjectExportFailure.failed => _text(
          context,
          'The export did not finish. Try again, or pick another folder.',
          '导出未完成，请重试或换一个文件夹。',
        ),
        null => '',
      };

  String _readFailure(
    BuildContext context,
    BackupReadFailure? failure,
  ) => switch (failure) {
    BackupReadFailure.missing => _text(
      context,
      'This file is not a backup. Pick the .zip the app exported.',
      '这个文件不是备份，请选择 App 导出的 .zip。',
    ),
    BackupReadFailure.notABackup => _text(
      context,
      'This is a different kind of zip — a project export, not a backup.',
      '这是另一种压缩包（例如项目导出），不是备份。',
    ),
    BackupReadFailure.tooNew => _text(
      context,
      'This backup was made by a newer version of the app. Update, then try again.',
      '这个备份由更新版本的 App 生成，请先更新再导入。',
    ),
    BackupReadFailure.tooOld => _text(
      context,
      'This backup uses an older format that this build no longer imports.',
      '此备份使用旧格式，此版本不再支持导入。',
    ),
    BackupReadFailure.damaged => _text(
      context,
      'The archive is damaged — a download cut short, perhaps. Export a new one.',
      '压缩包已损坏（可能是下载不完整），请重新导出一份。',
    ),
    BackupReadFailure.empty => _text(
      context,
      'The archive holds nothing to put back.',
      '这个压缩包里没有可恢复的内容。',
    ),
    null => '',
  };

  String _transferFailure(
    BuildContext context,
    ProjectExportFailure? failure,
  ) => switch (failure) {
    ProjectExportFailure.destination => _text(
      context,
      'The file could not be opened. Copy it to this phone and try again.',
      '无法打开该文件，请先复制到本机再试。',
    ),
    ProjectExportFailure.space => _text(
      context,
      'No room to unpack the archive. Free some space and try again.',
      '空间不足，无法解压，请清理后重试。',
    ),
    ProjectExportFailure.cancelled => _text(context, 'Stopped.', '已停止。'),
    ProjectExportFailure.source => _text(
      context,
      'The archive could not be unpacked. Is it really a .zip?',
      '压缩包无法解压，它确实是 .zip 吗？',
    ),
    ProjectExportFailure.failed => _text(
      context,
      'The import did not finish. Try again.',
      '导入未完成，请重试。',
    ),
    null => '',
  };

  String? _exportStatus(BuildContext context) {
    switch (backup.phase) {
      case BackupPhase.collecting:
        if (backup.chatsTotal > 0) {
          return _text(
            context,
            'Reading conversations ${backup.chatsDone} of ${backup.chatsTotal}…',
            '正在读取对话 ${backup.chatsDone}/${backup.chatsTotal}…',
          );
        }
        return _text(
          context,
          'Reading settings and conversations…',
          '正在读取设置与对话…',
        );
      case BackupPhase.staging:
        return _text(context, 'Packing the archive…', '正在整理备份内容…');
      case BackupPhase.picking:
        return _text(context, 'Choose where to save it.', '请选择保存位置。');
      case BackupPhase.writing:
        final percent = (backup.progress * 100).round();
        return _text(
          context,
          'Writing… $percent% of ${_size(backup.bytesTotal)}',
          '正在写入… $percent%（共 ${_size(backup.bytesTotal)}）',
        );
      case BackupPhase.done:
        final bundle = backup.bundle;
        if (bundle == null) return _text(context, 'Done.', '已完成。');
        final parts = <String>[
          if (bundle.sessions > 0)
            _text(
              context,
              '${bundle.sessions} conversations (${bundle.messages} messages)',
              '${bundle.sessions} 个对话（${bundle.messages} 条消息）',
            ),
          _text(
            context,
            '${bundle.settings} settings',
            '${bundle.settings} 项设置',
          ),
          if (backup.options.includeSecrets)
            _text(
              context,
              '${bundle.secrets} credentials',
              '${bundle.secrets} 个密钥',
            ),
          if (bundle.serverFiles > 0)
            _text(
              context,
              '${bundle.serverFiles} provider files',
              '${bundle.serverFiles} 个供应商文件',
            ),
        ];
        return _text(
          context,
          'Saved: ${parts.join(', ')} · ${_size(backup.result?.bytes ?? bundle.bytes)}',
          '已保存：${parts.join('、')} · ${_size(backup.result?.bytes ?? bundle.bytes)}',
        );
      case BackupPhase.failed:
        switch (backup.failureKind) {
          case 'credentials':
            return _text(
              context,
              'Credentials could not be read, so no backup was written. Unlock the device and try again.',
              '无法读取密钥，因此没有写出备份。请解锁设备后重试。',
            );
          case 'server-files':
            return _text(
              context,
              'Provider files in the in-app server could not be read, so no backup was written. Open the app’s server and try again, or turn Credentials off.',
              '无法读取 App 内置服务器里的供应商文件，因此没有写出备份。请打开内置服务器后重试，或关闭“密钥与登录信息”。',
            );
          case 'settings':
            return _text(
              context,
              'Settings could not be read, so no backup was written. Try again.',
              '无法读取设置，因此没有写出备份。请重试。',
            );
          case 'empty':
            return _text(
              context,
              'There is no settings, credentials or conversation data to save.',
              '没有可保存的设置、密钥或对话内容。',
            );
          case 'too-large':
            return _text(
              context,
              'This backup is larger than the app can restore. Choose fewer days or use Text only.',
              '备份超过 App 可恢复的大小。请缩短对话范围或开启“只保留文字”。',
            );
          case null:
            return _failure(context, backup.result?.failure);
          default:
            return _failure(context, backup.result?.failure);
        }
      case BackupPhase.idle:
        return null;
    }
  }

  String? _restoreStatus(BuildContext context) {
    switch (restore.phase) {
      case RestorePhase.picking:
        return _text(context, 'Choose the backup file.', '请选择备份文件。');
      case RestorePhase.reading:
        return restore.bytesDone > 0
            ? _text(
                context,
                'Unpacking… ${_size(restore.bytesDone)}',
                '正在解压… ${_size(restore.bytesDone)}',
              )
            : _text(context, 'Reading the archive…', '正在读取压缩包…');
      case RestorePhase.inspecting:
        return _text(
          context,
          'This archive can be put back. Choose what to restore.',
          '可以恢复。请选择要恢复的内容。',
        );
      case RestorePhase.applying:
        return _text(context, 'Putting it back…', '正在恢复…');
      case RestorePhase.done:
        final parts = <String>[
          if (restore.settingsResult != null)
            _text(
              context,
              '${restore.settingsResult!.total} settings',
              '${restore.settingsResult!.total} 项设置',
            ),
          if (restore.secretsResult != null)
            _text(
              context,
              '${restore.secretsResult!.total} credentials',
              '${restore.secretsResult!.total} 个密钥',
            ),
          if (restore.serverFilesWritten > 0)
            _text(
              context,
              '${restore.serverFilesWritten} provider files updated',
              '${restore.serverFilesWritten} 个供应商文件已更新',
            ),
          if (restore.chatsImported > 0)
            _text(
              context,
              '${restore.chatsImported} conversations in chat history',
              '${restore.chatsImported} 段对话已进入聊天历史',
            ),
          if (restore.chatsReadOnly > 0)
            _text(
              context,
              '${restore.chatsReadOnly} read-only conversations',
              '${restore.chatsReadOnly} 段对话作为只读副本保留',
            ),
        ];
        if (parts.isEmpty) {
          return _text(context, 'Nothing was restored.', '没有恢复任何内容。');
        }
        return _text(
          context,
          'Restored: ${parts.join(', ')}.',
          '已恢复：${parts.join('、')}。',
        );
      case RestorePhase.partial:
      case RestorePhase.failed:
        if (restore.readFailure != null) {
          return _readFailure(context, restore.readFailure);
        }
        if (restore.transferFailure != null) {
          return _transferFailure(context, restore.transferFailure);
        }
        final failed = restore.restoreErrors.keys
            .map(
              (part) => switch (part) {
                RestorePart.settings => _text(context, 'settings', '设置'),
                RestorePart.credentials => _text(context, 'credentials', '密钥'),
                RestorePart.providerFiles => _text(
                  context,
                  'provider files',
                  '供应商文件',
                ),
                RestorePart.conversations => _text(
                  context,
                  'conversations',
                  '对话',
                ),
                RestorePart.general => _text(context, 'restore', '恢复'),
              },
            )
            .join(', ');
        final completed = restore.restoredParts
            .map(
              (part) => switch (part) {
                RestorePart.settings => _text(context, 'settings', '设置'),
                RestorePart.credentials => _text(context, 'credentials', '密钥'),
                RestorePart.providerFiles => _text(
                  context,
                  'provider files',
                  '供应商文件',
                ),
                RestorePart.conversations => _text(
                  context,
                  'conversations',
                  '对话',
                ),
                RestorePart.general => _text(context, 'restore', '恢复'),
              },
            )
            .join(', ');
        if (completed.isNotEmpty) {
          return _text(
            context,
            'Partially restored: $completed. Could not verify: $failed. Check those items before relying on them.',
            '部分内容已恢复：$completed。以下内容未能确认：$failed。请检查后再使用。',
          );
        }
        return _text(
          context,
          'Restore did not complete. Could not verify: $failed. No success was confirmed.',
          '恢复未完成，以下内容未能确认：$failed。没有内容被确认为成功。',
        );
      case RestorePhase.idle:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KitTokens.of(context);
    final options = backup.options;
    final busy = backup.busy;
    final exportStatus = _exportStatus(context);
    final failed = backup.phase == BackupPhase.failed;
    final done = backup.phase == BackupPhase.done;

    return KitScreen(
      topBar: KitTopBar(title: _text(context, 'Backup and restore', '备份与恢复')),
      width: KitScreenWidth.reading,
      body: ListView(
        padding: KitScreen.padding(context),
        children: [
          KitText(
            _text(
              context,
              'One zip with this app’s settings, its credentials and the conversations you choose to keep. Save it somewhere outside the phone; Android’s “Clear storage” deletes everything this archive holds.',
              '把 App 的设置、密钥和你选择保留的对话打成一个压缩包。请存到手机之外；Android 的“清除存储”会删掉这个包里的全部内容。',
            ),
            role: KitTextRole.body,
          ),
          SizedBox(height: tokens.space5),
          KitSectionLabel(_text(context, 'Conversation history', '对话记录范围')),
          KitSegmented<int>(
            key: const ValueKey('backup-days'),
            semanticsLabel: _text(
              context,
              'How many days of conversation',
              '导出多少天的对话',
            ),
            selected: options.days,
            segments: [
              for (final days in BackupOptions.dayChoices)
                KitSegment(value: days, label: _daysLabel(context, days)),
            ],
            onChanged: busy
                ? null
                : (days) => backup.setOptions(
                    backup.options.copyWith(days: days, clearCustomRange: true),
                  ),
            disabledReason: _text(context, 'Working', '正在处理'),
          ),
          SizedBox(height: tokens.space2),
          KitButton.secondary(
            key: const ValueKey('backup-custom-range'),
            label: options.customStart == null && options.customEnd == null
                ? _text(context, 'Choose a custom date range', '自定义日期范围')
                : _text(
                    context,
                    'Custom: ${_day(options.customStart)} – ${_day(options.customEnd)}',
                    '自定义：${_day(options.customStart)} – ${_day(options.customEnd)}',
                  ),
            onPressed: busy ? null : () => _chooseCustomRange(context),
          ),
          SizedBox(height: tokens.space2),
          KitText(
            _text(
              context,
              'A conversation counts if it was used inside the window, even if it started earlier. Whole conversations are kept, so a long chat stays readable.',
              '只要在范围内有过活动就算（即使更早开始），并保留整段对话，读起来才连贯。',
            ),
            role: KitTextRole.caption,
            tone: KitTextTone.secondary,
          ),
          SizedBox(height: tokens.space4),
          KitSectionLabel(_text(context, 'What goes in', '包含内容')),
          KitSwitchRow(
            key: const ValueKey('backup-chat'),
            title: _text(context, 'Conversations', '对话记录'),
            supporting: _text(
              context,
              'Every message of the conversations in the window.',
              '范围内对话的全部消息。',
            ),
            value: options.includeChat,
            onChanged: busy
                ? null
                : (value) => backup.setOptions(
                    backup.options.copyWith(includeChat: value),
                  ),
          ),
          if (options.includeChat && backup.loadChatChoices != null) ...[
            SizedBox(height: tokens.space2),
            if (backup.chatChoicesLoading)
              KitText(
                _text(context, 'Loading conversations…', '正在读取对话列表…'),
                role: KitTextRole.caption,
                tone: KitTextTone.secondary,
              )
            else if (backup.chatChoicesError != null)
              KitText(
                backup.chatChoicesError == 'unsupported'
                    ? _text(
                        context,
                        'Conversation selection is unavailable for this connection.',
                        '当前连接无法提供对话筛选列表。',
                      )
                    : _text(
                        context,
                        'Could not load the conversation list.',
                        '无法读取对话列表。',
                      ),
                role: KitTextRole.caption,
                tone: KitTextTone.attention,
              )
            else
              KitButton.secondary(
                key: const ValueKey('backup-select-chats'),
                label: _text(
                  context,
                  'Select conversations (${backup.chatChoices.where(backup.chatSelected).length} of ${backup.chatChoices.length})',
                  '选择对话（${backup.chatChoices.where(backup.chatSelected).length}/${backup.chatChoices.length}）',
                ),
                onPressed: busy ? null : () => _chooseSessions(context),
              ),
          ],
          KitSwitchRow(
            key: const ValueKey('backup-text-only'),
            title: _text(context, 'Text only', '只保留文字'),
            supporting: _text(
              context,
              'Drops tool calls, their output and attachments. Much smaller on agent-heavy chats, and no longer a full record.',
              '去掉工具调用、输出和附件。对 Agent 用得多的对话能小很多，但不再是完整记录。',
            ),
            value: options.textOnly && options.includeChat,
            onChanged: busy || !options.includeChat
                ? null
                : (value) => backup.setOptions(
                    backup.options.copyWith(textOnly: value),
                  ),
            disabledReason: options.includeChat
                ? null
                : _text(context, 'Conversations are off', '未包含对话'),
          ),
          KitSwitchRow(
            key: const ValueKey('backup-secrets'),
            title: _text(context, 'Credentials', '密钥与登录信息'),
            supporting: _text(
              context,
              'Bot token, saved passwords, and the provider configuration and key files of the in-app server — including custom providers. Plain text inside the zip.',
              'Bot Token、已保存的密码，以及内置服务器的供应商配置与密钥文件（含自定义供应商）。在压缩包里是明文。',
            ),
            value: options.includeSecrets,
            onChanged: busy
                ? null
                : (value) => backup.setOptions(
                    backup.options.copyWith(includeSecrets: value),
                  ),
          ),
          if (options.includeSecrets)
            Padding(
              padding: EdgeInsets.only(top: tokens.space2),
              child: KitText(
                _text(
                  context,
                  'Anyone who opens the archive can use these credentials.',
                  '任何拿到压缩包的人都能使用这些密钥。',
                ),
                role: KitTextRole.caption,
                tone: KitTextTone.attention,
              ),
            ),
          SizedBox(height: tokens.space4),
          if (exportStatus != null)
            KitNotice(
              message: exportStatus,
              tone: failed
                  ? AppStatusTone.failure
                  : done
                  ? AppStatusTone.ok
                  : AppStatusTone.neutral,
            ),
          if (backup.chatNote != null && done)
            KitText(
              backup.chatNote == 'unsupported'
                  ? _text(
                      context,
                      'This connection cannot be read for conversations, so only settings and credentials were saved.',
                      '当前连接无法读取对话，只导出了设置与密钥。',
                    )
                  : _text(
                      context,
                      'Some conversations could not be read and were left out.',
                      '部分对话读取失败，已跳过。',
                    ),
              role: KitTextRole.caption,
              tone: KitTextTone.attention,
            ),
          KitButton.primary(
            key: const ValueKey('backup-export'),
            label: done
                ? _text(context, 'Export again', '再导出一份')
                : _text(context, 'Export backup', '导出备份'),
            onPressed: busy ? null : backup.export,
            working: busy,
          ),
          if (busy) ...[
            SizedBox(height: tokens.space2),
            KitButton.secondary(
              key: const ValueKey('backup-cancel'),
              label: _text(context, 'Stop', '停止'),
              onPressed: backup.cancel,
            ),
          ],
          SizedBox(height: tokens.space4),
          KitGroupNote(
            message: _text(
              context,
              'Save the zip somewhere you would keep a password: a computer, a drive, or a mail to yourself.',
              '请把压缩包存到你保存密码的地方：电脑、网盘或发给自己。',
            ),
          ),
          if (backup.transcriptOnly > 0 && done)
            KitText(
              _text(
                context,
                '${backup.transcriptOnly} conversations have a read-only transcript because the source server cannot export restorable sessions.',
                '${backup.transcriptOnly} 段对话来自不支持会话导出的服务器，只能作为只读记录保存。',
              ),
              role: KitTextRole.caption,
              tone: KitTextTone.attention,
            ),
          if (backup.chatChoicesTruncated && done)
            KitText(
              _text(
                context,
                'The server has more than 5,000 conversations; older ones were outside this backup list.',
                '服务端对话超过 5,000 段；更早的对话不在本次可选列表中。',
              ),
              role: KitTextRole.caption,
              tone: KitTextTone.attention,
            ),
          SizedBox(height: tokens.space6),
          KitDivider.section(),
          SizedBox(height: tokens.space4),
          KitSectionLabel(_text(context, 'Restore from a backup', '从备份恢复')),
          _RestoreSection(restore: restore, page: this),
          if (restore.restored.isNotEmpty) ...[
            SizedBox(height: tokens.space6),
            KitSectionLabel(_text(context, 'Restored conversations', '已恢复的对话')),
            KitRow(
              key: const ValueKey('backup-open-restored'),
              title: _text(context, 'Restored conversations', '已恢复的对话'),
              supporting: TextSpan(
                text: _text(
                  context,
                  '${restore.restored.length} archives on this phone',
                  '本机有 ${restore.restored.length} 份',
                ),
              ),
              trailing: const KitChevron(),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => RestoredChatsScreen(controller: restore),
                ),
              ),
            ),
            SizedBox(height: tokens.space2),
            KitText(
              _text(
                context,
                'Restored conversations are a read-only record kept by this app. They are not written back into OpenCode’s own store, and cannot be continued from the chat screen.',
                '恢复的对话是 App 保存的只读记录，不会写回 OpenCode 自己的数据库，也无法在聊天页继续。',
              ),
              role: KitTextRole.caption,
              tone: KitTextTone.secondary,
            ),
          ],
        ],
      ),
    );
  }
}

/// The import half: choose a file, see what it holds, put back what is wanted.
class _RestoreSection extends StatelessWidget {
  const _RestoreSection({required this.restore, required this.page});

  final RestoreController restore;
  final BackupPage page;

  Future<void> _confirm(BuildContext context) async {
    final archive = restore.archive;
    if (archive == null || !restore.canRestore) return;
    final chosen = <String>[
      if (restore.includeSettings && archive.hasSettings) 'settings',
      if (restore.includeSecrets &&
          (archive.hasSecrets || archive.hasServerFiles))
        'credentials',
      if (restore.includeChats && archive.hasChats) 'conversations',
    ];
    if (chosen.isEmpty) return;
    final settingConflicts = restore.includeSettings
        ? restore.settingConflicts.length
        : 0;
    final secretConflicts = restore.includeSecrets
        ? restore.secretConflicts.length
        : 0;
    final providerFileConflicts = restore.includeSecrets
        ? restore.serverFileConflicts.length
        : 0;
    final confirmed = await showKitConfirm(
      context,
      title: _text(context, 'Put this backup back?', '要恢复这份备份吗？'),
      body: _text(
        context,
        'The archive is applied to this phone. Where a key differs you keep the value you chose; keys the archive does not hold are left alone.',
        '压缩包里的内容会应用到本机。有差异的项按你的选择保留；压缩包里没有的项保持现状。',
      ),
      confirmLabel: _text(context, 'Restore', '恢复'),
      cancelLabel: _text(context, 'Cancel', '取消'),
      confirmKey: const ValueKey('backup-restore-confirm'),
      kind: KitConfirmKind.destructive,
      consequences: [
        if (restore.includeSettings && archive.hasSettings)
          settingConflicts == 0
              ? _text(
                  context,
                  'Settings: no conflicts; archive values are added or kept as they are.',
                  '设置：没有冲突；会补上缺少的项，已有的相同值保持不变。',
                )
              : _text(
                  context,
                  'Settings: $settingConflicts differing keys follow your per-item choices.',
                  '设置：$settingConflicts 项有差异，按你的逐项选择处理。',
                ),
        if (restore.includeSecrets && archive.hasSecrets)
          secretConflicts == 0
              ? _text(
                  context,
                  'Credentials: no conflicts; only missing keys are added.',
                  '密钥：没有冲突；只补充缺少的项。',
                )
              : _text(
                  context,
                  'Credentials: $secretConflicts differing keys follow your per-item choices.',
                  '密钥：$secretConflicts 项有差异，按你的逐项选择处理。',
                ),
        if (restore.includeSecrets && archive.hasServerFiles)
          providerFileConflicts == 0
              ? _text(
                  context,
                  'Provider files: no conflicts; missing files and new provider IDs are added. Restart the in-app server afterwards.',
                  '供应商文件：没有冲突；会补上缺少的文件并合并新的供应商 ID，之后请重启内置服务器。',
                )
              : _text(
                  context,
                  'Provider files: $providerFileConflicts differing files follow your per-item choices; restart the in-app server afterwards.',
                  '供应商文件：$providerFileConflicts 个文件有差异，按你的逐项选择处理；之后请重启内置服务器。',
                ),
        if (restore.includeChats && archive.hasChats)
          _text(
            context,
            restore.destination == null
                ? 'No current project is selected; conversations will be kept as read-only copies.'
                : 'Conversations will be imported into ${restore.destination!.directory}; unsupported imports remain as read-only copies.',
            restore.destination == null
                ? '当前没有选中的项目，对话会作为只读副本保留。'
                : '对话将导入到 ${restore.destination!.directory}；不支持导入的对话会作为只读副本保留。',
          ),
        _text(
          context,
          'Restart the app afterwards so the restored settings are used.',
          '恢复后请重启 App，恢复的设置才会生效。',
        ),
      ],
    );
    if (confirmed) await restore.restore();
  }

  Future<void> _reviewConflicts(
    BuildContext context, {
    bool credentials = false,
    bool providerFiles = false,
  }) async {
    final keys = providerFiles
        ? restore.serverFileConflicts
        : credentials
        ? restore.secretConflicts
        : restore.settingConflicts;
    if (keys.isEmpty) return;
    bool? chosen(String key) => providerFiles
        ? restore.serverFileConflictChoices[key]
        : credentials
        ? restore.secretConflictChoices[key]
        : restore.settingConflictChoices[key];
    void choose(String key, bool useBackup) {
      if (providerFiles) {
        restore.chooseServerFileConflict(key, useBackup);
      } else if (credentials) {
        restore.chooseSecretConflict(key, useBackup);
      } else {
        restore.chooseSettingConflict(key, useBackup);
      }
    }

    final choices = <String, bool>{
      for (final key in keys) key: chosen(key) ?? false,
    };
    String choiceText(String key) {
      final useBackup = choices[key]!;
      if (!providerFiles) {
        return _text(
          context,
          useBackup ? 'Use the backup value' : 'Keep the value on this phone',
          useBackup ? '使用备份中的值' : '保留本机的值',
        );
      }
      if (restore.serverFileUsesProviderMerge(key)) {
        return _text(
          context,
          useBackup
              ? 'Use backup definitions for all conflicting provider IDs'
              : 'Keep local definitions for all conflicting provider IDs',
          useBackup ? '所有冲突供应商 ID 使用备份定义' : '所有冲突供应商 ID 保留本机定义',
        );
      }
      return _text(
        context,
        useBackup
            ? 'Replace the whole file with the backup'
            : 'Keep the whole file on this phone',
        useBackup ? '使用备份替换整个文件' : '保留本机的整个文件',
      );
    }

    String query = '';
    await showKitSheet<void>(
      context,
      title: providerFiles
          ? _text(context, 'Provider file conflicts', '供应商文件冲突')
          : credentials
          ? _text(context, 'Credential conflicts', '密钥冲突')
          : _text(context, 'Settings conflicts', '设置冲突'),
      subtitle: providerFiles
          ? _text(
              context,
              'Choose once per file. For mergeable configs, the choice applies to all conflicting provider IDs; new IDs are added and other local settings stay unchanged. Other files, including JSONC, use whole-file replacement. Contents are never shown.',
              '每个文件统一选择一次。可合并配置中的所有冲突供应商 ID 使用同一选择，新增 ID 自动合入，其他本机设置不变。JSONC 等其余文件按整文件替换处理，不显示文件内容。',
            )
          : _text(
              context,
              'Choose per item. Secret values are never shown.',
              '逐项选择；不会显示密钥内容。',
            ),
      height: KitSheetHeight.full,
      sheetKey: ValueKey(
        providerFiles
            ? 'backup-provider-file-conflicts'
            : credentials
            ? 'backup-secret-conflicts'
            : 'backup-setting-conflicts',
      ),
      body: (sheet) => StatefulBuilder(
        builder: (context, setSheetState) {
          final needle = query.trim().toLowerCase();
          final visible = keys
              .where(
                (key) => needle.isEmpty || key.toLowerCase().contains(needle),
              )
              .toList();
          return SizedBox(
            height: MediaQuery.sizeOf(sheet).height * 0.68,
            child: Column(
              children: [
                KitSearchField(
                  label: providerFiles
                      ? _text(context, 'Search files', '搜索文件')
                      : _text(context, 'Search conflicting keys', '搜索冲突项'),
                  resultCount: visible.length,
                  onChanged: (value) => setSheetState(() => query = value),
                ),
                Expanded(
                  child: ListView(
                    children: [
                      for (final key in visible)
                        KitSwitchRow(
                          key: ValueKey('backup-conflict-$key'),
                          title: key,
                          supporting: choiceText(key),
                          value: choices[key]!,
                          onChanged: (value) => setSheetState(() {
                            choices[key] = value;
                            choose(key, value);
                          }),
                        ),
                      if (visible.isEmpty)
                        KitSearchNoMatch(
                          query: query,
                          onClear: () => setSheetState(() => query = ''),
                        ),
                    ],
                  ),
                ),
                KitButton.primary(
                  label: _text(context, 'Done', '完成'),
                  onPressed: () => Navigator.of(sheet).pop(),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// "Taken 2026-11-23 10:30 · app 0.3.28+36 · 30 days", in the page's words.
  String _preview(BuildContext context, BackupArchive archive) {
    final when = archive.createdAt == null
        ? _text(context, 'Undated backup', '无日期备份')
        : _text(
            context,
            'Taken ${page._day(archive.createdAt)}',
            '备份于 ${page._day(archive.createdAt)}',
          );
    final app = archive.appVersion == null
        ? null
        : _text(
            context,
            'app ${archive.appVersion}',
            'App ${archive.appVersion}',
          );
    final window = archive.customStart != null && archive.customEnd != null
        ? _text(
            context,
            '${page._day(archive.customStart)} – ${page._day(archive.customEnd)}',
            '${page._day(archive.customStart)} – ${page._day(archive.customEnd)}',
          )
        : archive.days <= 0
        ? _text(context, 'all conversations', '全部对话')
        : _text(context, '${archive.days} days', '${archive.days} 天');
    return [when, ?app, window].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KitTokens.of(context);
    final archive = restore.archive;
    final busy = restore.busy;
    final status = page._restoreStatus(context);
    final failed =
        restore.phase == RestorePhase.failed ||
        restore.phase == RestorePhase.partial;
    final done = restore.phase == RestorePhase.done;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KitText(
          _text(
            context,
            'Choose a new-format backup. Settings and credentials are resolved per key; conversations return to the current project when supported.',
            '选择新版格式的备份。设置与密钥逐项处理冲突；服务端支持时，对话会恢复到当前项目。',
          ),
          role: KitTextRole.body,
        ),
        SizedBox(height: tokens.space3),
        KitButton.secondary(
          key: const ValueKey('backup-choose-file'),
          label: archive == null
              ? _text(context, 'Choose a backup file', '选择备份文件')
              : _text(context, 'Choose another file', '换一个文件'),
          onPressed: busy ? null : restore.choose,
          working: busy && archive == null,
        ),
        if (archive != null) ...[
          SizedBox(height: tokens.space3),
          KitText(
            _preview(context, archive),
            role: KitTextRole.body,
            tone: KitTextTone.secondary,
          ),
          SizedBox(height: tokens.space3),
          KitSwitchRow(
            key: const ValueKey('backup-restore-settings'),
            title: _text(
              context,
              'Settings (${archive.settings.length})',
              '设置（${archive.settings.length} 项）',
            ),
            supporting: _text(
              context,
              'Servers, appearance, language and everything else stored.',
              '服务器、外观、语言以及其它所有已存的设置。',
            ),
            value: restore.includeSettings && archive.hasSettings,
            onChanged: busy || !archive.hasSettings
                ? null
                : restore.setIncludeSettings,
            disabledReason: archive.hasSettings
                ? null
                : _text(context, 'Not in this archive', '此备份中没有'),
          ),
          KitSwitchRow(
            key: const ValueKey('backup-restore-secrets'),
            title: _text(
              context,
              'Credentials (${archive.secrets.length + archive.serverFiles.length})',
              '密钥与登录信息（${archive.secrets.length + archive.serverFiles.length} 个）',
            ),
            supporting: archive.hasServerFiles
                ? _text(
                    context,
                    'Bot token, saved passwords and ${archive.serverFiles.length} provider files from the in-app server, including custom providers.',
                    'Bot Token、已保存的密码，以及内置服务器的 ${archive.serverFiles.length} 个供应商文件（含自定义供应商）。',
                  )
                : _text(
                    context,
                    'Bot token, provider keys and saved server passwords.',
                    'Bot Token、供应商密钥和已保存的服务器密码。',
                  ),
            value:
                restore.includeSecrets &&
                (archive.hasSecrets || archive.hasServerFiles),
            onChanged: busy || !(archive.hasSecrets || archive.hasServerFiles)
                ? null
                : restore.setIncludeSecrets,
            disabledReason: archive.hasSecrets || archive.hasServerFiles
                ? null
                : _text(context, 'Not in this archive', '此备份中没有'),
          ),
          KitSwitchRow(
            key: const ValueKey('backup-restore-chats'),
            title: _text(
              context,
              'Conversations (${archive.chats.length})',
              '对话（${archive.chats.length} 个）',
            ),
            supporting: _text(
              context,
              '${archive.messages} messages · ${archive.chats.where((chat) => chat.importable).length} restorable sessions · ${archive.chats.length - archive.chats.where((chat) => chat.importable).length} read-only transcripts',
              '${archive.messages} 条消息 · ${archive.chats.where((chat) => chat.importable).length} 段可导入会话 · ${archive.chats.length - archive.chats.where((chat) => chat.importable).length} 段只读记录',
            ),
            value: restore.includeChats && archive.hasChats,
            onChanged: busy || !archive.hasChats
                ? null
                : restore.setIncludeChats,
            disabledReason: archive.hasChats
                ? null
                : _text(context, 'Not in this archive', '此备份中没有'),
          ),
          if (restore.includeSettings && restore.settingConflicts.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(top: tokens.space2),
              child: KitButton.secondary(
                key: const ValueKey('backup-review-setting-conflicts'),
                label: _text(
                  context,
                  'Review ${restore.settingConflicts.length} setting conflicts',
                  '处理 ${restore.settingConflicts.length} 项设置冲突',
                ),
                onPressed: busy ? null : () => _reviewConflicts(context),
              ),
            ),
          if (restore.includeSecrets && restore.secretConflicts.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(top: tokens.space2),
              child: KitButton.secondary(
                key: const ValueKey('backup-review-secret-conflicts'),
                label: _text(
                  context,
                  'Review ${restore.secretConflicts.length} credential conflicts',
                  '处理 ${restore.secretConflicts.length} 项密钥冲突',
                ),
                onPressed: busy
                    ? null
                    : () => _reviewConflicts(context, credentials: true),
              ),
            ),
          if (restore.includeSecrets && restore.serverFileConflicts.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(top: tokens.space2),
              child: KitButton.secondary(
                key: const ValueKey('backup-review-provider-conflicts'),
                label: _text(
                  context,
                  'Review ${restore.serverFileConflicts.length} provider file conflicts',
                  '处理 ${restore.serverFileConflicts.length} 个供应商文件冲突',
                ),
                onPressed: busy
                    ? null
                    : () => _reviewConflicts(context, providerFiles: true),
              ),
            ),
          if (restore.includeSettings && restore.settingsReadError != null)
            KitText(
              _text(
                context,
                'Current settings could not be read; turn off Settings or try again.',
                '无法读取本机设置；请关闭设置恢复或重试。',
              ),
              role: KitTextRole.caption,
              tone: KitTextTone.attention,
            ),
          if (restore.includeSecrets && restore.secretsReadError != null)
            KitText(
              _text(
                context,
                'Current credentials could not be read; turn off Credentials or unlock the device and choose the file again.',
                '无法读取本机密钥；请关闭密钥恢复，或解锁设备后重新选择文件。',
              ),
              role: KitTextRole.caption,
              tone: KitTextTone.attention,
            ),
          if (restore.includeSecrets && restore.serverFilesReadError != null)
            Padding(
              padding: EdgeInsets.only(top: tokens.space2),
              child: KitText(
                _text(
                  context,
                  'The provider files on this phone could not be compared. Provider files will be reported as failed instead of overwriting anything.',
                  '无法比较本机的供应商文件。恢复时会把供应商文件报告为失败，而不会覆盖任何文件。',
                ),
                role: KitTextRole.caption,
                tone: KitTextTone.attention,
              ),
            ),
          if (archive.damagedChats > 0)
            Padding(
              padding: EdgeInsets.only(top: tokens.space2),
              child: KitText(
                _text(
                  context,
                  '${archive.damagedChats} conversation files could not be read and are left out.',
                  '有 ${archive.damagedChats} 个对话文件读不出来，已跳过。',
                ),
                role: KitTextRole.caption,
                tone: KitTextTone.attention,
              ),
            ),
        ],
        if (status != null) ...[
          SizedBox(height: tokens.space3),
          KitNotice(
            message: status,
            tone: failed
                ? AppStatusTone.failure
                : done
                ? AppStatusTone.ok
                : AppStatusTone.neutral,
          ),
        ],
        if (done ||
            (restore.phase == RestorePhase.partial &&
                restore.restoredParts.isNotEmpty)) ...[
          SizedBox(height: tokens.space2),
          KitText(
            _text(
              context,
              'Restart the app so the restored settings and the Telegram relay are used.',
              '请重启 App，恢复的设置与电报转发才会生效。',
            ),
            role: KitTextRole.caption,
            tone: KitTextTone.attention,
          ),
        ],
        if (restore.serverFilesWritten > 0 &&
            (done || restore.phase == RestorePhase.partial)) ...[
          SizedBox(height: tokens.space2),
          KitText(
            _text(
              context,
              'Restart the in-app server so it reloads the restored provider configuration and keys.',
              '请重启内置服务器，让它重新加载恢复的供应商配置与密钥。',
            ),
            role: KitTextRole.caption,
            tone: KitTextTone.attention,
          ),
        ],
        if (restore.chatsReadOnly > 0 &&
            (done || restore.phase == RestorePhase.partial))
          KitText(
            _text(
              context,
              'Some conversations are read-only copies because the server could not import them into chat history.',
              '部分对话因服务端未能导入聊天历史，已作为只读副本保留。',
            ),
            role: KitTextRole.caption,
            tone: KitTextTone.attention,
          ),
        if (restore.inspecting) ...[
          SizedBox(height: tokens.space3),
          // Secondary: the page's one primary is Export. Restoring also
          // overwrites, so it asks first.
          KitButton.secondary(
            key: const ValueKey('backup-restore'),
            label: _text(context, 'Restore', '开始恢复'),
            onPressed: busy || !restore.canRestore
                ? null
                : () => _confirm(context),
          ),
        ],
        if (archive != null && !busy) ...[
          SizedBox(height: tokens.space2),
          KitButton.tertiary(
            key: const ValueKey('backup-forget'),
            label: _text(context, 'Forget this file', '忽略这个文件'),
            onPressed: restore.discard,
          ),
        ],
        if (restore.phase == RestorePhase.reading) ...[
          SizedBox(height: tokens.space2),
          KitButton.secondary(
            key: const ValueKey('backup-restore-cancel'),
            label: _text(context, 'Stop', '停止'),
            onPressed: restore.cancel,
          ),
        ],
      ],
    );
  }
}
