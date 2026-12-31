import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../chat/domain/chat_models.dart';

const _format = {'type': 'audio/pcm', 'rate': 24000};
const _setup = {
  'type': 'session.update',
  'session': {
    'type': 'realtime',
    'output_modalities': ['audio'],
    'audio': {
      'input': {
        'format': _format,
        'turn_detection': {'type': 'server_vad'},
      },
      'output': {'format': _format},
    },
  },
};

Future<WebSocket> _connect(ApiProfile profile) => WebSocket.connect(
  Uri(
    scheme: 'wss',
    host: 'openrouter.ai',
    path: '/api/alpha/realtime',
    queryParameters: {'model': profile.model},
  ).toString(),
  headers: {HttpHeaders.authorizationHeader: 'Bearer ${profile.apiKey}'},
);

/// A single foreground call. No microphone data or captions go to chat storage.
class VoiceSession extends ChangeNotifier {
  VoiceSession({this.connect = _connect});
  final Future<WebSocket> Function(ApiProfile) connect;
  static const _audio = MethodChannel('qingxu/voice');
  final _pending = Queue<Uint8List>();
  int _bytes = 0;
  WebSocket? _socket;
  Timer? _timeout;
  Timer? _pump;
  Timer? _tail;
  bool _transferring = false;
  bool _started = false;
  bool closed = false;
  bool ready = false;
  bool muted = false;
  bool speaking = false;
  String? error;
  String caption = '';
  String? _reply;
  String? _interrupted;
  bool _nextReply = true;

  Future<void> start(ApiProfile profile) async {
    if (closed || _started) return;
    _started = true;
    if (!profile.canTalk) return _fail('请检查语音模型和 OpenRouter 密钥。');
    try {
      final allowed = await _audio.invokeMethod<bool>('permission');
      if (closed) return;
      if (allowed != true) return _fail('请在系统设置中允许轻叙使用麦克风。');
      _timeout = Timer(
        const Duration(seconds: 20),
        () => _fail('连接超时，请检查网络与实时模型权限。'),
      );
      final socket = await connect(profile);
      if (closed) {
        unawaited(socket.close());
        return;
      }
      _socket = socket;
      socket.pingInterval = const Duration(seconds: 20);
      socket.listen(
        _receive,
        onError: (_) => _fail('连接中断，请重新开始对话。'),
        onDone: () => _fail('语音连接已关闭。'),
      );
      socket.add(jsonEncode(_setup));
      await _audio.invokeMethod<void>('start');
      if (closed) return;
      _timeout?.cancel();
      ready = true;
      _pump = Timer.periodic(
        const Duration(milliseconds: 20),
        (_) => _transfer(),
      );
      notifyListeners();
    } on PlatformException {
      _deviceError();
    } catch (_) {
      _fail('无法连接，请检查网络、模型 ID 和密钥的 Global 实时访问权限。');
    }
  }

  void toggleMute() {
    muted = !muted;
    notifyListeners();
  }

  // The device accepts only the bytes it can play soon. Keep the remainder
  // here so an interruption can discard it without blocking microphone reads.
  Future<void> _transfer() async {
    if (closed || _transferring) return;
    _transferring = true;
    try {
      final input = await _audio.invokeMethod<Uint8List>('read');
      if (closed) return;
      if (input != null && input.isNotEmpty) {
        _socket!.add(
          jsonEncode({
            'type': 'input_audio_buffer.append',
            'audio': base64Encode(muted ? Uint8List(input.length) : input),
          }),
        );
      }
      if (_pending.isEmpty) return;
      final chunk = _pending.first;
      final count = await _audio.invokeMethod<int>(
        'write',
        Uint8List.sublistView(chunk, 0, chunk.length.clamp(0, 4800)),
      );
      if (closed ||
          _pending.isEmpty ||
          !identical(_pending.first, chunk) ||
          count == 0) {
        return;
      }
      _pending.removeFirst();
      _bytes -= count!;
      if (count < chunk.length) {
        _pending.addFirst(Uint8List.sublistView(chunk, count));
      }
      if (!speaking) {
        speaking = true;
        notifyListeners();
      }
      _tail?.cancel();
      _tail = Timer(const Duration(milliseconds: 120), () {
        speaking = false;
        notifyListeners();
      });
    } catch (_) {
      _deviceError();
    } finally {
      _transferring = false;
    }
  }

  void _receive(dynamic message) {
    if (closed) return;
    try {
      final event = jsonDecode(message as String) as Map;
      final type = event['type'];
      final response = event['response'] as Map?;
      final id = (event['response_id'] ?? response?['id']) as String?;
      if (id != null && id == _interrupted) return;
      switch (type) {
        case 'error':
          if (event['error']?['code'] != 'session_option_ignored') {
            _fail('语音服务拒绝了请求，请检查模型兼容性、额度和权限。');
          }
          return;
        case 'input_audio_buffer.speech_started':
          _interrupted = _reply;
          _pending.clear();
          _bytes = 0;
          _tail?.cancel();
          speaking = false;
          if (ready) {
            unawaited(
              _audio
                  .invokeMethod<void>('flush')
                  .catchError((_) => _deviceError()),
            );
          }
          notifyListeners();
          return;
        case 'response.created':
          _reply = id;
          _nextReply = true;
          return;
        case 'response.done':
          if (response?['status'] == 'failed') {
            _fail('模型回复失败，请检查实时语音服务。');
            return;
          }
          final output = response?['output'];
          if (output is List) {
            final text = StringBuffer();
            for (final item in output.whereType<Map>()) {
              if (item['role'] != 'assistant' || item['content'] is! List) {
                continue;
              }
              for (final part in (item['content'] as List).whereType<Map>()) {
                text.write(part['transcript'] ?? part['text'] ?? '');
              }
            }
            if (text.isNotEmpty) {
              caption = text.toString();
              notifyListeners();
            }
          }
          _nextReply = true;
          return;
      }
      if (!const {
        'response.output_audio.delta',
        'response.audio.delta',
        'response.output_audio_transcript.delta',
        'response.audio_transcript.delta',
        'response.output_text.delta',
        'response.text.delta',
        'response.output_audio_transcript.done',
        'response.audio_transcript.done',
        'response.output_text.done',
        'response.text.done',
      }.contains(type)) {
        return;
      }
      if (_nextReply || (id != null && id != _reply)) {
        _reply = id ?? _reply;
        _nextReply = false;
        caption = '';
        notifyListeners();
      }
      if (type == 'response.output_audio.delta' ||
          type == 'response.audio.delta') {
        final bytes = base64Decode(event['delta'] as String);
        if (bytes.isEmpty) return;
        _bytes += bytes.length;
        if (bytes.length.isOdd || _bytes > 48000 * 120) {
          return _fail('音频格式异常或缓冲过长，请重新开始。');
        }
        _pending.add(bytes);
        return;
      }
      if (event['delta'] case final String delta) {
        caption += delta;
      } else {
        caption = event['transcript'] ?? event['text'] ?? caption;
      }
      notifyListeners();
    } catch (_) {
      _fail('无法读取实时语音数据。');
    }
  }

  void _deviceError() => _fail('无法使用音频设备，请检查麦克风权限和扬声器。');
  void _fail(String message) {
    if (closed) return;
    error = message;
    stop();
  }

  void stop() {
    if (closed) return;
    closed = true;
    ready = false;
    speaking = false;
    _timeout?.cancel();
    _pump?.cancel();
    _tail?.cancel();
    _pending.clear();
    unawaited(_socket?.close());
    unawaited(_audio.invokeMethod<void>('stop').catchError((_) {}));
    notifyListeners();
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
