import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu/features/chat/data/openai_chat_client.dart';
import 'package:qingxu/features/chat/domain/chat_models.dart';
import 'package:qingxu/features/chat/domain/model_providers.dart';
import 'package:qingxu/features/voice/echo_filter.dart';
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
  test('长时间播放后跟踪跨帧的反相回声，播放停止后参考音频过期', () {
    final filter = EchoFilter();
    final random = math.Random(17);
    final samples = Int16List.fromList(
      List.generate(480 * 80, (_) => random.nextInt(12000) - 6000),
    );
    late Uint8List echo;
    for (var start = 0; start < samples.length; start += 480) {
      filter.played(Uint8List.view(samples.buffer, start * 2, 960));
      if (start < 2400) continue;
      echo = Int16List.fromList(
        List.generate(480, (i) => -samples[start - 2073 + i]),
      ).buffer.asUint8List();
      expect(filter.filter(echo).every((v) => v == 0), isTrue);
    }
    filter.filter(Uint8List(24000));
    expect(filter.filter(echo), echo);
  });
  testWidgets('播放中滤掉延迟衰减的回声，保留同时说话和独立人声', (tester) async {
    final socket = _Socket();
    final call = VoiceSession(connect: (_) async => socket);
    addTearDown(call.dispose);
    final random = math.Random(7);
    final reference = Int16List.fromList(
      List.generate(2400, (_) => random.nextInt(12000) - 6000),
    );
    final user = Int16List.fromList(
      List.generate(480, (_) => random.nextInt(4000) - 2000),
    );
    Uint8List? input;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('qingxu/voice'),
      (request) async => switch (request.method) {
        'permission' => true,
        'read' => input,
        'write' => (request.arguments as Uint8List).length,
        _ => null,
      },
    );
    await call.start(profile);
    socket.emit('response.output_audio.delta', {
      'delta': base64Encode(reference.buffer.asUint8List()),
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(call.speaking, isTrue);
    Future<Int16List> capture(Int16List frame) async {
      input = frame.buffer.asUint8List();
      await tester.pump(const Duration(milliseconds: 20));
      return Int16List.view(base64Decode(socket.sent.last['audio']).buffer);
    }

    final echo = Int16List.fromList(
      List.generate(480, (i) => reference[i + 73] ~/ 2),
    );
    final filtered = await capture(echo);
    expect(filtered.every((s) => s.abs() < 5), isTrue);
    final mixed = Int16List.fromList(
      List.generate(480, (i) => user[i] + reference[i + 553] ~/ 2),
    );
    final result = await capture(mixed);
    final error =
        List.generate(
          480,
          (i) => (result[i] - user[i]).abs(),
        ).reduce((a, b) => a + b) /
        480;
    expect(error, lessThan(180));
    expect(await capture(user), user);
    call.stop();
  });
  for (final strict in [true, false]) {
    testWidgets('一次提问后，外放回声不会触发第二、第三次回复，强防回声 $strict', (tester) async {
      final socket = _Socket();
      final call = VoiceSession(
        connect: (_) async => socket,
        strictEchoProtection: strict,
      );
      addTearDown(call.dispose);
      final silence = Uint8List(960);
      final voice = Uint8List.fromList(List.filled(960, 28));
      var input = voice;
      var plays = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('qingxu/voice'),
        (request) async {
          if (request.method == 'permission') return true;
          if (request.method == 'read') {
            final frame = input;
            input = silence;
            return frame;
          }
          if (request.method == 'write') {
            plays++;
            input = request.arguments as Uint8List;
            return input.length;
          }
          return null;
        },
      );
      await call.start(profile);
      for (var tick = 0; tick < 6; tick++) {
        await tester.pump(const Duration(milliseconds: 20));
        if (tick == 0) expect(call.inputLevel.value, greaterThan(.5));
        final sent = socket.sent.last;
        if (sent['type'] == 'input_audio_buffer.append' &&
            sent['audio'] != base64Encode(silence)) {
          socket.emit('response.output_audio.delta', {
            'response_id': 'reply-$tick',
            'delta': base64Encode(voice),
          });
          await tester.pump();
        }
      }
      expect(plays, 1);
      if (strict) expect(call.inputLevel.value, 0);
      expect(call.outputLevel.value, greaterThan(.5));
      await tester.pump(const Duration(milliseconds: 500));
      input = voice;
      await tester.pump(const Duration(milliseconds: 20));
      expect(socket.sent.last['audio'], base64Encode(voice));
      call.stop();
    });
  }
  testWidgets('重复的音频事件只播放一次，相同内容的新事件照常播放', (tester) async {
    final socket = _Socket();
    final call = VoiceSession(connect: (_) async => socket);
    addTearDown(call.dispose);
    var plays = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('qingxu/voice'),
      (request) async {
        if (request.method == 'permission') return true;
        if (request.method == 'write') {
          plays++;
          return 2;
        }
        return null;
      },
    );
    await call.start(profile);
    for (final event in ['a', 'a', 'b']) {
      socket.emit('response.output_audio.delta', {
        'event_id': event,
        'response_id': 'one',
        'delta': 'AQI=',
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(plays, 2);
    call.interrupt();
    expect(call.inputBlocked, isFalse);
    expect(call.outputLevel.value, 0);
    socket.emit('response.output_audio.delta', {
      'response_id': 'one',
      'delta': 'AQI=',
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(plays, 2);
    call.stop();
  });
  testWidgets('实时通话传输 PCM，更新并校正字幕，静音、打断与挂断', (tester) async {
    final socket = _Socket();
    final call = VoiceSession(
      connect: (_) async => socket,
      strictEchoProtection: false,
    );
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
    await tester.pump(const Duration(milliseconds: 20));
    expect(socket.sent.last['audio'], 'AQI=');
    expect(call.inputLevel.value, greaterThan(0));
    call.toggleMute();
    expect(call.inputLevel.value, 0);
    socket.emit('response.output_audio_transcript.done', {'transcript': '语音。'});
    await tester.pump(const Duration(milliseconds: 20));
    expect(socket.sent.last['audio'], 'AAA=');
    expect(call.caption, '语音。');
    call.toggleMute();
    socket.emit('input_audio_buffer.speech_started');
    socket.emit('response.output_audio.delta', {
      'response_id': 'a',
      'delta': 'AQI=',
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(call.speaking, isFalse);
    expect(call.speechDetected, isTrue);
    socket.emit('input_audio_buffer.speech_stopped');
    await tester.pump();
    expect(call.speechDetected, isFalse);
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
