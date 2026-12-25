import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:qingxu/features/chat/data/local_chat_store.dart';
import 'package:qingxu/features/chat/domain/chat_models.dart';
import 'package:qingxu/features/chat/domain/web_search.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('安全存储兼容旧版配置，并随设置读写聊天偏好', () async {
    FlutterSecureStorage.setMockInitialValues({
      'qingxu.api.v1': '''{"baseUrl":"https://mock.invalid/v1","model":"mock","apiKey":"","toolsEnabled":true}''',
    });
    final store = LocalChatStore();
    final old = await store.readSettings();
    expect(old.canUseTools, isTrue);
    expect(old.hasSearchKey, isFalse);
    expect(old.searchEnabled, isTrue);
    expect(old.autoLoadSearchImages, isFalse);
    expect(old.canSearch, isFalse);
    expect(old.capabilities.legacy, isTrue);
    expect(old.onboardingCompleted, isFalse);
    expect(old.format, ApiFormat.chatCompletions);
    expect(old.profiles, isEmpty);
    expect(old.preferences, const ChatPreferences());
    await store.writeSettings(
      old.copyWith(
        onboardingCompleted: true,
        tavilyApiKey: 'fixture',
        searchEnabled: false,
        autoLoadSearchImages: true,
        format: ApiFormat.anthropic,
        capabilities: const ModelCapabilities(
          vision: true,
          reasoning: true,
          thinkingEnabled: true,
        ),
        profiles: const [
          ApiProfile(
            name: '离线',
            baseUrl: ApiSettings.demoUrl,
            model: 'demo',
            apiKey: '',
            format: ApiFormat.gemini,
            capabilities: ModelCapabilities(tools: true),
            toolsEnabled: true,
            enabled: false,
          ),
        ],
        preferences: old.preferences.copyWith(
          theme: AppTheme.dark,
          accent: AppAccent.rose,
          textScale: 1.25,
          reduceMotion: true,
          enterToSend: true,
          showSuggestions: false,
          showBubbles: false,
          customPrompt: '第一行🌱\n下一行',
          contextTurns: 50,
          temperature: 1.2,
        ),
      ),
    );
    final saved = await LocalChatStore().readSettings();
    expect(saved.onboardingCompleted, isTrue);
    expect(saved.tavilyApiKey, 'fixture');
    expect(saved.searchEnabled, isFalse);
    expect(saved.autoLoadSearchImages, isTrue);
    expect(saved.profiles.single.name, '离线');
    expect(saved.profiles.single.baseUrl, ApiSettings.demoUrl);
    expect(saved.profiles.single.model, 'demo');
    expect(saved.format, ApiFormat.anthropic);
    expect(saved.profiles.single.format, ApiFormat.gemini);
    expect(saved.profiles.single.enabled, isFalse);
    expect(saved.baseUrl, ApiSettings.demoUrl);
    expect(saved.model, 'mock');
    expect(saved.toolsEnabled, isTrue);
    expect(saved.canUseTools, isFalse);
    expect(saved.useThinking, isTrue);
    expect(saved.capabilities.vision, isTrue);
    expect(saved.capabilities.legacy, isFalse);
    expect(saved.profiles.single.capabilities.vision, isFalse);
    expect(saved.profiles.single.capabilities.tools, isTrue);
    expect(saved.profiles.single.toolsEnabled, isTrue);
    final preferences = saved.preferences;
    expect(preferences.theme, AppTheme.dark);
    expect(preferences.accent, AppAccent.rose);
    expect(preferences.textScale, 1.25);
    expect(preferences.reduceMotion, isTrue);
    expect(preferences.enterToSend, isTrue);
    expect(preferences.showSuggestions, isFalse);
    expect(preferences.showBubbles, isFalse);
    expect(preferences.customPrompt, '第一行🌱\n下一行');
    expect(preferences.contextTurns, 50);
    expect(preferences.temperature, 1.2);
    await store.writeSettings(
      saved.copyWith(preferences: preferences.copyWith(resetTemperature: true)),
    );
    expect((await store.readSettings()).preferences.temperature, isNull);
  });

  test('不认识的主题与越界值回退到默认值，其他偏好仍可读', () async {
    FlutterSecureStorage.setMockInitialValues({
      'qingxu.api.v1':
          '''{"baseUrl":"https://mock.invalid/v1","model":"mock","apiKey":"",
        "preferences":{"theme":"unknown","accent":"blue","textScale":-1,
        "showBubbles":"false","contextTurns":51,"temperature":4}}''',
    });
    final preferences = (await LocalChatStore().readSettings()).preferences;
    expect(preferences.theme, AppTheme.system);
    expect(preferences.accent, AppAccent.blue);
    expect(preferences.textScale, 1);
    expect(preferences.showBubbles, isTrue);
    expect(preferences.contextTurns, 0);
    expect(preferences.temperature, isNull);
  });

  Future<Directory> setupDirectory() async {
    final directory = await Directory.systemTemp.createTemp('qingxu-test-');
    addTearDown(() => directory.delete(recursive: true));
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => directory.path);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    expect((await getApplicationSupportDirectory()).path, directory.path);
    return directory;
  }

  test('旧版会话可读，选择记录随用户消息保存并恢复', () async {
    final directory = await setupDirectory();
    final file = File('${directory.path}/conversations.json');
    await file.writeAsString(
      '''{"version":1,"conversations":[{"id":"sample","messages":[{"role":"user","text":"你好"}]}]}''',
    );
    final store = LocalChatStore();
    final old = (await store.readConversations()).single;
    expect(file.existsSync(), isFalse);
    expect(old.customTitle, isNull);
    expect(old.title, '你好');
    expect(old.pinned, isFalse);
    expect(old.messages.single.answer, isNull);
    const reply = ChatMessage(
      MessageRole.user,
      '偏好？ 轻便、舒适',
      answer: (
        block: 2,
        selections: [
          [],
          [0, 2],
        ],
      ),
    );
    await store.writeConversations([
      old.copyWith(customTitle: '旅行🏝️', pinned: true).withMessages([
        ...old.messages,
        reply,
      ]),
    ]);
    final restored = (await LocalChatStore().readConversations()).single;
    expect(restored.title, '旅行🏝️');
    expect(restored.pinned, isTrue);
    expect(restored.copyWith(customTitle: '  ').title, '你好');
    final messages = restored.messages;
    expect(messages.first.text, '你好');
    expect(messages.last.text, reply.text);
    expect(messages.last.answer!.block, 2);
    expect(messages.last.answer!.selections, reply.answer!.selections);
  });

  test('引用和图片随回复版本保存，网页摘录只用于本轮请求', () async {
    await setupDirectory();
    final reply = ChatMessage.fromVersions(const [
      ChatMessage(MessageRole.assistant, '旧版本'),
      ChatMessage(
        MessageRole.assistant,
        '新版本 [1]',
        search: SearchResults(
          sources: [
            SearchSource(
              title: '介绍',
              url: 'https://example.org/info',
              content: '临时摘录',
            ),
          ],
          images: [
            SearchImage(url: 'https://example.org/1.png', description: '雪景'),
          ],
        ),
      ),
    ], 1);
    await LocalChatStore().writeConversations([
      Conversation(id: 'search', messages: [reply]),
    ]);
    final restored =
        (await LocalChatStore().readConversations()).single.messages.single;
    expect(restored.versions.first.search, isNull);
    final search = restored.search!;
    expect(search.sources.single.content, isEmpty);
    expect(search.sources.single.title, '介绍');
    expect(search.sources.single.url, 'https://example.org/info');
    expect(search.images.single.url, 'https://example.org/1.png');
    expect(search.images.single.description, '雪景');
  });

  test('旧会话解析失败保留原件，修复后可重新迁移', () async {
    final directory = await setupDirectory();
    final file = File('${directory.path}/conversations.json');
    const invalid = '{"version":2,"conversations":[]}';
    await file.writeAsString(invalid);
    final store = LocalChatStore();
    await expectLater(store.readConversations(), throwsFormatException);
    expect(await file.readAsString(), invalid);
    await file.writeAsString('''{"version":1,"conversations":[
      {"id":"old","customTitle":"旧标题","pinned":true,"messages":[
      {"role":"assistant","text":"一段文字","interrupted":true}]}]}''');
    final old = (await store.readConversations()).single;
    expect(old.pinned, isTrue);
    expect(old.title, '旧标题');
    expect(old.messages.single.interrupted, isTrue);
    await store.writeConversations([]);
    expect(await LocalChatStore().readConversations(), isEmpty);
  });

  test('旧版 SQLite 升级保留消息、修订号和未迁移的文件', () async {
    final directory = await setupDirectory();
    final db = sqlite3.open('${directory.path}/conversations.sqlite');
    addTearDown(db.close);
    db.execute('CREATE TABLE history_state(revision INTEGER)');
    db.execute('INSERT INTO history_state VALUES (4)');
    db.execute('''CREATE TABLE conversations(id TEXT PRIMARY KEY, position, title, pinned, source,
      created_at_ms, updated_at_ms, body)''');
    db.execute(
      '''INSERT INTO conversations VALUES ('old', 1, NULL, 1, NULL, NULL, NULL,
      '{"version":1,"messages":[{"role":"user","text":"旧消息"}]}')''',
    );
    db.userVersion = 1;
    final legacy = File('${directory.path}/conversations.json')
      ..writeAsStringSync('old');
    final store = LocalChatStore();
    final old = (await store.readConversations()).single;
    expect(old.messages.single.text, '旧消息');
    expect(old.pinned, isTrue);
    expect(legacy.readAsStringSync(), 'old');
    expect(db.userVersion, 2);
    await store.writeConversations([old.copyWith(customTitle: '更新')]);
    expect(
      db.select('SELECT revision FROM history_state').single['revision'],
      5,
    );
  });

  test('未选中版本的附件在多个会话间按内容去重，删除最后一个引用后回收', () async {
    final directory = await setupDirectory();
    final store = LocalChatStore();
    Conversation copy(String id) => Conversation(
      id: id,
      messages: [
        ChatMessage.fromVersions([
          ChatMessage(
            MessageRole.user,
            '',
            attachments: [
              ChatAttachment(
                name: '图片.jpg',
                mimeType: 'image/jpeg',
                bytes: Uint8List.fromList([1, 2, 3]),
              ),
              const ChatAttachment(name: '遗失.txt', mimeType: 'text/plain'),
            ],
          ),
          const ChatMessage(MessageRole.user, '原文'),
        ], 1),
      ],
    );
    await store.writeConversations([copy('a'), copy('b')]);
    final db = sqlite3.open('${directory.path}/conversations.sqlite');
    addTearDown(db.close);
    expect(db.select('SELECT bytes FROM attachments').single['bytes'], [
      1,
      2,
      3,
    ]);
    final saved = await store.readConversations();
    final message = saved.first.messages.single;
    expect(message.selectedIndex, 1);
    expect(message.text, '原文');
    final version = message.versions.first;
    expect(version.attachments.first.bytes, [1, 2, 3]);
    expect(version.attachments.first.mimeType, 'image/jpeg');
    expect(version.attachments.last.bytes, isNull);
    expect(version.attachments.last.name, '遗失.txt');
    await store.writeConversations([saved.last]);
    expect(db.select('SELECT bytes FROM attachments'), hasLength(1));
    await store.writeConversations([
      saved.last.withMessages([message.versions.last]),
    ]);
    expect(db.select('SELECT bytes FROM attachments'), isEmpty);
  });

  test('增量写入保留导入元数据和排序，事务失败可安全重试', () async {
    final directory = await setupDirectory();
    final store = LocalChatStore();
    final local = Conversation(id: 'local', messages: const []);
    final imported = Conversation(
      id: 'rikkahub:1',
      source: 'rikkahub',
      createdAtMs: 100,
      updatedAtMs: 200,
      messages: const [
        ChatMessage(
          MessageRole.assistant,
          '离线示例',
          id: '001',
          modelId: 'mock',
          createdAt: '2026-01-01T08:00:00',
        ),
      ],
    );
    final another = Conversation(id: 'another', messages: const []);
    await store.writeConversations([local, imported]);
    final stale = LocalChatStore();
    await stale.readConversations();
    final db = sqlite3.open('${directory.path}/conversations.sqlite');
    addTearDown(db.close);
    // Reject even a redundant rewrite of the unaffected row.
    db.execute('''CREATE TRIGGER unchanged BEFORE INSERT ON conversations
      WHEN NEW.id = 'local' BEGIN SELECT RAISE(ABORT, 'test'); END''');
    await store.writeConversations([imported, local, another]);
    await expectLater(stale.writeConversations([]), throwsStateError);
    db.execute('''CREATE TRIGGER reject BEFORE INSERT ON conversations
      WHEN NEW.id = 'rikkahub:1' BEGIN SELECT RAISE(ABORT, 'test'); END''');
    final changed = [
      imported.copyWith(customTitle: '计划', pinned: true),
      another.copyWith(customTitle: '第二条'),
    ];
    await expectLater(
      store.writeConversations(changed),
      throwsA(isA<SqliteException>()),
    );
    final unchanged = await LocalChatStore().readConversations();
    expect(unchanged.map((c) => c.id), ['rikkahub:1', 'local', 'another']);
    expect(unchanged.last.customTitle, isNull);
    db.execute('DROP TRIGGER reject');
    await store.writeConversations(changed);
    final saved = await LocalChatStore().readConversations();
    expect(saved.map((c) => c.title), ['计划', '第二条']);
    expect(saved.first.source, 'rikkahub');
    expect(saved.first.createdAtMs, 100);
    expect(saved.first.updatedAtMs, 200);
    expect(saved.first.pinned, isTrue);
    final message = saved.first.messages.single;
    expect(message.id, '001');
    expect(message.modelId, 'mock');
    expect(message.createdAt, '2026-01-01T08:00:00');
    expect(message.text, '离线示例');
  });
}
