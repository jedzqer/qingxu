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
    barrierDismissible: false,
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

class _CapabilityDownload extends StatefulWidget {
  const _CapabilityDownload(this.load);
  final ModelCapabilityLoader load;

  @override
  State<_CapabilityDownload> createState() => _CapabilityDownloadState();
}

class _CapabilityDownloadState extends State<_CapabilityDownload> {
  final _request = ChatCancellation();
  String? _error;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    try {
      final catalog = await widget.load(_request);
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context, catalog);
      }
    } catch (error) {
      if (!mounted) return;
      setState(
        () =>
            _error = error is ChatException ? error.message : '获取模型能力失败，可手动设置。',
      );
    }
  }

  @override
  void dispose() {
    _request.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    content: _error == null
        ? const Row(
            children: [
              CircularProgressIndicator(),
              SizedBox(width: 20),
              Expanded(child: Text('正在获取模型能力…')),
            ],
          )
        : Text(_error!),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_error == null ? '取消' : '关闭'),
      ),
    ],
  );
}
