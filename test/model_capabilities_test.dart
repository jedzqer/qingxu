import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu/features/chat/data/local_chat_store.dart';
import 'package:qingxu/features/chat/data/model_capabilities.dart';
import 'package:qingxu/features/chat/domain/chat_models.dart';
import 'package:qingxu/features/chat/domain/model_client.dart';
import 'package:qingxu/features/chat/domain/model_providers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('预设识别官方端点，拒绝自定义主机、路径、凭据和同名前缀', () {
    for (final preset in ProviderPreset.all) {
      expect(ProviderPreset.forEndpoint(preset.baseUrl), same(preset));
    }
    expect(
      ProviderPreset.forEndpoint('https://api.deepseek.com')?.id,
      'deepseek',
    );
    expect(
      ProviderPreset.forEndpoint('https://api.openai.com/v1/responses/')?.id,
      'openai',
    );
    for (final url in [
      'https://api.openai.com.invalid/v1',
      'https://api.openai.com/v1/custom',
      'https://user@api.openai.com/v1',
      'https://api.openai.com:8080/v1',
      'http://api.openai.com/v1',
      'https://api.openai.com/v1?test',
      ApiSettings.demoUrl,
    ]) {
      expect(ProviderPreset.forEndpoint(url), isNull);
    }
  });

  test('按供应商和模型 ID 精确匹配，仅读取显式能力和有效限额', () {
    final catalog = parseModelCatalog({
      'openai': {
        'id': 'openai',
        'api': 'https://unknown.invalid',
        'models': {
          'sample': {
            'id': 'sample',
            'modalities': {
              'input': ['image'],
            },
            'reasoning': true,
            'reasoning_options': [
              {'type': 'toggle'},
              {
                'type': 'effort',
                'values': ['low', 'high', 'max', 'unexpected', 'high'],
              },
            ],
            'tool_call': true,
            'limit': {'context': 8192, 'input': 6144, 'output': 2048},
          },
          'other': {'id': 'sample'},
        },
      },
      'google': {
        'id': 'google',
        'models': {
          'sample': {
            'id': 'sample',
            'modalities': {
              'output': ['image'],
            },
            'attachment': true,
            'tool_call': 'true',
            'limit': {'context': -1, 'input': 1.5, 'output': 100000001},
          },
        },
      },
      'deepseek': {
        'id': 'openai',
        'models': {
          'sample': {'id': 'sample'},
        },
      },
    });
    expect(catalog.keys, unorderedEquals(['openai', 'google']));
    expect(catalog['openai']!.keys, ['sample']);
    final sample = catalog['openai']!['sample']!;
    expect(sample.vision && sample.reasoning && sample.tools, isTrue);
    expect(sample.thinkingEnabled, isTrue);
    expect(sample.efforts, [
      ThinkingEffort.low,
      ThinkingEffort.high,
      ThinkingEffort.max,
    ]);
    final manual = sample.copyWith(
      thinkingEnabled: false,
      manualEfforts: true,
      efforts: [ThinkingEffort.high],
    );
    expect(manual.supplement(sample).thinkingEnabled, isFalse);
    expect(manual.supplement(sample).efforts, [ThinkingEffort.high]);
    expect(sample.contextLength, 8192);
    expect(sample.maxInputTokens, 6144);
    expect(sample.maxOutputTokens, 2048);
    final invalid = catalog['google']!['sample']!;
    expect(invalid.vision || invalid.tools || invalid.reasoning, isFalse);
    expect(invalid.contextLength, isNull);
    expect(invalid.maxInputTokens, isNull);
    expect(invalid.maxOutputTokens, isNull);
    expect(() => parseModelCatalog([]), throwsFormatException);
    expect(() => parseModelCatalog({}), throwsFormatException);
  });

  test('按地址、上游和完整 ID 匹配，同名冲突时保留原设置', () {
    const original = ModelCapabilities(contextLength: 8000);
    const gateway = ModelCapabilities(contextLength: 4000);
    const catalog = {
      'proxy': {'gpt-test': gateway, 'shared': gateway, 'same': original},
      'openai': {'gpt-test': original, 'shared': original, 'same': original},
    };
    expect(catalog.lookup('gpt-test', provider: 'proxy'), gateway);
    expect(catalog.lookup('gpt-test'), original);
    expect(catalog.lookup('openai/shared'), original);
    expect(catalog.lookup('shared'), isNull);
    expect(catalog.lookup('same'), original);
    expect(catalog.lookup('gpt-test-extra'), isNull);
  });

  test('相似候选保留型号差异，优先原厂和指定渠道', () {
    const caps = ModelCapabilities();
    final index = CapabilitySuggestions(const {
      'abc': {'gpt-4o': caps},
      'openai': {'gpt-4o': caps},
      'proxy': {'vendor/claude-sonnet-4.5': caps},
    });
    expect(
      index.forModel('渠道/GPT_4o-2024-11-20:free').first.provider,
      'openai',
    );
    expect(index.forModel('gpt-4o', provider: 'abc').first.provider, 'abc');
    expect(
      index.forModel('claude-sonnet-4-5-thinking').single.provider,
      'proxy',
    );
    expect(index.forModel('gpt-4o-mini'), isEmpty);
  });

  test('取消后不下载目录', () async {
    await expectLater(
      fetchModelCapabilities(ChatCancellation()..stop()),
      throwsA(isA<RequestStopped>()),
    );
  });

  test('补全不覆盖限额和偏好，安全存储读回与模型切换不丢失字段', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final store = LocalChatStore();
    final model =
        const ModelCapabilities(
          reasoning: true,
          thinkingEnabled: true,
          manualEfforts: true,
          efforts: [ThinkingEffort.low, ThinkingEffort.max],
          effort: ThinkingEffort.max,
          maxInputTokens: 6000,
          extras: {'futureFlag': true},
        ).supplement(
          const ModelCapabilities(
            tools: true,
            contextLength: 8192,
            maxInputTokens: 6144,
            maxOutputTokens: 2048,
          ),
        );
    final provider = ModelProvider(
      name: '测试',
      format: ApiFormat.chatCompletions,
      baseUrl: ApiSettings.demoUrl,
      apiKey: '',
      models: {'alpha': model, 'beta': const ModelCapabilities()},
      enabled: true,
      toolsEnabled: false,
    );
    final settings = ModelCatalog(const ApiSettings()).update(null, provider);
    await store.writeSettings(settings);
    final restored = await store.readSettings();
    final catalog = ModelCatalog(restored);
    final other = ModelCatalog(catalog.choose(catalog.current!, 'beta'));
    expect(other.settings.capabilities.contextLength, isNull);
    final active = other.choose(other.current!, 'alpha');
    expect(active.canUseTools, isFalse);
    expect(active.useThinking, isTrue);
    expect(active.thinkingLevel, ThinkingEffort.max);
    expect(active.capabilities.manualEfforts, isTrue);
    for (final capabilities in [
      restored.capabilities,
      restored.profiles.first.capabilities,
      active.capabilities,
    ]) {
      expect(capabilities.extras, {'futureFlag': true});
      expect(capabilities.contextLength, 8192);
      expect(capabilities.maxInputTokens, 6000);
      expect(capabilities.maxOutputTokens, 2048);
    }
  });
}
