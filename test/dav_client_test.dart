import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu/features/chat/application/chat_controller.dart';
import 'package:qingxu/features/chat/application/chat_engine.dart';
import 'package:qingxu/features/chat/data/local_chat_store.dart';
import 'package:qingxu/features/chat/domain/chat_models.dart';
import 'package:qingxu/features/chat/domain/model_client.dart';
import 'package:qingxu/features/sync/sync_config.dart';
import 'package:qingxu/features/sync/sync_controller.dart';

class _Server {
  final folders = {'/'};
  final files = <String, Uint8List>{};
  final methods = <String>[];
  final paths = <String>[];
  bool rejectHead = false;
  int? error;
  Completer<void>? hold;
  late HttpServer server;
  String get url => 'http://127.0.0.1:${server.port}';
  void reset() {
    methods.clear();
    paths.clear();
  }

  Future<void> listen() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final path = request.uri.path;
      final res = request.response;
      methods.add(request.method);
      paths.add(path);
      final bytes = await request.fold<BytesBuilder>(
        BytesBuilder(),
        (a, b) => a..add(b),
      );
      if (error != null) {
        res.statusCode = error!;
        res.write('sensitive detail');
      } else if (request.headers.value('Authorization') == null) {
        res.statusCode = 401;
      } else {
        switch (request.method) {
          case 'PROPFIND':
            if (!folders.contains(path)) {
              res.statusCode = 404;
              break;
            }
            res.statusCode = 207;
            res.write('<d:multistatus xmlns:d="DAV:">');
            for (final folder in folders) {
              if (folder.startsWith(path) &&
                  folder.substring(path.length).split('/').length <= 2) {
                res.write('<d:response><d:href>$folder</d:href></d:response>');
              }
            }
            res.write('</d:multistatus>');
          case 'MKCOL':
            res.statusCode = folders.add(path) ? 201 : 405;
          case 'PUT':
            if (!folders.contains(
              path.substring(0, path.lastIndexOf('/') + 1),
            )) {
              res.statusCode = 409;
              break;
            }
            if (rejectHead && path.endsWith('/head.json')) {
              res.statusCode = 503;
              break;
            }
            files[path] = bytes.takeBytes();
            res.statusCode = 201;
          case 'GET':
            if (hold != null) await hold!.future;
            if (files[path] case final Uint8List contents) {
              res.add(contents);
            } else {
              res.statusCode = 404;
            }
          default:
            res.statusCode = 405;
        }
      }
      await res.close();
    });
  }
}

class _Model implements ModelClient {
  Completer<void>? waiter;
  @override
  Future<ModelReply> complete({
    required ApiSettings settings,
    required List<ModelMessage> messages,
    required List<ToolDefinition> tools,
    required ChatCancellation cancellation,
    required void Function(String delta) onText,
  }) async {
    onText('本次回复');
    if (waiter != null) await waiter!.future;
    cancellation.check();
    return const ModelReply('本次回复', []);
  }
}

Future<void> _until(bool Function() condition) async {
  for (var i = 0; i < 500; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    if (condition()) return;
  }
  fail('等待同步超时');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Server server;
  late String key;
  SyncConfig config({
    bool images = true,
    bool files = true,
    bool encrypt = false,
    bool autoPush = true,
  }) => SyncConfig(
    url: server.url,
    username: 'demo',
    secret: 'fixture',
    enabled: true,
    images: images,
    files: files,
    encryptionKey: encrypt ? key : '',
    autoPush: autoPush,
  );
  setUp(() async {
    key = SyncConfig.generateKey();
    server = _Server();
    await server.listen();
    FlutterSecureStorage.setMockInitialValues({});
  });
  String newDir() {
    final d = Directory.systemTemp.createTempSync('dav-integration-');
    addTearDown(() => d.deleteSync(recursive: true));
    return d.path;
  }

  Future<ChatController> open({String? dir, _Model? model}) async {
    final store = LocalChatStore(directory: dir ?? newDir());
    await store.writeSettings(
      const ApiSettings(baseUrl: ApiSettings.demoUrl, model: 'mock'),
    );
    final chat = ChatController(
      store,
      ChatEngine(model ?? _Model(), const []),
      sync: SyncController(store),
    );
    addTearDown(chat.dispose);
    await chat.load();
    await _until(() => !chat.sync!.busy);
    return chat;
  }

  final item = Conversation(
    id: 'sample',
    messages: [
      ChatMessage(
        MessageRole.user,
        '同步样例',
        attachments: [
          ChatAttachment(
            name: 'image.png',
            mimeType: 'image/png',
            bytes: Uint8List.fromList([1, 2, 3]),
          ),
          ChatAttachment(
            name: 'file.txt',
            mimeType: 'text/plain',
            bytes: Uint8List.fromList([10, 11, 12]),
          ),
        ],
      ),
    ],
  );

  test('仅在回复完成后推送，冷启动与侧栏拉取不写入，停止重试恢复原文', () async {
    final model = _Model()..waiter = Completer<void>();
    final a = await open(model: model);
    final sync = a.sync!;
    expect(await sync.save(config()), isTrue, reason: sync.status);
    expect(server.methods, ['PROPFIND']);
    server.reset();
    expect(a.send('Hello'), isTrue);
    await _until(() => a.partialReply.isNotEmpty);
    expect(server.methods, isEmpty);
    model.waiter!.complete();
    await _until(() => !a.busy && !sync.busy && sync.lastPush != null);
    expect(server.methods.toSet(), {'PUT', 'MKCOL'});
    expect(sync.pending, 0);
    server.reset();
    model.waiter = Completer<void>();
    a.retry();
    await _until(() => a.partialReply.isNotEmpty);
    a.stop();
    model.waiter!.complete();
    await _until(() => !a.busy);
    expect(a.selected!.messages.last.versions, hasLength(1));
    expect(server.methods, isEmpty);
    final b = await open();
    expect(b.conversations, hasLength(1), reason: b.sync!.status);
    expect(b.conversations.single.messages.last.text, '本次回复');
    expect(server.methods, ['PROPFIND', 'GET', 'GET']);
    server.reset();
    expect(await b.sync!.pull(), isTrue);
    expect(server.methods, ['PROPFIND', 'GET']);
    expect(b.sync!.pending, 0);
  });

  test('加密记录和文件，两个开关独立，重新开启后无需新消息即可补齐', () async {
    final a = await open();
    final sync = a.sync!;
    await a.importConversations([item]);
    expect(
      await sync.save(config(images: false, encrypt: true)),
      isTrue,
      reason: sync.status,
    );
    expect(await sync.push(), isTrue, reason: sync.status);
    expect(
      server.files.keys.where((p) => p.contains('attachments')),
      hasLength(1),
    );
    for (final bytes in server.files.values) {
      expect(utf8.decode(bytes, allowMalformed: true), isNot(contains('同步样例')));
      expect(bytes.length, greaterThan(28));
    }
    final b = await open();
    List<ChatAttachment> files() =>
        b.conversations.single.messages.single.attachments;
    expect(b.conversations, hasLength(1), reason: b.sync!.status);
    expect(files().first.bytes, isNull);
    expect(files().last.bytes, [10, 11, 12]);
    expect(await sync.save(config(files: false, encrypt: true)), isTrue);
    expect(await sync.push(), isTrue);
    expect(
      server.files.keys.where((p) => p.contains('attachments')),
      hasLength(2),
    );
    expect(await b.sync!.pull(), isTrue);
    expect(files().first.bytes, isNull);
    expect(await b.sync!.save(config(encrypt: true)), isTrue);
    expect(await b.sync!.pull(), isTrue);
    expect(files().first.bytes, [1, 2, 3]);
    expect(b.sync!.pending, 0);
    server.reset();
    expect(await b.sync!.push(), isTrue);
    expect(server.methods, isEmpty);
    final damaged = server.files.entries
        .firstWhere((e) => e.key.endsWith('.gz'))
        .value;
    damaged[0] ^= 1;
    final c = await open();
    expect(c.conversations, isEmpty);
    expect(c.sync!.lastPull, isNull);
    expect(await c.sync!.pull(), isFalse);
  });

  test('停止普通回复只保留本机进度，重试成功和会话操作自动上传', () async {
    final model = _Model()..waiter = Completer<void>();
    final a = await open(model: model);
    final sync = a.sync!;
    expect(await sync.save(config()), isTrue);
    server.reset();
    expect(a.send('中途停止'), isTrue);
    await _until(() => a.partialReply.isNotEmpty);
    a.stop();
    model.waiter!.complete();
    await _until(() => !a.busy && sync.pending == 1);
    expect(a.selected!.messages.last.interrupted, isTrue);
    expect(server.methods, isEmpty);
    model.waiter = null;
    a.retry();
    Future<void> uploaded(int seq) => _until(
      () => !a.busy && !sync.busy && sync.devices[sync.deviceId] == seq,
    );
    await uploaded(1);
    final id = a.selectedId!;
    expect(await a.rename(id, '改名'), isTrue);
    await uploaded(2);
    expect(await a.togglePin(id), isTrue);
    await uploaded(3);
    expect(server.methods.toSet(), {'PUT', 'MKCOL'});
    final b = await open();
    final received = b.conversations.single;
    expect(received.title, '改名');
    expect(received.pinned, isTrue);
    expect(received.messages.last.versions, hasLength(2));
    expect(received.messages.last.interrupted, isFalse);
    expect(await a.delete(id), isTrue);
    await uploaded(4);
    expect(await b.sync!.pull(), isTrue);
    expect(b.conversations, isEmpty);
    expect(b.sync!.pending, 0);
  });

  test('禁用后只写本机，再次启用先拉取并保留离线修改', () async {
    final a = await open();
    final sync = a.sync!;
    expect(await sync.save(config()), isTrue);
    expect(await sync.save(const SyncConfig()), isTrue);
    server.reset();
    await a.importConversations([item]);
    expect(await sync.push(), isFalse);
    expect(await sync.pull(), isFalse);
    expect(server.methods, isEmpty);
    expect(await sync.save(config()), isTrue);
    expect(server.methods, ['PROPFIND']);
    expect(sync.pending, 1);
  });

  test('拒绝明文远程服务、越界目录与跨服务复用凭据', () async {
    final a = await open();
    expect(
      const SyncConfig(
        url: 'http://untrusted.invalid',
        username: 'one',
        secret: 'two',
      ).validate(),
      isNotNull,
    );
    expect(
      const SyncConfig(
        url: 'https://dav.invalid',
        username: 'one',
        secret: 'two',
        directory: '../history',
      ).validate(),
      isNotNull,
    );
    expect(
      await a.saveSettings(a.settings.copyWith(apiKey: 'fixture')),
      isTrue,
    );
    expect(await a.sync!.save(config()), isFalse);
    expect(await a.sync!.testConnection(config()), isFalse);
    expect(server.methods, isEmpty);
  });

  test('发布失败后重启只读，手动补传不跳号且不重复，错误不泄漏响应', () async {
    final dir = newDir();
    final a = await open(dir: dir);
    await a.importConversations([item]);
    expect(await a.sync!.save(config(autoPush: false)), isTrue);
    server.rejectHead = true;
    expect(await a.sync!.push(), isFalse);
    expect(a.sync!.pending, 1);
    server.reset();
    server.rejectHead = false;
    final b = await open(dir: dir);
    expect(server.methods.toSet(), {'PROPFIND', 'GET'});
    expect(b.sync!.pending, 1);
    expect(await b.sync!.push(), isTrue, reason: b.sync!.status);
    expect(
      server.files.keys.where((p) => p.contains('/changes/')),
      hasLength(1),
    );
    expect(b.sync!.pending, 0);
    server.error = 401;
    expect(await b.sync!.pull(), isFalse);
    expect(b.sync!.status, isNot(contains('sensitive detail')));
    expect(b.conversations.single.id, 'sample');
  });

  test('拉取中本机继续生成，合并等待回复保存且不抢占当前分支', () async {
    final a = await open();
    expect(await a.sync!.save(config()), isTrue);
    expect(a.send('起点'), isTrue);
    await _until(() => !a.busy && !a.sync!.busy && a.sync!.lastPush != null);
    final model = _Model()..waiter = Completer<void>();
    final b = await open(model: model);
    b.select(b.conversations.single.id);
    expect(a.send('电脑'), isTrue);
    await _until(
      () => !a.busy && !a.sync!.busy && a.sync!.devices.values.single == 2,
    );
    server.reset();
    server.hold = Completer<void>();
    final pull = b.sync!.pull();
    await _until(() => server.methods.contains('GET'));
    expect(b.send('手机'), isTrue);
    await _until(() => b.partialReply.isNotEmpty);
    server.hold!.complete();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(b.generating, isTrue);
    model.waiter!.complete();
    expect(await pull, isTrue, reason: b.sync!.status);
    await _until(() => !b.sync!.busy);
    expect(b.conversations, hasLength(2));
    expect(b.selected!.messages[2].text, '手机');
    expect(await a.sync!.pull(), isTrue);
    expect(a.conversations, hasLength(2));
    expect(a.selected!.messages[2].text, '电脑');
  });
}
