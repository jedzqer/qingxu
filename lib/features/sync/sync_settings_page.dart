// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../settings_controls.dart';
import 'sync_config.dart';
import 'sync_controller.dart';

class SyncSettingsPage extends StatefulWidget {
  const SyncSettingsPage({super.key, required this.sync});
  final SyncController sync;

  @override
  State<SyncSettingsPage> createState() => _SyncSettingsPageState();
}

class _SyncSettingsPageState extends State<SyncSettingsPage> {
  SyncController get _sync => widget.sync;
  SyncConfig get _saved => _sync.config;

  late final _url = TextEditingController(text: _saved.url);
  late final _directory = TextEditingController(text: _saved.directory);
  late final _username = TextEditingController(text: _saved.username);
  late final _secret = TextEditingController(text: _saved.secret);
  late final _key = TextEditingController(text: _saved.encryptionKey);
  late bool _encrypted = _saved.encryptionKey.isNotEmpty;
  bool _hideKey = true;
  late bool _enabled = _saved.enabled;
  late bool _autoPull = _saved.autoPull;
  late bool _pullOnResume = _saved.pullOnResume;
  late bool _autoPush = _saved.autoPush;
  late bool _images = _saved.images;
  late bool _files = _saved.files;
  late bool _wifiOnly = _saved.wifiOnly;
  bool _hidden = true;
  bool _clearedSecret = false;

  @override
  void dispose() {
    _url.dispose();
    _directory.dispose();
    _username.dispose();
    _secret.dispose();
    _key.dispose();
    super.dispose();
  }

  SyncConfig get _draft => SyncConfig(
    enabled: _enabled,
    url: _enabled ? _url.text.trim() : _saved.url,
    directory: _enabled ? _directory.text.trim() : _saved.directory,
    username: _enabled ? _username.text.trim() : _saved.username,
    secret: _enabled ? _secret.text : _saved.secret,
    encryptionKey: !_enabled
        ? _saved.encryptionKey
        : _encrypted
        ? _key.text.trim()
        : '',
    autoPull: _autoPull,
    pullOnResume: _pullOnResume,
    autoPush: _autoPush,
    images: _images,
    files: _files,
    wifiOnly: _wifiOnly,
  );

  bool _newTarget(SyncConfig draft) =>
      draft.url != _saved.url ||
      draft.directory != _saved.directory ||
      draft.encryptionKey != _saved.encryptionKey ||
      draft.username != _saved.username;

  bool get _dirty {
    final draft = _draft;
    if (!_enabled) return _saved.enabled;
    return draft.enabled != _saved.enabled ||
        _encrypted != _saved.encryptionKey.isNotEmpty ||
        _newTarget(draft) ||
        draft.secret != _saved.secret ||
        draft.autoPull != _saved.autoPull ||
        draft.pullOnResume != _saved.pullOnResume ||
        draft.wifiOnly != _saved.wifiOnly ||
        draft.autoPush != _saved.autoPush ||
        draft.images != _saved.images ||
        draft.files != _saved.files;
  }

  void _feedback(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _submit({bool test = false, bool leaveAfterSave = false}) async {
    FocusScope.of(context).unfocus();
    final draft = _draft;
    if (draft.enabled) {
      if (_encrypted && draft.encryptionKey.isEmpty) {
        return _feedback('请生成或输入同步密钥。');
      }
      final error = draft.validate();
      if (error != null) return _feedback(error);
    }
    if (test) {
      await _sync.testConnection(draft);
      if (mounted) _feedback(_sync.status);
      return;
    }
    if (draft.enabled && (!_saved.enabled || _newTarget(draft))) {
      final confirmed = await _confirmTarget(draft);
      if (!mounted || confirmed != true) return;
    }
    final ok = await _sync.save(draft);
    if (!mounted) return;
    if (ok) {
      _key.text = _saved.encryptionKey;
      _encrypted = _saved.encryptionKey.isNotEmpty;
      if (!_enabled) {
        _url.text = _saved.url;
        _directory.text = _saved.directory;
        _username.text = _saved.username;
        _secret.text = _saved.secret;
        _clearedSecret = false;
      }
    }
    setState(() {
      _hideKey = true;
      _hidden = true;
    });
    _feedback(ok ? '已保存同步设置' : _sync.status);
    if (ok && leaveAfterSave && ModalRoute.isCurrentOf(context) == true) {
      Navigator.pop(context);
    }
  }

  Future<bool?> _confirmTarget(SyncConfig draft) {
    var confirmed = false;
    final keyChanged =
        _saved.url.isNotEmpty && _saved.encryptionKey != draft.encryptionKey;
    final needsBackup = _encrypted || _saved.encryptionKey.isNotEmpty;
    return showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          scrollable: true,
          title: const Text('启用 WebDAV 同步？'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('轻叙将从 ${draft.url} 拉取对话并与本机历史合并。首次上传会包含本机已有对话。'),
              const SizedBox(height: 12),
              if (keyChanged) const Text('旧目录及其内容仍保留在云端，切换后需要重新同步。'),
              Text(
                _encrypted
                    ? '请在其他设备输入相同的同步密钥。密钥遗失后，无法恢复对应的云端数据。'
                    : '服务器可以读取对话和已上传的文件。请只使用你信任的服务器。',
              ),
              if (needsBackup)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(
                    !_encrypted
                        ? '我已备份原同步密钥'
                        : keyChanged && _saved.encryptionKey.isNotEmpty
                        ? '我已备份新旧同步密钥'
                        : '我已备份同步密钥',
                  ),
                  value: confirmed,
                  onChanged: (v) => update(() => confirmed = v == true),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: needsBackup && !confirmed
                  ? null
                  : () => Navigator.pop(context, true),
              child: const Text('启用并拉取'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _generateKey() async {
    if (_key.text.isNotEmpty) {
      final replace = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('替换同步密钥？'),
          content: const Text('请先备份原密钥。使用新密钥无法读取原目录里的对话。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('替换密钥'),
            ),
          ],
        ),
      );
      if (!mounted || replace != true) return;
    }
    setState(() {
      _key.text = SyncConfig.generateKey();
      _hideKey = true;
    });
  }

  Future<void> _copyKey() async {
    try {
      await Clipboard.setData(ClipboardData(text: _key.text.trim()));
      _feedback('同步密钥已复制，请妥善保管并及时清理剪贴板。');
    } on PlatformException {
      _feedback('无法复制，请检查剪贴板权限。');
    }
  }

  Widget _keyControls() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 8),
      TextField(
        controller: _key,
        enabled: !_sync.busy,
        obscureText: _hideKey,
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          labelText: '同步密钥',
          helperText: '首次使用可生成密钥，其他设备请粘贴已有密钥。',
          helperMaxLines: 3,
          suffixIcon: IconButton(
            tooltip: _hideKey ? '显示同步密钥' : '隐藏同步密钥',
            onPressed: () => setState(() => _hideKey = !_hideKey),
            icon: Icon(
              _hideKey
                  ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined,
            ),
          ),
        ),
      ),
      Wrap(
        spacing: 8,
        children: [
          TextButton.icon(
            icon: const Icon(Icons.key_outlined),
            label: const Text('生成密钥'),
            onPressed: _sync.busy ? null : _generateKey,
          ),
          TextButton.icon(
            icon: const Icon(Icons.copy_rounded),
            label: const Text('复制密钥'),
            onPressed: _key.text.trim().isEmpty ? null : _copyKey,
          ),
        ],
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _sync,
    builder: (context, _) => UnsavedChangesScope(
      dirty: _dirty,
      title: '保存同步设置？',
      onSave: () {
        if (_sync.busy) return _feedback('同步操作进行中，请稍后再试。');
        _submit(leaveAfterSave: true);
      },
      child: _page(),
    ),
  );

  Widget _page() {
    return Scaffold(
      appBar: AppBar(
        title: const Text('WebDAV 同步'),
        bottom: _sync.busy
            ? const PreferredSize(
                preferredSize: Size.fromHeight(2),
                child: LinearProgressIndicator(minHeight: 2),
              )
            : null,
      ),
      bottomNavigationBar: SettingsSaveBar(
        onSave: _sync.busy || !_dirty ? null : _submit,
      ),
      body: SafeArea(
        bottom: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Card.filled(
                    color: Theme.of(context).colorScheme.secondaryContainer,
                    margin: EdgeInsets.zero,
                    child: SwitchListTile(
                      title: const Text('启用 WebDAV 同步'),
                      subtitle: const Text('增量同步对话与所选附件，模型和搜索密钥保留在本机'),
                      value: _enabled,
                      onChanged: _sync.busy
                          ? null
                          : (v) => setState(() => _enabled = v),
                    ),
                  ),
                  if (_enabled) ...[
                    if (_saved.enabled) _progress(),
                    _heading('服务器配置'),
                    _field(_url, '服务器地址', hint: 'https://dav.example.com/'),
                    _field(_username, '用户名'),
                    _field(_secret, '密码或应用授权码'),
                    _field(_directory, '远程目录'),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.link_rounded),
                      label: const Text('测试连接'),
                      onPressed: _sync.busy ? null : () => _submit(test: true),
                    ),
                    _heading('同步方式'),
                    _toggle('启动时自动拉取', _autoPull, (v) => _autoPull = v),
                    _toggle('回到前台时拉取', _pullOnResume, (v) => _pullOnResume = v),
                    _toggle(
                      '自动上传',
                      _autoPush,
                      (v) => _autoPush = v,
                      subtitle: 'AI 回复完成或对话变更后上传',
                    ),
                    const Divider(),
                    _toggle('同步图片', _images, (v) => _images = v),
                    _toggle('同步其他附件', _files, (v) => _files = v),
                    const Text('关闭后不再上传或下载相应文件，仍会同步文件名和类型。已保存的文件会保留。'),
                    if (_images || _files)
                      _toggle(
                        '仅在 WLAN 下传输图片和附件',
                        _wifiOnly,
                        (v) => _wifiOnly = v,
                        subtitle: '仅限 Android，Windows 使用当前网络',
                      ),
                    const Divider(height: 28),
                    _toggle('端到端加密', _encrypted, (v) {
                      _encrypted = v;
                      _hideKey = true;
                    }, subtitle: '两端使用同一密钥。切换加密或更换密钥将使用独立的云端目录，原目录仍保留。'),
                    if (_encrypted) _keyControls(),
                    if (_saved.enabled) _details(),
                  ] else
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Text(
                        '使用自己的 WebDAV 服务器，在手机和电脑之间同步对话。关闭同步后，本机和云端已有数据都会保留。',
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    String? hint,
  }) {
    final secret = controller == _secret;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: TextField(
        controller: controller,
        enabled: !_sync.busy,
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
        obscureText: secret && _hidden,
        keyboardType: controller == _url ? TextInputType.url : null,
        textInputAction: controller == _directory
            ? TextInputAction.done
            : TextInputAction.next,
        onChanged: (_) => setState(() {
          if (controller == _url && _secret.text.isNotEmpty) {
            _secret.clear();
            _hidden = true;
            _clearedSecret = true;
          }
          if (secret) _clearedSecret = false;
        }),
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          helperText: !secret
              ? null
              : _clearedSecret
              ? '服务器地址已更改，请重新输入密码。'
              : '凭据保存在系统安全存储中。',
          helperMaxLines: 3,
          suffixIcon: !secret
              ? null
              : IconButton(
                  tooltip: _hidden ? '显示密码' : '隐藏密码',
                  onPressed: () => setState(() => _hidden = !_hidden),
                  icon: Icon(
                    _hidden
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                ),
        ),
      ),
    );
  }

  Widget _heading(String title) => Padding(
    padding: const EdgeInsets.only(top: 22, bottom: 12),
    child: Text(title, style: Theme.of(context).textTheme.titleMedium),
  );

  Widget _toggle(
    String label,
    bool value,
    ValueChanged<bool> change, {
    String? subtitle,
  }) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(label),
    subtitle: subtitle == null ? null : Text(subtitle),
    value: value,
    onChanged: _sync.busy ? null : (v) => setState(() => change(v)),
  );

  String _time(DateTime? value) {
    if (value == null) return '暂无';
    final time = value.toLocal();
    final format = MaterialLocalizations.of(context);
    return '${format.formatShortDate(time)} ${format.formatTimeOfDay(TimeOfDay.fromDateTime(time), alwaysUse24HourFormat: true)}';
  }

  Widget _progress() {
    final ready = !_dirty && !_sync.busy;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading('同步状态'),
        Text(_dirty ? '请先保存同步设置' : _sync.status),
        const SizedBox(height: 8),
        Text(
          '上次拉取  ${_time(_sync.lastPull)}\n上次上传  ${_time(_sync.lastPush)}\n待上传  ${_sync.pending} 项',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            FilledButton.tonalIcon(
              icon: const Icon(Icons.cloud_download_outlined),
              label: const Text('立即拉取'),
              onPressed: ready ? _sync.pull : null,
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.cloud_upload_outlined),
              label: const Text('立即上传'),
              onPressed: ready ? _sync.push : null,
            ),
          ],
        ),
      ],
    );
  }

  Widget _details() => Column(
    children: [
      const Divider(height: 32),
      ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: const Text('设备进度'),
        children: [
          for (final device in _sync.devices.entries)
            ListTile(
              title: Text(device.key == _sync.deviceId ? '本机' : '其他设备'),
              subtitle: Text(device.key),
              trailing: Text('第 ${device.value} 次'),
            ),
        ],
      ),
      ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: const Text('同步记录'),
        children: [
          if (_sync.records.isEmpty) const ListTile(title: Text('暂无记录')),
          for (final record in _sync.records) ListTile(title: Text(record)),
        ],
      ),
    ],
  );
}
