import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu/features/chat/data/openai_chat_client.dart';
import 'package:qingxu/features/chat/domain/chat_models.dart';
import 'package:qingxu/features/chat/domain/model_providers.dart';
import 'package:qingxu/features/voice/voice_session.dart';

class _Socket extends Fake implements WebSocket {
  final events = StreamController<String>();
  final sent = <Map>[];
  @override
  set pingInterval(Duration? value) {}
  @override
  void add(dynamic data) => sent.add(jsonDecode(data as String) as Map);
  @override
  StreamSubscription<dynamic> listen(
    void Function(dynamic)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => events.stream.listen(onData, onDone: onDone);
  @override
  Future<void> close([int? code, String? reason]) => events.close();
  void emit(String type, [Map<String, Object> fields = const {}]) =>
      events.add(jsonEncode({'type': type, ...fields}));
}

void main() {
  const profile = ApiProfile(
    name: 'OpenRouter',
    baseUrl: 'https://openrouter.ai/api/v1',
    model: 'sample/voice',
    apiKey: 'fixture',
    kind: ModelKind.voice,
  );
  test('语音目录只显示兼容的双向音频模型，语音模型独立于聊天', () {
    const row = {
      'input_modalities': [
        {'type': 'audio'},
      ],
      'output_modalities': [
        {'type': 'audio'},
      ],
      'endpoints': [
        {'event_schema': 'openai_realtime'},
      ],
    };
    expect(supportsRealtimeVoice(row), isTrue);
    for (final key in row.keys) {
      expect(supportsRealtimeVoice({...row, key: []}), isFalse);
    }
    final provider = ModelCatalog(const ApiSettings(profiles: [profile]))
        .providers
        .single;
    expect(provider.chatModels, isEmpty);
    expect(provider.profiles.single.canTalk, isTrue);
    expect(provider.withEnabled(false).profiles.single.canTalk, isFalse);
  });
  testWidgets('实时通话传输 PCM，更新并校正字幕，静音、打断与挂断', (tester) async {
    final socket = _Socket();
    final call = VoiceSession(connect: (_) async => socket);
    final methods = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('qingxu/voice'),
      (request) async {
        methods.add(request.method);
        return switch (request.method) {
          'permission' => true,
          'read' => Uint8List.fromList([1, 2]),
          'write' => (request.arguments as Uint8List).length,
          _ => null,
        };
      },
    );
    await call.start(profile);
    expect(socket.sent.first['type'], 'session.update');
    socket.emit('response.output_audio.delta', {
      'response_id': 'a',
      'delta': 'AQI=',
    });
    socket.emit('response.output_audio_transcript.delta', {'delta': '语'});
    socket.emit('response.output_audio_transcript.delta', {'delta': '音'});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(call.speaking, isTrue);
    expect(call.caption, '语音');
    expect(socket.sent.last['audio'], 'AQI=');
    call.toggleMute();
    socket.emit('response.output_audio_transcript.done', {'transcript': '语音。'});
    await tester.pump(const Duration(milliseconds: 20));
    expect(socket.sent.last['audio'], 'AAA=');
    expect(call.caption, '语音。');
    socket.emit('input_audio_buffer.speech_started');
    socket.emit('response.output_audio.delta', {
      'response_id': 'a',
      'delta': 'AQI=',
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(call.speaking, isFalse);
    expect(methods.last, 'read');
    expect(methods, contains('flush'));
    socket.emit('response.output_text.delta', {
      'response_id': 'b',
      'delta': '新回复',
    });
    await tester.pump();
    expect(call.caption, '新回复');
    call.dispose();
    await tester.pump();
    expect(methods.last, 'stop');
  });
}
