import 'dart:convert';
import 'dart:io';

import '../../chat/domain/chat_models.dart';
import '../../chat/domain/model_client.dart';
import '../domain/decision.dart';

class OpenRouterDecisionClient implements DecisionClient {
  const OpenRouterDecisionClient();

  static final _endpoint = Uri.https('openrouter.ai', '/api/v1/decisions');
  static const _timeout = Duration(seconds: 90);

  @override
  Future<DecisionOutcome> decide(
    DecisionDraft draft,
    ApiProfile profile,
  ) async {
    if (!profile.canDecide) {
      throw const ChatException('请选择已启用的 OpenRouter 决策模型。');
    }
    if (profile.capabilities.decisionImageInput == false &&
        draft.photos.isNotEmpty) {
      throw const ChatException('所选决策模型不支持图片，请换用支持图片的模型或移除图片。');
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.postUrl(_endpoint);
      request.followRedirects = false;
      request.headers.contentType = ContentType.json;
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer ${profile.apiKey}',
      );
      request.add(
        utf8.encode(jsonEncode(decisionRequest(draft, profile.model))),
      );
      final response = await request.close().timeout(_timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ChatException(switch (response.statusCode) {
          401 || 403 => 'OpenRouter 未授权，请检查决策模型设置中的 API 密钥。',
          402 => 'OpenRouter 余额不足，请检查账户。',
          429 => 'OpenRouter 请求过多，请稍后重试。',
          _ => 'OpenRouter 决策请求失败（HTTP ${response.statusCode}）。请检查模型和输入后重试。',
        });
      }
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(_timeout);
      return decisionResults(draft, jsonDecode(body));
    } on FormatException {
      throw _invalidResponse;
    } finally {
      client.close(force: true);
    }
  }
}

Map<String, Object?> decisionRequest(DecisionDraft draft, String model) {
  final question = draft.question.trim();
  final situation = draft.situation.trim();
  final text = situation.isEmpty ? '(未提供情景)' : situation;
  final labels = draft.labels;
  Map<String, Object?> noul(String instructions, String yes, String no) => {
    'type': 'noul',
    'instructions': instructions,
    'criteria': {'true': yes, 'false': no},
  };
  final questions = switch (draft.mode) {
    DecisionMode.yesno => {'answer': noul(question, labels[0], labels[1])},
    DecisionMode.choice => {
      'answer': {
        'type': 'choice',
        'instructions': question,
        'criteria': {
          for (final item in draft.namedItems)
            item.label.trim(): _defaultText(item.when, item.label.trim()),
        },
      },
    },
    DecisionMode.multi => {
      for (final (index, item) in draft.namedItems.indexed)
        'o$index': noul(
          '$question\n该选项是否适用：${item.label.trim()}',
          _defaultText(item.when, '${item.label.trim()} 适用'),
          _defaultText(item.whenNot, '${item.label.trim()} 不适用'),
        ),
    },
    DecisionMode.score => {
      'answer': {
        'type': 'score',
        'instructions': question,
        'criteria': [
          for (final item in draft.namedItems)
            item.when.trim().isEmpty
                ? item.label.trim()
                : '${item.label.trim()}：${item.when.trim()}',
        ],
      },
    },
  };
  return {
    'model': model.trim(),
    'state': draft.photos.isEmpty
        ? text
        : [
            text,
            for (final photo in draft.photos)
              {
                'type': 'image_url',
                'image_url': {
                  'url':
                      'data:${photo.mimeType};base64,${base64Encode(photo.bytes!)}',
                },
              },
          ],
    'questions': questions,
  };
}

String _defaultText(String value, String fallback) {
  final text = value.trim();
  return text.isEmpty ? fallback : text;
}

const _invalidResponse = ChatException('模型返回了意料之外的决策结果。');

DecisionOutcome decisionResults(DecisionDraft draft, Object? body) {
  if (body is! Map || body['answers'] is! Map) throw _invalidResponse;
  final answers = body['answers'] as Map;
  Map answer(String key, String type) {
    final value = answers[key];
    if (value is Map && value['type'] == 'refusal') {
      throw const ChatException('决策模型拒绝回答这个问题。');
    }
    if (value is! Map || value['type'] != type) throw _invalidResponse;
    return value;
  }

  double probability(Object? value) {
    if (value is! num || !value.isFinite || value < 0 || value > 1) {
      throw _invalidResponse;
    }
    return value.toDouble();
  }

  final labels = draft.labels;
  switch (draft.mode) {
    case DecisionMode.yesno:
      final yes = probability(answer('answer', 'noul')['noul']);
      return DecisionOutcome([
        (label: labels[0], probability: yes),
        (label: labels[1], probability: 1 - yes),
      ]);
    case DecisionMode.choice:
      final result = answer('answer', 'choice');
      final choice = result['choice'];
      final values =
          result['probabilities'] ?? {choice: result['confidence'] ?? 1};
      if (values is! Map || !labels.contains(choice)) throw _invalidResponse;
      return DecisionOutcome([
        for (final label in labels)
          (label: label, probability: probability(values[label] ?? 0)),
      ]);
    case DecisionMode.multi:
      return DecisionOutcome([
        for (final (index, label) in labels.indexed)
          (
            label: label,
            probability: probability(answer('o$index', 'noul')['noul']),
          ),
      ]);
    case DecisionMode.score:
      final result = answer('answer', 'score');
      final score = result['score'];
      if (score is! num ||
          !score.isFinite ||
          score < 0 ||
          score > labels.length - 1) {
        throw _invalidResponse;
      }
      final values = result['probabilities'] ?? const {};
      if (values is! Map) throw _invalidResponse;
      return DecisionOutcome([
        for (final (index, label) in labels.indexed)
          if (values.containsKey('$index'))
            (label: label, probability: probability(values['$index'])),
      ], score: score.toDouble());
  }
}
