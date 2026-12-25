import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../chat/application/chat_controller.dart';
import '../chat/data/conversation_database.dart';
import '../chat/data/local_chat_store.dart';
import 'dav_client.dart';
import 'sync_config.dart';
import 'sync_engine.dart';
import 'sync_pack.dart';

// Keep listener and UI closures out of the worker's captured context.
Future<SyncDownload> _pullInWorker(SyncEngine engine, SyncPlan plan) =>
    Isolate.run(() => engine.pull(plan));
Future<int> _pushInWorker(SyncEngine engine, SyncPlan plan) =>
    Isolate.run(() => engine.push(plan));

class SyncController extends ChangeNotifier {
  SyncController(this._store);
  static const _vault = FlutterSecureStorage();
  static const _key = 'qingxu.webdav.v1';
  final LocalChatStore _store;
  late ChatController _chat;
  AppLifecycleListener? _lifecycle;
  Completer<void>? _waiting;
  Timer? _retry;
  int _failures = 0;
  bool _disposed = false, _queued = false, _busy = false;
  SyncConfig _config = const SyncConfig();
  SyncPlan? _plan;
  String _status = '未启用';
  final _records = <String>[];
  SyncConfig get config => _config;
  bool get busy => _busy;
  String get status => _status;
  int get pending => _plan?.pending ?? 0;
  DateTime? get lastPush => _plan?.lastPush;
  DateTime? get lastPull => _plan?.lastPull;
  String get deviceId => _plan?.device ?? '';
  Map<String, int> get devices => {
    ...?_plan?.seen,
    if (_plan != null) deviceId: _plan!.published,
  };
  List<String> get records => List.unmodifiable(_records);

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> start(ChatController chat) async {
    _chat = chat;
    await _run('读取同步设置…', () async {
      final saved = await _vault.read(key: _key);
      if (saved == null) return '未启用';
      final value = SyncConfig.decode(saved);
      if (value.enabled && value.validate() != null) {
        throw const FormatException();
      }
      _config = value;
      if (!value.enabled) return '未启用';
      await _activate();
      return value.autoPull ? _download() : '已启用';
    });
  }

  Future<void> _activate() async {
    _lifecycle?.dispose();
    _lifecycle = null;
    _store.syncTarget = null;
    if (!_config.enabled) return;
    await _prepare();
    if (_disposed) return;
    _store.syncTarget = _config.target;
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (config.pullOnResume && !busy && !_chat.busy) unawaited(pull());
      },
    );
  }

  Future<void> _prepare() async {
    final db = ConversationDatabase(await _store.path);
    final target = config.target;
    _plan = await Isolate.run(() => db.prepare(target));
  }

  void _check(SyncConfig value) {
    final error = value.validate();
    if (error != null) throw FormatException(error);
    final settings = _chat.settings;
    if (config.url != value.url &&
            config.secret.isNotEmpty &&
            value.secret == config.secret ||
        settings.apiKey == value.secret ||
        settings.tavilyApiKey == value.secret ||
        settings.profiles.any((item) => item.apiKey == value.secret) ||
        value.secret == value.encryptionKey) {
      throw const _UnsafeCredential();
    }
  }

  Future<bool> testConnection(SyncConfig value) => _run('测试连接…', () async {
    _check(value);
    final remote = DavClient(value);
    try {
      await remote.testConnection();
    } finally {
      remote.close();
    }
    return '连接成功';
  });

  Future<bool> save(SyncConfig value) => _run('保存同步设置…', () async {
    if (value.enabled) _check(value);
    final initial = !config.enabled || value.target != config.target;
    await _vault.write(key: _key, value: value.encode());
    _retry?.cancel();
    _failures = 0;
    if (initial || !value.enabled) {
      _plan = null;
      _records.clear();
    }
    _config = value;
    await _activate();
    if (!value.enabled) return '已关闭';
    if (initial) return _download();
    return '已保存同步设置';
  });

  // A completed generation can arrive while the previous PUT or startup
  // pull is in flight. One more drain covers all intervening local writes.
  void changed({bool upload = true}) {
    if (_disposed || !config.enabled) return;
    if (upload && config.autoPush) {
      _queued = true;
      scheduleMicrotask(_drain);
    } else if (!busy) {
      unawaited(_refresh());
    }
  }

  Future<void> _refresh() async {
    try {
      final plan = _plan;
      final target = config.target;
      final db = ConversationDatabase(await _store.path);
      final next = await Isolate.run(() => db.inspect(target));
      if (config.enabled && target == config.target && identical(plan, _plan)) {
        _plan = next;
        _notify();
      }
    } catch (_) {
      // The durable queue is authoritative and is checked again on transfer.
    }
  }

  void _drain() {
    if (busy || !_queued || _disposed) return;
    _queued = false;
    if (config.enabled && config.autoPush) unawaited(push());
  }

  Future<void> _idle() async {
    while (_chat.busy && !_disposed && !_chat.loadFailed) {
      final ready = _waiting = Completer<void>();
      void onChange() {
        if ((!_chat.busy || _chat.loadFailed) && !ready.isCompleted) {
          ready.complete();
        }
      }

      _chat.addListener(onChange);
      try {
        await ready.future;
      } finally {
        _chat.removeListener(onChange);
        _waiting = null;
      }
    }
    if (_disposed || _chat.loadFailed) throw StateError('本地会话不可用。');
  }

  Future<SyncEngine> _engine() async {
    var allow = true;
    if (Platform.isAndroid && config.wifiOnly) {
      try {
        allow =
            await const MethodChannel('qingxu/network')
                .invokeMethod<bool>('wifi') ==
            true;
      } on PlatformException {
        allow = false;
      }
    }
    return SyncEngine(
      ConversationDatabase(await _store.path),
      config,
      allowFiles: allow,
    );
  }

  Future<bool> push() async {
    if (!config.enabled || busy || _disposed) return false;
    _retry?.cancel();
    final success = await _run('正在上传…', () async {
      await _idle();
      await _prepare();
      final plan = _plan!;
      final engine = await _engine();
      final count = await _pushInWorker(engine, plan);
      await _refresh();
      _failures = 0;
      if (!engine.allowFiles && (config.images || config.files)) {
        return '对话已处理，非 WLAN 网络跳过文件';
      }
      return count == 0 ? '没有待上传的更改' : '已上传 $count 项';
    });
    if (!success && !_disposed && config.autoPush && _failures < 4) {
      _retry = Timer(Duration(seconds: 15 << _failures++), () => changed());
    }
    return success;
  }

  Future<bool> pull() async {
    if (!config.enabled) return false;
    return _run('正在拉取…', () async {
      await _idle();
      await _prepare();
      return _download();
    });
  }

  Future<String> _download() async {
    _status = '正在拉取…';
    _notify();
    final plan = _plan!;
    final engine = await _engine();
    final input = await _pullInWorker(engine, plan);
    await _idle();
    late SyncResult result;
    await _chat.commitSync(() async {
      result = await _store.receive(config.target, input);
      return (history: result.history, redirects: result.redirects);
    });
    await _refresh();
    final forks = result.forks;
    final count = result.count;
    if (forks > 0) return '已保留 $forks 个冲突副本';
    if (input.moreFiles) return '已分批下载文件，请再次拉取剩余文件';
    if (!engine.allowFiles && (config.images || config.files)) {
      return '已检查云端，非 WLAN 网络跳过文件';
    }
    return count == 0 ? '已检查云端，无更新' : '已更新 $count 个对话';
  }

  Future<bool> _run(String action, Future<String> Function() run) async {
    if (_busy || _disposed) return false;
    _busy = true;
    _status = action;
    _notify();
    try {
      _status = await run();
      return true;
    } on DavException catch (error) {
      _status = error.message;
    } on _UnsafeCredential {
      _status = '请为此服务器填写独立的 WebDAV 密码或授权码。';
    } on FormatException {
      _status = '同步配置或数据无效，请检查设置和客户端版本。';
    } on SecretBoxAuthenticationError {
      _status = '同步密钥不匹配或云端数据已损坏，本机对话已保留。';
    } catch (_) {
      _status = '同步失败，本机对话已保留，请稍后重试。';
    } finally {
      _records.insert(
        0,
        '${DateTime.now().toString().substring(5, 16)}  $_status',
      );
      if (_records.length > 20) _records.removeLast();
      _busy = false;
      _notify();
      scheduleMicrotask(_drain);
    }
    return false;
  }

  @override
  void dispose() {
    _disposed = true;
    if (_waiting?.isCompleted == false) _waiting!.complete();
    _lifecycle?.dispose();
    _retry?.cancel();
    super.dispose();
  }
}

class _UnsafeCredential implements Exception {
  const _UnsafeCredential();
}
