part of 'openai_chat_client.dart';

// Provider events carry cumulative snapshots, sometimes split across events
// (Claude message_start and message_delta). Sum requests only in ChatEngine.
class _UsageReader {
  final _counts = <String, int>{};
  ApiFormat? _format;
  int? _responseCacheHits;

  void add(ApiFormat format, Map<String, dynamic> data) {
    _format = format;
    final envelope = switch (format) {
      ApiFormat.responses => data['response'],
      ApiFormat.anthropic => data['message'],
      _ => null,
    };
    final usage =
        data['usageMetadata'] ??
        data['usage'] ??
        (envelope is Map ? envelope['usage'] : null);
    if (usage is! Map) return;
    void read(Map values) {
      for (final entry in values.entries) {
        final value = entry.value;
        if (value is int && value >= 0) _counts[entry.key as String] = value;
      }
    }

    if (format == ApiFormat.responses) {
      // Gateways can report the same cumulative hits in both schemas,
      // leaving zero placeholders in unused fields. Never sum aliases.
      for (final snapshot in [
        data['usage'],
        if (envelope is Map) envelope['usage'],
      ]) {
        if (snapshot is! Map) continue;
        read(snapshot);
        final input = snapshot['input_tokens_details'];
        final prompt = snapshot['prompt_tokens_details'];
        for (final hits in [
          if (input is Map) input['cached_tokens'],
          if (prompt is Map) prompt['cached_tokens'],
          snapshot['cached_tokens'],
          snapshot['prompt_cache_hit_tokens'],
          snapshot['cache_read_input_tokens'],
        ]) {
          if (hits is int && hits > (_responseCacheHits ?? -1)) {
            _responseCacheHits = hits;
          }
        }
      }
      return;
    }
    read(usage);
    final details =
        usage['prompt_tokens_details'] ?? usage['input_tokens_details'];
    if (details is Map) read(details);
  }

  TokenUsage? get result {
    final c = _counts;
    int? input, output, cached;
    switch (_format) {
      case ApiFormat.chatCompletions:
        cached = c['prompt_cache_hit_tokens'] ?? c['cached_tokens'];
        input = c['prompt_tokens'];
        final miss = c['prompt_cache_miss_tokens'];
        if (cached != null && miss != null) input ??= cached + miss;
        output = c['completion_tokens'];
      case ApiFormat.responses:
        input = c['input_tokens'] ?? c['prompt_tokens'];
        output = c['output_tokens'] ?? c['completion_tokens'];
        cached = _responseCacheHits;
      case ApiFormat.anthropic:
        cached = c['cache_read_input_tokens'];
        if (c['input_tokens'] case final normal?) {
          input =
              normal + (cached ?? 0) + (c['cache_creation_input_tokens'] ?? 0);
        }
        output = c['output_tokens'];
      case ApiFormat.gemini:
        cached = c['cachedContentTokenCount'];
        if (c['promptTokenCount'] case final prompt?) {
          input = prompt + (c['toolUsePromptTokenCount'] ?? 0);
        }
        if (c['candidatesTokenCount'] case final generated?) {
          output = generated + (c['thoughtsTokenCount'] ?? 0);
        } else if (c['totalTokenCount'] case final total?) {
          if (input != null && total >= input) output = total - input;
        }
      case null:
        return null;
    }
    if (input == null && output == null && cached == null) return null;
    return TokenUsage(
      inputTokens: input,
      outputTokens: output,
      cachedTokens: cached,
    );
  }
}
