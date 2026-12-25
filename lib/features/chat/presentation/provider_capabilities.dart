part of 'api_settings_page.dart';

String? _limitText(ModelCapabilities capabilities) {
  final limits = [
    if (capabilities.contextLength case final value?) '上下文 $value',
    if (capabilities.maxInputTokens case final value?) '输入 $value',
    if (capabilities.maxOutputTokens case final value?) '输出 $value',
  ];
  return limits.isEmpty ? null : limits.join(' · ');
}

Text? _limitSubtitle(ModelCapabilities capabilities) {
  final limits = _limitText(capabilities);
  return limits == null ? null : Text(limits);
}

Future<ModelCapabilities?> _editLimits(
  BuildContext context,
  ModelCapabilities model,
) {
  final form = GlobalKey<FormState>();
  final values = [
    model.contextLength,
    model.maxInputTokens,
    model.maxOutputTokens,
  ];
  const labels = ['上下文窗口', '输入上限', '输出上限'];
  return showDialog<ModelCapabilities>(
    context: context,
    useRootNavigator: false,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: const Text('上下文与输出限制'),
      content: SizedBox(
        width: 360,
        child: Form(
          key: form,
          child: Column(
            children: [
              const Text('单位为 token。接近上限时会压缩发送给模型的历史，原对话保持完整。不确定的项目可留空。'),
              for (var i = 0; i < labels.length; i++) ...[
                const SizedBox(height: 18),
                TextFormField(
                  initialValue: values[i]?.toString(),
                  keyboardType: TextInputType.number,
                  textInputAction: i == labels.length - 1
                      ? TextInputAction.done
                      : TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: labels[i],
                    errorMaxLines: 2,
                  ),
                  onChanged: (text) =>
                      values[i] = int.tryParse(text, radix: 10),
                  validator: (text) {
                    if (text == null || text.isEmpty) return null;
                    final value = ModelCapabilities.tokenLimit(values[i]);
                    if (value == null) return '请输入 1 到 100000000 之间的整数。';
                    if (i != 0 &&
                        values.first != null &&
                        value > values.first!) {
                      return '不能超过上下文窗口。';
                    }
                    return null;
                  },
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            if (!form.currentState!.validate()) return;
            Navigator.pop(
              context,
              model.copyWith(
                replaceLimits: true,
                contextLength: values[0],
                maxInputTokens: values[1],
                maxOutputTokens: values[2],
              ),
            );
          },
          child: const Text('应用'),
        ),
      ],
    ),
  );
}

Future<ProviderPreset?> _chooseCatalog(BuildContext context) =>
    showDialog<ProviderPreset>(
      context: context,
      useRootNavigator: false,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('选择参考目录'),
        content: SizedBox(
          width: 400,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '从 models.dev 下载公开目录，不上传密钥或模型名称。自定义服务的能力和限制可能不同，请核对后应用。',
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final provider in ProviderPreset.all)
                    ActionChip(
                      label: Text(provider.name),
                      onPressed: () => Navigator.pop(context, provider),
                    ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
        ],
      ),
    );

class _CapabilityPreview extends StatefulWidget {
  const _CapabilityPreview({
    required this.provider,
    required this.models,
    required this.load,
  });

  final ProviderPreset provider;
  final Map<String, ModelCapabilities> models;
  final ModelCapabilityLoader load;

  @override
  State<_CapabilityPreview> createState() => _CapabilityPreviewState();
}

class _CapabilityPreviewState extends State<_CapabilityPreview> {
  final _request = ChatCancellation();
  final _selected = <String>{};
  final _updates = <String, ModelCapabilities>{};
  final _changes = <String, String>{};
  String? _notice;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    try {
      final data = await widget.load(widget.provider.id, _request);
      if (!mounted) return;
      var matches = 0;
      for (final MapEntry(key: id, value: current) in widget.models.entries) {
        final metadata = data[id];
        if (metadata == null) continue;
        matches++;
        final next = current.supplement(metadata);
        final changes = [
          if (next.vision != current.vision) '视觉',
          if (next.reasoning != current.reasoning) '思考',
          if (next.tools != current.tools) '工具调用',
          if (next.contextLength != current.contextLength)
            '上下文 ${next.contextLength}',
          if (next.maxInputTokens != current.maxInputTokens)
            '输入 ${next.maxInputTokens}',
          if (next.maxOutputTokens != current.maxOutputTokens)
            '输出 ${next.maxOutputTokens}',
        ];
        if (changes.isEmpty) continue;
        _selected.add(id);
        _updates[id] = next;
        _changes[id] = changes.join(' · ');
      }
      setState(
        () => _notice = matches == 0
            ? '没有匹配的模型。请确认供应商和模型 ID，或手动设置能力。'
            : _updates.isEmpty
            ? '已匹配 $matches 个模型，没有需要补充的能力。'
            : '匹配 $matches 个模型。仅补充下列项目，保留已有上限和思考开关。',
      );
    } on RequestStopped {
      return;
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _notice = error is ChatException
            ? error.message
            : '获取模型能力失败，可手动设置。',
      );
    }
  }

  @override
  void dispose() {
    _request.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ids = _updates.keys.toList();
    final theme = Theme.of(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(12),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500, maxHeight: 580),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text('补全模型能力', style: theme.textTheme.titleMedium),
              subtitle: Text('models.dev · ${widget.provider.name}'),
              trailing: const CloseButton(),
            ),
            Flexible(
              child: _notice == null
                  ? const Padding(
                      padding: EdgeInsets.all(28),
                      child: CircularProgressIndicator(
                        semanticsLabel: '正在获取模型能力',
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      itemCount: ids.length + 1,
                      itemBuilder: (context, index) {
                        if (index == 0) {
                          return Padding(
                            padding: const EdgeInsets.fromLTRB(18, 4, 18, 16),
                            child: Text(_notice!),
                          );
                        }
                        final id = ids[index - 1];
                        return CheckboxListTile(
                          title: Text(id),
                          subtitle: Text(_changes[id]!),
                          value: _selected.contains(id),
                          onChanged: (value) => setState(() {
                            if (value == true) {
                              _selected.add(id);
                            } else {
                              _selected.remove(id);
                            }
                          }),
                        );
                      },
                    ),
            ),
            if (ids.isNotEmpty)
              Padding(
                padding: const EdgeInsets.all(12),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _selected.isEmpty
                        ? null
                        : () => Navigator.pop(
                            context,
                            <String, ModelCapabilities>{
                              for (final id in _selected) id: _updates[id]!,
                            },
                          ),
                    child: Text('应用所选（${_selected.length}）'),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
