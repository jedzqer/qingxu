import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu/features/chat/data/local_chat_store.dart';
import 'package:qingxu/features/chat/domain/chat_models.dart';
import 'package:qingxu/features/chat/domain/model_providers.dart';
import 'package:qingxu/features/decision/data/local_decision_store.dart';
import 'package:qingxu/features/decision/data/openrouter_decision_client.dart';
import 'package:qingxu/features/decision/domain/decision.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final photo = ChatAttachment(
    name: 'scene.png',
    mimeType: 'image/png',
    bytes: Uint8List.fromList([1, 2, 3]),
  );
  const draft = DecisionDraft(
    mode: DecisionMode.multi,
    question: ' 带什么？ ',
    situation: ' 周末爬山 ',
    items: [
      (id: 1, label: '外套', when: '冷', whenNot: '热'),
      (id: 2, label: '水', when: '', whenNot: ''),
    ],
  );

  test('构造三个模式的 Decisions 请求并解析概率', () {
    final multi = draft.copyWith(photos: [photo]);
    final request = decisionRequest(multi, defaultDecisionModel);
    expect(request['model'], defaultDecisionModel);
    expect(request['state'], [
      '周末爬山',
      {
        'type': 'image_url',
        'image_url': {'url': 'data:image/png;base64,AQID'},
      },
    ]);
    final questions = request['questions'] as Map;
    expect(questions['o0'], {
      'type': 'noul',
      'instructions': '带什么？\n该选项是否适用：外套',
      'criteria': {'true': '冷', 'false': '热'},
    });
    expect((questions['o1'] as Map)['criteria'], {
      'true': '水 适用',
      'false': '水 不适用',
    });
    expect(
      decisionResults(multi, {
        'answers': {
          'o0': {'type': 'noul', 'noul': .8},
          'o1': {'type': 'noul', 'noul': .9},
        },
      }).results,
      [(label: '外套', probability: .8), (label: '水', probability: .9)],
    );

    final choice = draft.copyWith(mode: DecisionMode.choice);
    expect(decisionRequest(choice, defaultDecisionModel)['questions'], {
      'answer': {
        'type': 'choice',
        'instructions': '带什么？',
        'criteria': {'外套': '冷', '水': '水'},
      },
    });
    expect(
      decisionResults(choice, {
        'answers': {
          'answer': {'type': 'choice', 'choice': '水', 'confidence': .6},
        },
      }).results,
      [(label: '外套', probability: 0.0), (label: '水', probability: .6)],
    );
    expect(
      decisionResults(choice, {
        'answers': {
          'answer': {
            'type': 'choice',
            'choice': '水',
            'probabilities': {'外套': .3, '水': .7},
          },
        },
      }).results,
      [(label: '外套', probability: .3), (label: '水', probability: .7)],
    );

    const yesno = DecisionDraft(question: '今天出门吗？', no: '在家');
    expect(decisionRequest(yesno, defaultDecisionModel)['questions'], {
      'answer': {
        'type': 'noul',
        'instructions': '今天出门吗？',
        'criteria': {'true': 'yes', 'false': '在家'},
      },
    });
    expect(
      decisionResults(yesno, {
        'answers': {
          'answer': {'type': 'noul', 'noul': .75},
        },
      }).results,
      [(label: 'yes', probability: .75), (label: '在家', probability: .25)],
    );
    expect(
      () => decisionResults(yesno, {
        'answers': {
          'answer': {'type': 'refusal'},
        },
      }),
      throwsException,
    );
    expect(
      () => decisionResults(yesno, {
        'answers': {
          'answer': {'type': 'noul', 'noul': 2},
        },
      }),
      throwsException,
    );
  });

  test('评分类问题按等级顺序提交，概率可缺省', () {
    final scored = draft.copyWith(mode: DecisionMode.score);
    expect(decisionRequest(scored, defaultDecisionModel)['questions'], {
      'answer': {
        'type': 'score',
        'instructions': '带什么？',
        'criteria': ['外套：冷', '水'],
      },
    });
    final outcome = decisionResults(scored, {
      'answers': {
        'answer': {
          'type': 'score',
          'score': 0.7,
          'probabilities': {'1': 0.7, '0': 0.3},
        },
      },
    });
    expect(outcome.score, 0.7);
    expect(outcome.results, [
      (label: '外套', probability: 0.3),
      (label: '水', probability: 0.7),
    ]);
    final scoreOnly = decisionResults(scored, {
      'answers': {
        'answer': {'type': 'score', 'score': 1},
      },
    });
    expect(scoreOnly.score, 1);
    expect(scoreOnly.results, isEmpty);
    expect(
      () => decisionResults(scored, {
        'answers': {
          'answer': {'type': 'score', 'score': 2},
        },
      }),
      throwsException,
    );
  });

  test('决策历史按新到旧，连同图片保存并可单删、清空', () async {
    final directory = await Directory.systemTemp.createTemp(
      'qingxu-decisions-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final store = LocalDecisionStore(directory: directory.path);
    expect(await store.list(), isEmpty);
    const results = [
      (label: '外套', probability: .8),
      (label: '水', probability: .9),
    ];
    await store.save(
      draft.copyWith(photos: [photo]),
      const DecisionOutcome(results),
    );
    await store.save(
      draft.copyWith(question: '第二次', mode: DecisionMode.score),
      const DecisionOutcome([], score: 0.9),
    );
    final reopened = LocalDecisionStore(directory: directory.path);
    final summaries = await reopened.list();
    expect(summaries.map((entry) => entry.question), ['第二次', draft.question]);
    final id = summaries.last.id;
    expect(summaries.last.photoCount, 1);
    final restored = (await reopened.read(id))!;
    expect(restored.draft.mode, DecisionMode.multi);
    expect(restored.draft.situation, draft.situation);
    expect(restored.draft.items, draft.items);
    expect(restored.outcome.results, results);
    expect(restored.outcome.score, isNull);
    final scored = (await reopened.read(summaries.first.id))!;
    expect(scored.draft.mode, DecisionMode.score);
    expect(scored.outcome.score, 0.9);
    expect(scored.outcome.results, isEmpty);
    await reopened.delete(id);
    expect(await reopened.read(id), isNull);
    expect(restored.draft.photos.single.bytes, photo.bytes);
    expect((await reopened.list()).single.question, '第二次');
    await reopened.clear();
    expect(await reopened.list(), isEmpty);
  });

  test('旧配置默认是聊天模型，安全存储保留决策模型类型', () async {
    FlutterSecureStorage.setMockInitialValues({
      'qingxu.api.v1':
          '''{"baseUrl":"https://openrouter.ai/api/v1","model":"chat",
        "apiKey":"fixture","profiles":[{"name":"OpenRouter","baseUrl":"https://openrouter.ai/api/v1",
        "model":"chat","apiKey":"fixture"}]}''',
    });
    final store = LocalChatStore();
    final settings = await store.readSettings();
    expect(settings.profiles.single.kind, ModelKind.chat);
    final catalog = ModelCatalog(settings);
    final provider = catalog.providers.single;
    final mixed = ModelProvider(
      name: provider.name,
      baseUrl: provider.baseUrl,
      format: provider.format,
      apiKey: provider.apiKey,
      enabled: true,
      models: {
        ...provider.models,
        defaultDecisionModel: const ModelCapabilities(
          decisionImageInput: false,
        ),
      },
      decisionModels: const {defaultDecisionModel},
    );
    await store.writeSettings(catalog.update(provider, mixed));
    final read = await store.readSettings();
    expect(read.model, 'chat');
    expect(
      read.profiles.where((profile) => profile.canDecide).single.model,
      defaultDecisionModel,
    );
    final restored = ModelCatalog(read);
    expect(restored.providers.single.chatModels, ['chat']);
    expect(
      restored
          .providers
          .single
          .models[defaultDecisionModel]!
          .decisionImageInput,
      isFalse,
    );
    expect(
      () => restored.choose(restored.providers.single, defaultDecisionModel),
      throwsArgumentError,
    );
    expect(
      restored
          .update(restored.providers.single, mixed.withEnabled(false))
          .profiles
          .where((profile) => profile.canDecide),
      isEmpty,
    );
    expect(
      ApiProfile.isOpenRouterEndpoint(
        'https://openrouter.ai.example.test/api/v1',
      ),
      isFalse,
    );
  });
}
