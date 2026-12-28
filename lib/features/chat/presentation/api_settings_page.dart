import 'package:flutter/foundation.dart' show listEquals, setEquals;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../decision/domain/decision.dart';
import '../../decision/presentation/decision_details.dart';
import '../../settings_controls.dart';
import '../application/chat_controller.dart';
import '../domain/chat_models.dart';
import '../domain/model_client.dart';
import '../domain/model_providers.dart';
import 'thinking_icon.dart';

part 'provider_editor.dart';
part 'provider_models.dart';
part 'provider_capabilities.dart';

extension ApiFormatDetails on ApiFormat {
  String get label => switch (this) {
    ApiFormat.chatCompletions => 'OpenAI Chat Completions',
    ApiFormat.responses => 'OpenAI Responses',
    ApiFormat.anthropic => 'Anthropic Messages',
    ApiFormat.gemini => 'Google Gemini',
  };

  String get defaultUrl => switch (this) {
    ApiFormat.chatCompletions ||
    ApiFormat.responses => 'https://api.openai.com/v1',
    ApiFormat.anthropic => 'https://api.anthropic.com/v1',
    ApiFormat.gemini => 'https://generativelanguage.googleapis.com/v1beta',
  };

  String get addressHint => switch (this) {
    ApiFormat.chatCompletions => '填写基础地址，或完整的 /chat/completions 地址。',
    ApiFormat.responses => '填写基础地址，或完整的 /responses 地址。',
    ApiFormat.anthropic => '填写基础地址，或完整的 /messages 地址。',
    ApiFormat.gemini => '填写包含 API 版本的基础地址，例如以 /v1beta 结尾。',
  };
}

class ApiSettingsPage extends StatefulWidget {
  const ApiSettingsPage({super.key, required this.chat});

  final ChatController chat;

  @override
  State<ApiSettingsPage> createState() => _ApiSettingsPageState();
}

class _ApiSettingsPageState extends State<ApiSettingsPage> {
  bool _saving = false;

  Future<void> _edit(
    ModelCatalog catalog, {
    ModelProvider? provider,
    ProviderPreset? preset,
  }) async {
    final chat = widget.chat;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _ProviderEditor(
          chat: chat,
          catalog: catalog,
          provider: provider,
          preset: preset,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _toggle(
    ModelCatalog catalog,
    ModelProvider provider,
    bool enabled,
  ) async {
    if (_saving) return;
    setState(() => _saving = true);
    final saved = await widget.chat.saveSettings(
      catalog.update(provider, provider.withEnabled(enabled)),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (!saved) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('未能更改供应商状态，请重试。')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final catalog = ModelCatalog(widget.chat.settings);
    final providers = catalog.providers;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(title: const Text('模型设置')),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                itemCount: providers.length + 1,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text('供应商', style: theme.textTheme.titleLarge),
                        const SizedBox(height: 6),
                        Text(
                          providers.isEmpty
                              ? '添加提供模型的服务，或通过离线测试体验对话。'
                              : '点击卡片编辑服务和模型。可分别配置对话、画图和决策模型。',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Card.outlined(
                          margin: const EdgeInsets.only(bottom: 14),
                          clipBehavior: Clip.antiAlias,
                          child: ListTile(
                            leading: Icon(
                              Icons.add_circle_outline_rounded,
                              color: theme.colorScheme.primary,
                            ),
                            title: const Text('添加供应商'),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: _saving ? null : () => _edit(catalog),
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: _saving
                              ? null
                              : () async {
                                  await addDrawingModel(context, widget.chat);
                                  if (mounted) setState(() {});
                                },
                          icon: const Icon(Icons.palette_outlined),
                          label: const Text('添加画图模型'),
                        ),
                        ExpansionTile(
                          key: ValueKey(providers.isEmpty),
                          initiallyExpanded: providers.isEmpty,
                          shape: const Border(),
                          collapsedShape: const Border(),
                          tilePadding: EdgeInsets.zero,
                          childrenPadding: const EdgeInsets.only(bottom: 16),
                          title: const Text('常用供应商'),
                          subtitle: const Text('选择后自动填写服务地址和协议'),
                          expandedCrossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                for (final preset in ProviderPreset.all)
                                  ActionChip(
                                    label: Text(preset.name),
                                    tooltip: preset.baseUrl,
                                    onPressed: _saving
                                        ? null
                                        : () => _edit(catalog, preset: preset),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ],
                    );
                  }
                  final provider = providers[index - 1];
                  final selected = catalog.current == provider;
                  final preview = selected
                      ? catalog.settings.model
                      : provider.models.keys.first;
                  return Card.filled(
                    clipBehavior: Clip.antiAlias,
                    margin: const EdgeInsets.only(bottom: 12),
                    color: selected
                        ? theme.colorScheme.secondaryContainer
                        : theme.colorScheme.surfaceContainerLow,
                    child: InkWell(
                      onTap: _saving
                          ? null
                          : () => _edit(catalog, provider: provider),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 12, 14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    provider.name,
                                    style: theme.textTheme.titleMedium,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Semantics(
                                  label: '启用${provider.name}',
                                  child: Switch.adaptive(
                                    value: provider.enabled,
                                    onChanged: _saving
                                        ? null
                                        : (v) => _toggle(catalog, provider, v),
                                  ),
                                ),
                              ],
                            ),
                            Text(
                              '${provider.format.label} · ${Uri.parse(provider.baseUrl).authority}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall,
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                if (selected) ...[
                                  Icon(
                                    Icons.check_circle_rounded,
                                    size: 18,
                                    color: theme.colorScheme.primary,
                                  ),
                                  const SizedBox(width: 6),
                                ],
                                Expanded(
                                  child: Text(
                                    preview,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (provider.decisionModels.contains(preview))
                                  Text('决策', style: theme.textTheme.labelMedium)
                                else if (provider.drawingModels.contains(
                                  preview,
                                ))
                                  Text('画图', style: theme.textTheme.labelMedium)
                                else
                                  _CapabilityIcons(provider.models[preview]!),
                                const SizedBox(width: 8),
                                Text(
                                  '${provider.models.length} 个模型',
                                  style: theme.textTheme.labelMedium,
                                ),
                                const Icon(
                                  Icons.chevron_right_rounded,
                                  size: 20,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CapabilityIcons extends StatelessWidget {
  const _CapabilityIcons(this.capabilities);

  final ModelCapabilities capabilities;

  @override
  Widget build(BuildContext context) {
    Widget icon(Widget icon, String label) => Tooltip(
      message: label,
      child: Padding(padding: const EdgeInsets.only(left: 4), child: icon),
    );
    return IconTheme.merge(
      data: IconThemeData(
        size: 16,
        color: Theme.of(context).colorScheme.primary,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (capabilities.vision)
            icon(const Icon(Icons.image_outlined), '支持视觉'),
          if (capabilities.reasoning)
            icon(
              ThinkingIcon(enabled: capabilities.thinkingEnabled),
              capabilities.thinkingEnabled ? '已启用思考' : '支持思考',
            ),
        ],
      ),
    );
  }
}

Future<void> addDecisionModel(BuildContext context, ChatController chat) =>
    _addModel(context, chat, ModelKind.decision);

Future<void> addDrawingModel(BuildContext context, ChatController chat) =>
    _addModel(context, chat, ModelKind.drawing);

Future<void> _addModel(
  BuildContext context,
  ChatController chat,
  ModelKind kind,
) async {
  final catalog = ModelCatalog(chat.settings);
  final drawing = kind == ModelKind.drawing;
  final providers = catalog.providers
      .where(
        (provider) => drawing
            ? ApiProfile.supportsDrawing(provider.format, provider.baseUrl)
            : ApiProfile.isOpenRouterEndpoint(provider.baseUrl),
      )
      .toList();
  final ModelProvider? provider;
  if (providers.length > 1 || drawing && providers.isNotEmpty) {
    final index = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(drawing ? '选择画图供应商' : '选择 OpenRouter 供应商'),
        children: [
          for (final (index, provider) in providers.indexed)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, index),
              child: Text('${provider.name} · ${provider.models.keys.first}'),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, -1),
            child: const Text('添加供应商'),
          ),
        ],
      ),
    );
    if (!context.mounted || index == null) return;
    provider = index < 0 ? null : providers[index];
  } else {
    provider = providers.firstOrNull;
  }
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => _ProviderEditor(
        chat: chat,
        catalog: catalog,
        provider: provider,
        preset: drawing ? null : ProviderPreset.openRouter,
        addKind: kind,
      ),
    ),
  );
}

Future<void> showModelPicker(BuildContext context, ChatController chat) async {
  if (chat.busy) return;
  void openSettings() {
    Navigator.of(context)
      ..pop()
      ..push(
        MaterialPageRoute<void>(builder: (_) => ApiSettingsPage(chat: chat)),
      );
  }

  final catalog = ModelCatalog(chat.settings);
  final enabled = catalog.providers
      .where((p) => p.enabled && p.chatModels.isNotEmpty)
      .toList();
  if (enabled.isEmpty) {
    await showDialog<void>(
      useRootNavigator: false,
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('暂无可用模型'),
        content: const Text('请先添加或启用一个供应商。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(onPressed: openSettings, child: const Text('前往模型设置')),
        ],
      ),
    );
    return;
  }
  var query = '';
  final search = enabled.expand((p) => p.chatModels).length > 8;
  final selection = await showDialog<ApiSettings>(
    useRootNavigator: false,
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) {
        final theme = Theme.of(context);
        final rows = <(ModelProvider, String?)>[];
        for (final provider in enabled) {
          final matches = provider.name.toLowerCase().contains(query)
              ? provider.chatModels
              : provider.chatModels.where(
                  (m) => m.toLowerCase().contains(query),
                );
          if (matches.isEmpty) continue;
          rows.add((provider, null));
          rows.addAll(matches.map((model) => (provider, model)));
        }
        return Dialog(
          insetPadding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480, maxHeight: 600),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  title: Text('选择模型', style: theme.textTheme.titleLarge),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: '前往模型设置',
                        onPressed: openSettings,
                        icon: const Icon(Icons.settings_outlined),
                      ),
                      const CloseButton(),
                    ],
                  ),
                ),
                if (search)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: TextField(
                      decoration: const InputDecoration(
                        hintText: '搜索供应商或模型',
                        prefixIcon: Icon(Icons.search_rounded),
                      ),
                      onChanged: (value) =>
                          update(() => query = value.trim().toLowerCase()),
                    ),
                  ),
                Flexible(
                  child: rows.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.all(24),
                          child: Text('没有匹配的模型'),
                        )
                      : ListView.builder(
                          shrinkWrap: true,
                          padding: const EdgeInsets.only(bottom: 12),
                          itemCount: rows.length,
                          itemBuilder: (context, index) {
                            final (provider, model) = rows[index];
                            if (model == null) {
                              return ListTile(
                                dense: true,
                                title: Text(
                                  provider.name,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    color: theme.colorScheme.primary,
                                  ),
                                ),
                                subtitle: Text(
                                  '${provider.format.label} · ${Uri.parse(provider.baseUrl).authority}',
                                ),
                              );
                            }
                            final active =
                                catalog.current == provider &&
                                catalog.settings.model == model;
                            return ListTile(
                              contentPadding: const EdgeInsetsDirectional.only(
                                start: 28,
                                end: 20,
                              ),
                              selected: active,
                              title: Text(model),
                              subtitle: _limitSubtitle(provider.models[model]!),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _CapabilityIcons(provider.models[model]!),
                                  if (active) const Icon(Icons.check_rounded),
                                ],
                              ),
                              onTap: () => Navigator.pop(
                                context,
                                active ? null : catalog.choose(provider, model),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
  if (selection == null || !context.mounted) return;
  final saved = await chat.saveSettings(selection);
  if (!saved && context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('未能切换模型，请重试。')));
  }
}
