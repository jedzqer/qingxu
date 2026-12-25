import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu/features/chat/data/rikkahub_importer.dart';
import 'package:qingxu/features/chat/domain/chat_models.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory root;
  setUp(
    () => root = Directory.systemTemp.createTempSync('qingxu-backup-test-'),
  );
  tearDown(() => root.deleteSync(recursive: true));

  String zip(Map<String, List<int>> files) {
    final archive = Archive();
    for (final entry in files.entries) {
      archive.add(ArchiveFile.bytes(entry.key, entry.value));
    }
    return (File(
      '${root.path}/backup.zip',
    )..writeAsBytesSync(ZipEncoder().encode(archive))).path;
  }

  List<int> database({int selected = 1}) {
    final file = File('${root.path}/sample.db');
    final db = sqlite3.open(file.path);
    try {
      db.userVersion = 35;
      db.execute(
        'CREATE TABLE ConversationEntity(id,title,is_pinned,create_at,update_at)',
      );
      db.execute(
        'CREATE TABLE message_node(id,conversation_id,node_index,messages,select_index)',
      );
      db.execute(
        "INSERT INTO ConversationEntity VALUES ('old','',0,1,2),('new','旅行',1,2,3),('empty','',0,4,5)",
      );
      void node(String id, int index, List<Map> messages, [int selection = 0]) {
        db.execute('INSERT INTO message_node VALUES(?,?,?,?,?)', [
          '$id$index',
          id,
          index,
          jsonEncode(messages),
          selection,
        ]);
      }

      const user = {
        'role': 'user',
        'parts': [
          {'type': 'text', 'text': '你好🌱'},
        ],
      };
      node('old', 0, [user]);
      node('new', 2, [
        user,
        {
          'role': 'assistant',
          'id': 'reply',
          'modelId': 'model',
          'createdAt': '2026-01-01T01:02:03',
          'parts': [
            {'type': 'reasoning', 'text': '排除'},
            {'type': 'text', 'text': '前![图](data:image/png;base64,QUJD)后'},
            {'type': 'tool', 'content': '排除'},
            {'type': 'text', 'text': 'data:image/jpeg;base64,QUJD=='},
            {'type': 'image', 'url': 'file:///unused'},
            {'type': 'document', 'url': 'https://mock.invalid/unused'},
          ],
        },
      ], selected);
      node('new', 0, [user]);
      node('new', 1, [
        {'role': 'system', 'parts': user['parts']},
      ]);
      node('empty', 0, [
        {
          'role': 'assistant',
          'parts': [
            {'type': 'tool'},
          ],
        },
      ]);
    } finally {
      db.close();
    }
    return file.readAsBytesSync();
  }

  test('仅读取选中分支，跳过空会话、系统提示、工具和推理，保留顺序、元数据及附件占位', () async {
    final path = zip({
      'rikka_hub.db': database(),
      'attachments/extra': [0],
    });
    final result = await readRikkaHubBackup(path);
    expect(result.profiles, isEmpty);
    final items = result.conversations;
    expect(items.map((c) => c.id), ['rikkahub:new', 'rikkahub:old']);
    final current = items.first;
    expect(current.source, 'rikkahub');
    expect(current.title, '旅行');
    expect(current.pinned, isTrue);
    expect(current.createdAtMs, 2);
    expect(current.updatedAtMs, 3);
    expect(items.last.title, '你好🌱');
    expect(current.messages.map((m) => m.role), [
      MessageRole.user,
      MessageRole.assistant,
    ]);
    final reply = current.messages.last;
    expect(reply.id, 'reply');
    expect(reply.modelId, 'model');
    expect(reply.createdAt, '2026-01-01T01:02:03');
    expect(reply.text, '前[图片]后\n[图片]\n[图片]\n[文档]');
  });

  test('未勾选 API 配置时不读损坏的设置文件', () async {
    final path = zip({
      'rikka_hub.db': database(),
      'settings.json': utf8.encode('invalid'),
    });
    final result = await readRikkaHubBackup(path, includeProfiles: false);
    expect(result.conversations, hasLength(2));
    expect(result.profiles, isEmpty);
    await expectLater(readRikkaHubBackup(path), throwsFormatException);
  });

  test('损坏的归档、非根目录数据库、无效分支和错误结构只返回通用异常', () async {
    final data = database(selected: 8);
    for (final files in [
      {'other/rikka_hub.db': data},
      {'rikka_hub.db': data},
      {'rikka_hub.db': List.filled(1024, 0)},
    ]) {
      final path = zip(files);
      await expectLater(
        readRikkaHubBackup(path),
        throwsA(
          isA<FormatException>()
              .having((e) => e.source, 'source', isNull)
              .having((e) => e.toString(), 'error', isNot(contains(path))),
        ),
      );
    }
  });

  test('仅设置备份支持四种协议，优先当前助手及全局模型，停用项排后，去重并过滤覆盖配置', () async {
    const model = {'type': 'CHAT', 'modelId': 'sample', 'id': 'normal'};
    final provider = {
      'type': 'openai',
      'baseUrl': 'https://example.invalid/v1/',
      'name': '测试',
      'apiKey': 'x' * 4,
      'models': [model],
    };
    final settings = {
      'assistantId': 'assistant',
      'assistants': [
        {'id': 'assistant', 'chatModelId': 'chosen'},
      ],
      'chatModelId': 'global',
      'providers': [
        {
          ...provider,
          'enabled': false,
          'baseUrl': 'https://disabled.invalid/v1',
        },
        provider,
        {...provider, 'baseUrl': 'https://example.invalid/v1'},
        {...provider, 'type': 'claude'},
        {
          ...provider,
          'type': 'google',
          'baseUrl': 'https://example.invalid/v1beta',
          'models': [
            {...model, 'id': 'global'},
          ],
        },
        {
          ...provider,
          'useResponseApi': true,
          'models': [
            {...model, 'id': 'chosen'},
          ],
        },
        for (final overrides in [
          {'type': 'unsupported'},
          {'type': 'google', 'vertexAI': true},
          {'type': 'google', 'useInteractionsApi': true},
          {'type': 'google', 'useServiceAccount': true},
          {'chatCompletionsPath': 'https://another.invalid/chat/completions'},
          {'useResponseApi': true, 'responsesPath': '/other'},
          {'apiKey': ''},
          {'apiKey': 'a\nb'},
          {'baseUrl': 'http://example.invalid/v1'},
          {'baseUrl': 'https://example.invalid/v1?param=1'},
          {
            'customHeaders': [{}],
          },
          {
            'models': [
              {...model, 'type': 'EMBEDDING'},
              {...model, 'modelId': ''},
              {
                ...model,
                'customHeaders': [{}],
              },
              {...model, 'providerOverwrite': provider},
            ],
          },
        ])
          {...provider, 'baseUrl': 'https://skip.invalid/v1', ...overrides},
      ],
    };
    final path = zip({'settings.json': utf8.encode(jsonEncode(settings))});
    final imported = await readRikkaHubBackup(path);
    expect(imported.conversations, isEmpty);
    expect(imported.profiles.map((p) => p.format), [
      ApiFormat.responses,
      ApiFormat.gemini,
      ApiFormat.chatCompletions,
      ApiFormat.anthropic,
      ApiFormat.chatCompletions,
    ]);
    expect(imported.profiles.last.enabled, isFalse);
    expect(imported.profiles.first.enabled, isTrue);
    expect(imported.profiles.first.baseUrl, 'https://example.invalid/v1');
    expect(
      (await readRikkaHubBackup(path, includeProfiles: false)).profiles,
      isEmpty,
    );
  });
}
