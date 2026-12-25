import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu/features/sync/sync_merge.dart';

SyncJson ask(String text) => {'role': 'user', 'text': text};
SyncJson answer(String text) => {'role': 'assistant', 'text': text};

SyncJson initial() => {
  'id': 'chat',
  'customTitle': '测试',
  'pinned': false,
  'extras': {'future': 4},
  'messages': [ask('问题'), answer('初始回答')],
};

SyncJson append(SyncJson before, String text) => {
  ...before,
  'messages': [...before['messages'], ask(text), answer('$text 回复')],
};

SyncJson retry(String text) => {
  ...initial(),
  'messages': [
    ask('问题'),
    {
      'versions': [answer('初始回答'), answer(text)],
      'selectedIndex': 1,
    },
  ],
};

typedef Replica = Map<String, SyncJson>;

Replica replay(List<SyncJson> events) {
  final rows = <String, SyncJson>{};
  for (final change in events) {
    applyDelta(rows, jsonDecode(jsonEncode(change)));
  }
  return rows;
}

void main() {
  final seed = makeDelta(null, initial(), 'origin')!;
  final base = replay([seed])['chat']!;
  final first = makeDelta(base, append(base, '手机'), 'a1')!;
  final second = makeDelta(base, append(base, '电脑'), 'b1')!;
  final removed = makeDelta(base, null, 'x1')!;
  final retryA = makeDelta(base, retry('版本 A'), 'a2')!;
  final retryB = makeDelta(base, retry('版本 B'), 'b2')!;

  test('追加只上传新增消息，重复拉取不重复添加，元数据与正文独立合并', () {
    expect(jsonEncode(first), isNot(contains('初始回答')));
    final pin = makeDelta(base, {...base, 'pinned': true}, 'p')!;
    final rename = makeDelta(base, {...base, 'customTitle': '新标题'}, 'r')!;
    final a = replay([seed, first, pin, rename, first]);
    expect(a, replay([seed, rename, pin, first]));
    expect(a.length, 1);
    final row = a['chat']!;
    expect(row['pinned'], true);
    expect(row['customTitle'], '新标题');
    expect(row['messages'], append(base, '手机')['messages']);
    expect(makeDelta(row, row, 'same'), isNull);
  });

  test('同时重命名按逻辑时钟和事件编号合并，保留后续显式修改', () {
    final a = makeDelta(base, {...base, 'customTitle': '甲'}, 'a')!;
    final b = makeDelta(base, {...base, 'customTitle': '乙'}, 'b')!;
    final rows = replay([seed, a, b]);
    expect(rows, replay([seed, b, a]));
    expect(rows['chat']!['customTitle'], '乙');
    final latest = makeDelta(rows['chat'], {...base, 'customTitle': '丙'}, '0')!;
    applyDelta(rows, latest);
    expect(rows['chat']!['customTitle'], '丙');
  });

  test('旧数据重复导入及字段顺序不同均去重，同步删除后不会复活', () {
    final same = makeDelta(null, {
      ...initial(),
      'messages': [
        {'text': '问题', 'role': 'user'},
        answer('初始回答'),
      ],
    }, 'other')!;
    expect(replay([seed, same]).length, 1);
    final result = replay([seed, removed, same]);
    expect(result.length, 1);
    expect(result['chat']!['deleted'], true);
    expect(makeDelta(result['chat'], null, 'noop'), isNull);
    final restore = makeDelta(result['chat'], initial(), 'restore')!;
    applyDelta(result, restore);
    expect(result['chat']!['messages'], initial()['messages']);
  });

  test('相同前缀与追加历史合并后，下一次编辑引用双方的父节点', () {
    final other = makeDelta(null, append(initial(), '离线'), 'other')!;
    final a = replay([seed, other]);
    expect(a.length, 1);
    final row = a['chat']!;
    expect(row['messages'], append(base, '离线')['messages']);
    final update = makeDelta(row, append(row, '下一条'), 'next')!;
    applyDelta(a, update);
    expect(a, replay([other, seed, update]));
    expect(a['chat']!['messages'], hasLength(6));
  });

  test('并行回复形成稳定分支，后续消息、重命名和删除只作用于对应分支', () {
    final a = replay([seed, first, second]);
    final b = replay([seed, second, first]);
    expect(a, b);
    expect(a.length, 2);
    final branch = a.keys.singleWhere((key) => key != 'chat');
    expect(a[branch]!['customTitle'], '测试（冲突副本）');
    final offline = replay([seed, second])['chat']!;
    final tips = List<String>.from(offline['tips']);
    expect(branchForTips(a, 'chat', tips), branch);
    final later = makeDelta(offline, append(offline, '电脑继续'), 'b3')!;
    applyDelta(a, later);
    expect(branchForTips(a, 'chat', tips), branch);
    expect(a, replay([seed, second, later, first]));
    expect(a[branch]!['messages'], append(offline, '电脑继续')['messages']);
    final renamed = makeDelta(a[branch], {
      ...a[branch]!,
      'customTitle': '另一个',
    }, 'r')!;
    applyDelta(a, renamed);
    expect(a[branch]!['customTitle'], '另一个');
    final update = makeDelta(a[branch], append(a[branch]!, '分支继续'), 'up')!;
    applyDelta(a, update);
    expect(a[branch]!['messages'], hasLength(8));
    final del = makeDelta(a[branch], null, 'del')!;
    applyDelta(a, del);
    expect(branchForTips(a, 'chat', tips), isNull);
    expect(a[branch]!['deleted'], true);
    expect(a['chat']!['messages'], append(base, '手机')['messages']);
    expect(a, replay([seed, second, first, later, renamed, update, del]));
  });

  test('两端并发删除后只有一个删除标记，重复导入不恢复已删除内容', () {
    final other = makeDelta(base, null, 'y')!;
    final rows = replay([seed, removed, other]);
    expect(rows, replay([seed, other, removed]));
    expect(rows.length, 1);
    expect(rows['chat']!['deleted'], true);
    applyDelta(rows, makeDelta(null, initial(), 'old')!);
    expect(rows['chat']!['deleted'], true);
  });

  test('快照校验会重放导入来源、附件引用及分支，拒绝视图和记录不一致', () {
    final imported = {
      ...initial(),
      'source': 'rikkahub',
      'messages': [
        {
          ...ask('附件'),
          'attachments': [
            {'name': 'a.png', 'hash': '001', 'mimeType': 'image/png'},
          ],
        },
      ],
    };
    final origin = makeDelta(null, imported, 'import')!;
    final row = replay([origin])['chat']!;
    final rows = replay([
      origin,
      makeDelta(row, append(row, '甲'), 'a')!,
      makeDelta(row, append(row, '乙'), 'b')!,
    ]);
    for (final entry in rows.values) {
      expect(entry['source'], 'rikkahub');
      expect(entry['messages'].first, imported['messages'].first);
    }
    validateSyncSnapshot(rows);
    final fork = rows.keys.singleWhere((key) => key != 'chat');
    final saved = rows.remove(fork)!;
    expect(() => validateSyncSnapshot(rows), throwsFormatException);
    rows[fork] = {...saved, 'customTitle': '被篡改'};
    expect(() => validateSyncSnapshot(rows), throwsFormatException);
    rows[fork] = saved;
    rows['chat']!['log']['a']['key'] = 'wrong';
    expect(() => validateSyncSnapshot(rows), throwsFormatException);
  });

  test('删除与新消息冲突时保留恢复副本，顺序无关且只恢复一次', () {
    final rows = replay([seed, removed, first, removed]);
    expect(rows, replay([seed, first, removed, first]));
    expect(rows['chat']!['deleted'], true);
    final recovered = rows.values.singleWhere((row) => row['deleted'] != true);
    expect(recovered['customTitle'], '测试（已恢复）');
    expect(recovered['messages'], append(base, '手机')['messages']);
    applyDelta(rows, makeDelta(recovered, null, 'del')!);
    expect(rows.values.every((row) => row['deleted'] == true), isTrue);
  });

  test('同时重新生成只保留一个对话，合并版本后仍可选择、续聊、再次重新生成', () {
    expect(jsonEncode(retryA), isNot(contains('初始回答')));
    final rows = replay([seed, retryA, retryB]);
    expect(rows, replay([seed, retryB, retryA]));
    expect(rows.length, 1);
    final row = rows['chat']!;
    final versions = [answer('初始回答'), answer('版本 A'), answer('版本 B')];
    expect(row['messages'].last['versions'], versions);
    final again = {
      ...row,
      'messages': [
        ask('问题'),
        {
          'selectedIndex': 3,
          'versions': [...versions, answer('版本 C')],
        },
      ],
    };
    final another = makeDelta(row, again, 'again')!;
    expect(jsonEncode(another), isNot(contains('版本 B')));
    expect(
      replay([seed, retryA, retryB, another])['chat']!['messages'],
      again['messages'],
    );
    final selected = {
      ...row,
      'messages': [
        ask('问题'),
        {'selectedIndex': 0, 'versions': versions},
      ],
    };
    final select = makeDelta(row, selected, 'select')!;
    expect(jsonEncode(select), isNot(contains('版本 A')));
    applyDelta(rows, select);
    expect(rows['chat']!['messages'], selected['messages']);
    final update = makeDelta(rows['chat'], append(selected, '续聊'), 'z')!;
    applyDelta(rows, update);
    expect(rows, replay([seed, retryB, retryA, select, update]));
    expect(rows['chat']!['messages'], append(selected, '续聊')['messages']);
  });

  test('使用不同版本继续聊天需要保留上下文，禁止将不同分支拼接到一起', () {
    final row = replay([seed, retryA])['chat']!;
    final later = makeDelta(row, append(row, '后续'), 'after')!;
    final rows = replay([seed, retryA, retryB, later]);
    expect(rows, replay([seed, retryB, retryA, later]));
    expect(rows.length, 2);
    expect(
      rows.values.map((row) => row['messages']),
      unorderedEquals([
        append(retry('版本 A'), '后续')['messages'],
        retry('版本 B')['messages'],
      ]),
    );
  });

  test('缺失父节点、畸形消息长度或编号冲突时拒绝变更，不修改原数据', () {
    final rows = replay([seed]);
    for (final malformed in [
      {
        ...first,
        'parents': ['unknown'],
      },
      {...first, 'length': -1},
      {...first, 'length': 1, 'append': []},
      {...first, 'event': 'origin'},
      {
        ...first,
        'fields': {'log': {}},
      },
      {
        ...first,
        'fields': {'extras': []},
      },
      {
        ...first,
        'append': ['invalid'],
      },
      {...first, 'length': null},
    ]) {
      expect(() => applyDelta(rows, malformed), throwsFormatException);
      expect(rows, replay([seed]));
    }
  });

  test('整批重放等同于逐条合并，错误不能使批次部分生效', () {
    final row = replay([seed, retryA, retryB])['chat']!;
    final next = makeDelta(row, append(row, '合并后继续'), 'later')!;
    final rows = <String, SyncJson>{};
    final events = [seed, first, retryA, second, retryB, next, first];
    applyDeltas(rows, events);
    validateSyncSnapshot(rows);
    expect(rows, replay([seed, retryB, retryA, next, first, second]));
    final before = jsonEncode(rows);
    final update = makeDelta(rows['chat'], null, 'new')!;
    expect(
      () => applyDeltas(rows, [
        update,
        {...first, 'event': 'later'},
      ]),
      throwsFormatException,
    );
    expect(jsonEncode(rows), before);
    expect(
      () => applyDeltas(rows, [
        update,
        {...seed, 'id': 'other'},
      ]),
      throwsFormatException,
    );
    expect(jsonEncode(rows), before);
  });
}
