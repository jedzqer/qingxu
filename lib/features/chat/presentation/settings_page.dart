// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../../app/updates.dart';
import '../../settings_controls.dart';
import '../../sync/sync_settings_page.dart';
import '../application/chat_controller.dart';
import '../domain/chat_models.dart';
import 'accent_palette.dart';
import 'api_settings_page.dart';
import 'import_history_dialog.dart';
import 'reply_browser.dart';
import 'search_settings.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.chat, this.pickBackup});
  final ChatController chat;
  final BackupPicker? pickBackup;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _saving = false;
  ChatPreferences get _prefs => widget.chat.settings.preferences;
  void _showAbout() {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: const Text('轻叙 · Qingxu'),
        content: const Text(
          '轻叙是一款面向 Android 和 Windows 的开源 AI 对话客户端。你可以在同一段对话中切换模型、查阅资料来源，也可以从任意一条消息分出新的对话。\n\n对话默认保存在本机。开启 WebDAV 云同步后，你可以在手机和电脑之间接着聊。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('关闭'),
          ),
          FilledButton.icon(
            icon: const Icon(Icons.open_in_new_rounded),
            label: const Text('在 GitHub 查看'),
            onPressed: () {
              Navigator.pop(dialogContext);
              openReplyLink(
                context,
                'https://github.com/jedzqer/qingxu',
                inApp: false,
              );
            },
          ),
        ],
      ),
    );
  }

  Future<void> _save(ChatPreferences next) =>
      _saveSettings(widget.chat.settings.copyWith(preferences: next));

  Future<void> _saveSettings(ApiSettings settings) async {
    if (_saving) return;
    setState(() => _saving = true);
    final ok = await widget.chat.saveSettings(settings);
    if (!mounted) return;
    setState(() => _saving = false);
    if (!ok) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('未能保存偏好，已保留原设置。')));
    }
  }

  Future<void> _chooseAuxiliaryModel({required bool drawing}) async {
    final settings = widget.chat.settings;
    final selected = drawing ? settings.drawingProfile : settings.titleProfile;
    final result = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(drawing ? '对话画图工具' : '自动命名标题模型'),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
            child: Text(
              drawing
                  ? '选择模型后，对话模型可自动将画图提示词发送给该服务，可能产生额外费用。'
                  : '首轮回复成功后，将首条问题的文字发送给所选模型生成标题，可能产生额外费用。不发送附件和回复。',
            ),
          ),
          ListTile(
            title: Text(drawing ? '关闭画图工具' : '直接使用用户问题'),
            trailing: selected == null ? const Icon(Icons.check) : null,
            onTap: () => Navigator.pop(context, -1),
          ),
          for (final (index, profile) in settings.profiles.indexed)
            if (drawing ? profile.canDraw : profile.canName)
              ListTile(
                title: Text(profile.model),
                subtitle: Text(
                  '${profile.name} · ${Uri.parse(profile.baseUrl).host}',
                ),
                trailing: profile == selected ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(context, index),
              ),
          if (drawing)
            ListTile(
              leading: const Icon(Icons.add_rounded),
              title: const Text('添加画图模型'),
              onTap: () => Navigator.pop(context, -2),
            )
          else
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 12, 24, 8),
              child: Text('可在「模型设置」中添加并启用聊天模型。'),
            ),
        ],
      ),
    );
    if (!mounted || result == null || widget.chat.settings != settings) return;
    if (result == -2) {
      await addDrawingModel(context, widget.chat);
      if (!mounted) return;
      setState(() {});
      if (widget.chat.settings != settings &&
          widget.chat.settings.hasDrawingModels) {
        await _chooseAuxiliaryModel(drawing: true);
      }
      return;
    }
    await _saveSettings(
      settings.copyWith(
        profiles: List.unmodifiable([
          for (final (index, p) in settings.profiles.indexed)
            drawing
                ? p.copyWith(drawingTool: index == result)
                : p.copyWith(titleModel: index == result),
        ]),
      ),
    );
  }

  Future<void> _reset() async {
    final confirmed = await showDialog<bool>(
      useRootNavigator: false,
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('恢复默认偏好？'),
        content: const Text('重置外观、聊天和回复偏好，包括人设提示词。模型、搜索工具和本地对话会保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('恢复默认'),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) await _save(const ChatPreferences());
  }

  Future<void> _openModel() async {
    final chat = widget.chat;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => ApiSettingsPage(chat: chat)),
    );
    if (mounted) setState(() {});
  }

  Future<void> _editPrompt() async {
    await showDialog<void>(
      useRootNavigator: false,
      context: context,
      builder: (_) => _PromptDialog(chat: widget.chat),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openImport() async {
    await showImportHistoryDialog(context, widget.chat, widget.pickBackup!);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settings = widget.chat.settings;
    final scheme = theme.colorScheme;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(title: const Text('设置')),
        body: SafeArea(
          child: IgnorePointer(
            ignoring: _saving,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: Column(
                    children: [
                      _card(
                        ListTile(
                          leading: const Icon(Icons.hub_outlined),
                          title: const Text('模型设置'),
                          subtitle: Text(
                            settings.isConfigured
                                ? settings.model
                                : '管理供应商和可用模型',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: _openModel,
                        ),
                        color: scheme.secondaryContainer,
                      ),
                      SearchSettingsCard(chat: widget.chat),
                      _card(
                        ListTile(
                          leading: const Icon(Icons.palette_outlined),
                          title: const Text('对话画图工具'),
                          subtitle: Text(
                            settings.drawingProfile?.model ?? '已关闭，选择画图模型后启用',
                          ),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => _chooseAuxiliaryModel(drawing: true),
                        ),
                      ),
                      if (widget.chat.sync case final sync?)
                        _card(
                          ListenableBuilder(
                            listenable: sync,
                            builder: (context, _) => ListTile(
                              leading: Icon(
                                Icons.cloud_outlined,
                                color: scheme.primary,
                              ),
                              title: const Text('WebDAV 同步'),
                              subtitle: Text(
                                sync.config.enabled
                                    ? sync.status
                                    : '在多台设备间同步对话',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: const Icon(Icons.chevron_right_rounded),
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => SyncSettingsPage(sync: sync),
                                ),
                              ),
                            ),
                          ),
                        ),
                      _appearance(),
                      _chat(),
                      _reply(),
                      _card(
                        ListTile(
                          leading: Icon(
                            Icons.folder_outlined,
                            color: scheme.primary,
                          ),
                          title: const Text('导入对话历史'),
                          subtitle: Text(
                            widget.pickBackup == null
                                ? '请在轻叙客户端中导入'
                                : '从 RikkaHub 的 ZIP 备份导入',
                          ),
                          trailing: const Icon(Icons.file_download_outlined),
                          enabled: widget.pickBackup != null,
                          onTap: widget.pickBackup == null ? null : _openImport,
                        ),
                      ),
                      _card(const UpdateSettings()),
                      _card(
                        ListTile(
                          leading: Icon(
                            Icons.info_outline_rounded,
                            color: scheme.primary,
                          ),
                          title: const Text('关于'),
                          subtitle: const Text('项目介绍与 GitHub 仓库'),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: _showAbout,
                        ),
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.restore_rounded),
                        label: const Text('恢复默认偏好'),
                        onPressed: _reset,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _card(Widget child, {Color? color}) => Card.filled(
    margin: const EdgeInsets.only(bottom: 12),
    color: color ?? Theme.of(context).colorScheme.surfaceContainerLow,
    clipBehavior: Clip.antiAlias,
    child: child,
  );

  Widget _section(
    IconData icon,
    String title,
    String description,
    List<Widget> children,
  ) {
    return _card(
      ExpansionTile(
        leading: Icon(icon, color: Theme.of(context).colorScheme.primary),
        title: Text(title),
        subtitle: Text(description),
        shape: const Border(),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        expansionAnimationStyle: MediaQuery.disableAnimationsOf(context)
            ? AnimationStyle.noAnimation
            : null,
        children: [
          const Divider(height: 1, indent: 16, endIndent: 16),
          ...children,
        ],
      ),
    );
  }

  Widget _appearance() {
    final scheme = Theme.of(context).colorScheme;
    final prefs = _prefs;
    return _section(Icons.palette_outlined, '外观设置', '主题、字号与动画', [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              children: [
                for (final mode in AppTheme.values)
                  ChoiceChip(
                    showCheckmark: false,
                    label: Text(switch (mode) {
                      AppTheme.system => '跟随系统',
                      AppTheme.light => '浅色',
                      AppTheme.dark => '深色',
                    }),
                    selected: prefs.theme == mode,
                    onSelected: (selected) {
                      if (selected) _save(prefs.copyWith(theme: mode));
                    },
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text('主题色 · ${prefs.accent.label}'),
            const SizedBox(height: 4),
            Wrap(
              spacing: 2,
              children: [
                for (final accent in AppAccent.values)
                  Semantics(
                    selected: prefs.accent == accent,
                    child: IconButton(
                      tooltip: accent.label,
                      onPressed: () => _save(prefs.copyWith(accent: accent)),
                      icon: CircleAvatar(
                        radius: 16,
                        backgroundColor: accent.color,
                        child: prefs.accent == accent
                            ? const Icon(
                                Icons.check_rounded,
                                color: Colors.white,
                                size: 20,
                              )
                            : null,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
      _PreferenceSlider(
        title: '聊天字号',
        value: prefs.textScale,
        min: .85,
        max: 1.3,
        divisions: 9,
        format: (v) => '${(v * 100).round()}%',
        onCommit: (v) => _save(prefs.copyWith(textScale: v)),
        preview: (v) => Align(
          alignment: Alignment.centerRight,
          child: Container(
            decoration: BoxDecoration(
              color: prefs.showBubbles ? scheme.secondaryContainer : null,
              borderRadius: BorderRadius.circular(20),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Text(
              '今天想聊点什么？',
              style: TextStyle(fontSize: 16 * v, height: 1.55),
            ),
          ),
        ),
      ),
      SwitchListTile(
        title: const Text('消息气泡'),
        subtitle: const Text('给我发送的消息添加背景'),
        value: prefs.showBubbles,
        onChanged: (v) => _save(prefs.copyWith(showBubbles: v)),
      ),
      SwitchListTile(
        title: const Text('减少动画'),
        subtitle: const Text('关闭逐字动效和聊天内容切换动画'),
        value: prefs.reduceMotion,
        onChanged: (v) => _save(prefs.copyWith(reduceMotion: v)),
      ),
    ]);
  }

  String _intervalLabel(int minutes) => switch (minutes) {
    0 => '每条消息',
    60 => '1 小时',
    120 => '2 小时',
    _ => '$minutes 分钟',
  };

  Future<void> _editInterval() async {
    final selected = await showDialog<int>(
      context: context,
      useRootNavigator: false,
      builder: (context) => SimpleDialog(
        title: const Text('发送间隔'),
        children: [
          for (final minutes in [0, 5, 15, 30, 60, 120])
            ListTile(
              title: Text(_intervalLabel(minutes)),
              trailing: minutes == _prefs.timeIntervalMinutes
                  ? const Icon(Icons.check)
                  : null,
              onTap: () => Navigator.pop(context, minutes),
            ),
          ListTile(
            title: const Text('自定义'),
            onTap: () => Navigator.pop(context, -1),
          ),
        ],
      ),
    );
    if (!mounted || selected == null) return;
    var minutes = selected;
    if (selected == -1) {
      final field = GlobalKey<FormFieldState<String>>();
      final initial = _prefs.timeIntervalMinutes == 0
          ? ''
          : _prefs.timeIntervalMinutes.toString();
      var draft = initial;
      void save(BuildContext context) {
        if (field.currentState!.validate()) {
          Navigator.pop(context, int.parse(draft));
        }
      }

      final custom = await showDialog<int>(
        context: context,
        useRootNavigator: false,
        builder: (context) => StatefulBuilder(
          builder: (context, update) => UnsavedChangesScope(
            dirty: draft != initial,
            autofocus: false,
            title: '保存发送间隔？',
            onSave: () => save(context),
            child: AlertDialog(
              scrollable: true,
              title: const Text('自定义发送间隔'),
              content: TextFormField(
                key: field,
                initialValue: initial,
                autofocus: true,
                keyboardType: TextInputType.number,
                onChanged: (value) => update(() => draft = value.trim()),
                decoration: const InputDecoration(
                  labelText: '分钟',
                  hintText: '1–1440',
                ),
                validator: (value) {
                  final n = int.tryParse(value ?? '', radix: 10);
                  return n != null && n >= 1 && n <= 1440
                      ? null
                      : '请输入 1 到 1440 的整数';
                },
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.maybePop(context),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () => save(context),
                  child: const Text('确定'),
                ),
              ],
            ),
          ),
        ),
      );
      if (!mounted || custom == null) return;
      minutes = custom;
    }
    await _save(_prefs.copyWith(timeIntervalMinutes: minutes));
  }

  Widget _chat() {
    final prefs = _prefs;
    return _section(Icons.chat_bubble_outline_rounded, '对话设置', '发送方式、链接与时间感知', [
      ListTile(
        title: const Text('自动命名标题模型'),
        subtitle: Text(switch (widget.chat.settings.titleProfile) {
          final profile? => '${profile.name} · ${profile.model}',
          null => '直接使用用户问题',
        }),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _chooseAuxiliaryModel(drawing: false),
      ),
      SwitchListTile(
        title: const Text('Enter 发送'),
        subtitle: Text(
          prefs.enterToSend
              ? '实体键盘用 Shift + Enter 换行'
              : '实体键盘用 Ctrl + Enter 发送',
        ),
        value: prefs.enterToSend,
        onChanged: (v) => _save(prefs.copyWith(enterToSend: v)),
      ),
      SwitchListTile(
        title: const Text('使用内置浏览器'),
        subtitle: Text(
          prefs.useInAppBrowser ? '在轻叙内打开回复链接和搜索来源' : '用系统默认浏览器打开回复链接和搜索来源',
        ),
        value: prefs.useInAppBrowser,
        onChanged: (v) => _save(prefs.copyWith(useInAppBrowser: v)),
      ),
      SwitchListTile(
        title: const Text('时间感知'),
        subtitle: const Text('向模型附加本地日期、时间和时区。关闭后不再标记新消息，历史标记保留。'),
        value: prefs.timeAwareness,
        onChanged: (v) => _save(prefs.copyWith(timeAwareness: v)),
      ),
      if (prefs.timeAwareness)
        ListTile(
          title: const Text('发送间隔'),
          subtitle: Text(_intervalLabel(prefs.timeIntervalMinutes)),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: _editInterval,
        ),
    ]);
  }

  Widget _reply() {
    final prefs = _prefs;
    return _section(Icons.auto_awesome_outlined, '回复设置', '人设提示词、上下文与温度', [
      ListTile(
        title: const Text('人设提示词'),
        subtitle: Text(
          prefs.customPrompt.trim().isEmpty
              ? ChatPreferences.defaultPersona
              : '已自定义，适用于所有对话',
        ),
        trailing: const Icon(Icons.edit_outlined),
        onTap: _editPrompt,
      ),
      const Divider(height: 1, indent: 16, endIndent: 16),
      SwitchListTile(
        title: const Text('HTML 卡片渲染'),
        subtitle: const Text('在回复中直接显示 HTML 卡片，可引用本会话的搜索配图。'),
        value: prefs.renderHtmlCards,
        onChanged: (v) => _save(prefs.copyWith(renderHtmlCards: v)),
      ),
      _PreferenceSlider(
        title: '上下文轮数',
        value: prefs.contextTurns.toDouble(),
        min: 0,
        max: 50,
        divisions: 50,
        format: (v) => v == 0 ? '全部' : '最近 ${v.round()} 轮',
        onCommit: (v) => _save(prefs.copyWith(contextTurns: v.round())),
        preview: (_) => Text(
          '含本次提问。续聊会重发范围内可用的附件和搜索资料。接近模型上限时会节选或省略早期内容，本机保留完整记录。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
      const Divider(height: 1, indent: 16, endIndent: 16),
      SwitchListTile(
        title: const Text('自定义温度'),
        subtitle: Text(
          prefs.temperature == null ? '使用模型默认值' : '数值越高，回答越多样。部分模型不支持。',
        ),
        value: prefs.temperature != null,
        onChanged: (v) => _save(
          prefs.copyWith(temperature: v ? .7 : null, resetTemperature: !v),
        ),
      ),
      if (prefs.temperature case final value?)
        _PreferenceSlider(
          title: '温度',
          value: value,
          min: 0,
          max: 2,
          divisions: 20,
          format: (v) => v.toStringAsFixed(1),
          onCommit: (v) => _save(prefs.copyWith(temperature: v)),
        ),
    ]);
  }
}

// Keep drag feedback local. Only the final value is written to secure storage.
class _PreferenceSlider extends StatefulWidget {
  const _PreferenceSlider({
    required this.title,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.format,
    required this.onCommit,
    this.preview,
  });
  final String title;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final String Function(double) format;
  final Future<void> Function(double) onCommit;
  final Widget Function(double)? preview;

  @override
  State<_PreferenceSlider> createState() => _PreferenceSliderState();
}

class _PreferenceSliderState extends State<_PreferenceSlider> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final value = _drag ?? widget.value;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(widget.title)),
              Text(
                widget.format(value),
                style: TextStyle(color: Theme.of(context).colorScheme.primary),
              ),
            ],
          ),
          Slider(
            value: value,
            min: widget.min,
            max: widget.max,
            divisions: widget.divisions,
            label: widget.format(value),
            semanticFormatterCallback: widget.format,
            onChanged: (v) => setState(() => _drag = v),
            onChangeEnd: (v) async {
              await widget.onCommit((v * 100).round() / 100);
              if (mounted) setState(() => _drag = null);
            },
          ),
          if (widget.preview != null) widget.preview!(value),
        ],
      ),
    );
  }
}

class _PromptDialog extends StatefulWidget {
  const _PromptDialog({required this.chat});
  final ChatController chat;

  @override
  State<_PromptDialog> createState() => _PromptDialogState();
}

class _PromptDialogState extends State<_PromptDialog> {
  late String _draft = widget.chat.settings.preferences.customPrompt;
  bool _saving = false;
  bool _failed = false;

  Future<void> _save() async {
    setState(() => _saving = true);
    final settings = widget.chat.settings;
    final ok = await widget.chat.saveSettings(
      settings.copyWith(
        preferences: settings.preferences.copyWith(customPrompt: _draft.trim()),
      ),
    );
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      setState(() {
        _failed = true;
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return UnsavedChangesScope(
      dirty: _draft.trim() != widget.chat.settings.preferences.customPrompt,
      autofocus: false,
      saving: _saving,
      title: '保存人设提示词？',
      onSave: _save,
      child: AlertDialog(
        title: const Text('人设提示词'),
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                '自定义助手的身份、语气或回答方式。留空使用默认人设。\n\n人设位于系统提示词开头，后面是排版和已启用的工具说明。每次请求都会发给所选模型服务，请勿填写敏感信息。',
              ),
              const SizedBox(height: 16),
              TextFormField(
                autofocus: true,
                enabled: !_saving,
                initialValue: _draft,
                onChanged: (v) => setState(() => _draft = v),
                minLines: 3,
                maxLines: 6,
                maxLength: ChatPreferences.maxPromptLength,
                decoration: InputDecoration(
                  hintText: ChatPreferences.defaultPersona,
                  hintMaxLines: 3,
                  errorText: _failed ? '未能保存，请重试。' : null,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.maybePop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }
}
