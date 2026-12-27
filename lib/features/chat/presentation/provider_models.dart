part of 'api_settings_page.dart';

// The draft changes only after confirmation. Dismissing the dialog cancels I/O.
class _ModelChooser extends StatefulWidget {
  const _ModelChooser({
    required this.load,
    required this.existing,
    this.decisions = false,
  });
  final DecisionModelListLoader load;
  final Set<String> existing;
  final bool decisions;

  @override
  State<_ModelChooser> createState() => _ModelChooserState();
}

class _ModelChooserState extends State<_ModelChooser> {
  final _request = ChatCancellation();
  final _selected = <String>{};
  final _search = TextEditingController();
  String get _query => _search.text.trim().toLowerCase();
  Map<String, ModelCapabilities>? _results;
  String? _error;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    try {
      final results = await widget.load(_request);
      if (mounted) setState(() => _results = results);
    } on RequestStopped {
      return;
    } catch (e) {
      if (!mounted) return;
      setState(
        () =>
            _error = e is ChatException ? e.message : '无法获取模型列表，请检查服务地址或手动添加。',
      );
    }
  }

  @override
  void dispose() {
    _search.dispose();
    _request.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final results = _results;
    final theme = Theme.of(context);
    void addSelected() => Navigator.pop(context, <String, ModelCapabilities>{
      for (final id in results!.keys)
        if (_selected.contains(id)) id: results[id]!,
    });
    return UnsavedChangesScope(
      dirty: _selected.isNotEmpty,
      title: '添加所选模型？',
      message: '已选择 ${_selected.length} 个模型。添加后还需保存供应商设置。',
      confirmLabel: '添加所选',
      onSave: addSelected,
      child: _dialog(theme, results, addSelected),
    );
  }

  Widget _dialog(
    ThemeData theme,
    Map<String, ModelCapabilities>? results,
    VoidCallback addSelected,
  ) {
    return Dialog(
      insetPadding: const EdgeInsets.all(12),
      child: SizedBox(
        width: 500,
        height: results == null || results.isEmpty ? 220 : 580,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 8, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.decisions ? 'OpenRouter 决策模型目录' : '选择要添加的模型',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  const CloseButton(),
                ],
              ),
            ),
            if (results == null || results.isEmpty)
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: _error == null && results == null
                        ? const CircularProgressIndicator(
                            semanticsLabel: '正在获取模型列表',
                          )
                        : Text(_error ?? '服务未返回可用模型，你可以手动输入模型 ID。'),
                  ),
                ),
              )
            else ...[
              Expanded(child: _list(results)),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.all(12),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _selected.isEmpty ? null : addSelected,
                    child: Text('添加所选（${_selected.length}）'),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _list(Map<String, ModelCapabilities> results) {
    final matches = results.keys
        .where((id) => id.toLowerCase().contains(_query))
        .toList();
    final available = matches
        .where((id) => !widget.existing.contains(id))
        .toList();
    final all = available.isNotEmpty && available.every(_selected.contains);
    return ListView.builder(
      primary: false,
      itemCount: matches.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Column(
              children: [
                TextField(
                  controller: _search,
                  decoration: const InputDecoration(
                    hintText: '搜索模型 ID',
                    prefixIcon: Icon(Icons.search_rounded),
                  ),
                  onChanged: (value) => setState(() {}),
                ),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        matches.isEmpty ? '没有匹配的模型' : '共 ${matches.length} 个模型',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    TextButton(
                      onPressed: available.isEmpty
                          ? null
                          : () => setState(() {
                              if (all) {
                                _selected.removeAll(available);
                              } else {
                                _selected.addAll(available);
                              }
                            }),
                      child: Text(all ? '取消全选' : '全选当前结果'),
                    ),
                  ],
                ),
              ],
            ),
          );
        }
        final id = matches[index - 1];
        final exists = widget.existing.contains(id);
        final capabilities = results[id]!;
        return CheckboxListTile(
          key: ValueKey(id),
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(id),
          subtitle: exists
              ? const Text('已添加')
              : widget.decisions
              ? Text(switch (capabilities.decisionImageInput) {
                  true => '支持图片输入',
                  false => '不支持图片输入',
                  null => '目录未注明图片支持',
                })
              : _limitSubtitle(capabilities),
          secondary: widget.decisions ? null : _CapabilityIcons(capabilities),
          value: exists || _selected.contains(id),
          onChanged: exists
              ? null
              : (value) => setState(() {
                  if (value == true) {
                    _selected.add(id);
                  } else {
                    _selected.remove(id);
                  }
                }),
        );
      },
    );
  }
}
