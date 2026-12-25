import 'dart:async';

import 'package:flutter/foundation.dart';

import '../domain/chat_models.dart';
import '../domain/model_client.dart';
import '../domain/reply_content.dart';
import 'chat_engine.dart';

class ChatController extends ChangeNotifier {
  ChatController(this._store, this._engine);

  final ChatStore _store;
  final ChatEngine _engine;
  final _reply = StringBuffer();
  final _errors = <String, String>{};
  ApiSettings _settings = const ApiSettings();
  List<Conversation> _conversations = const [];
  String? _selectedId;
  String? _generatingId;
  ChatCancellation? _request;
  bool _usingTool = false;
  bool _writing = false;
  bool _disposed = false;
  bool _loading = true;
  bool _loadFailed = false;

  ApiSettings get settings => _settings;
  List<Conversation> get conversations => _conversations;
  String? get selectedId => _selectedId;
  bool get loading => _loading;
  bool get loadFailed => _loadFailed;
  bool get busy => _writing || _request != null;
  bool get generating => _request != null;
  bool get stopping => _request?.isStopped ?? false;
  bool get generatingHere =>
      _generatingId != null && _generatingId == _selectedId;
  bool get usingTool => generatingHere && _usingTool;
  String get partialReply => generatingHere ? _reply.toString() : '';
  String? get responseError => _errors[_selectedId];

  Conversation? get selected {
    for (final conversation in _conversations) {
      if (conversation.id == _selectedId) return conversation;
    }
    return null;
  }

  Future<void> load() async {
    _loading = true;
    _notify();
    try {
      _settings = await _store.readSettings();
      _conversations = List.unmodifiable(await _store.readConversations());
      _loadFailed = false;
    } catch (_) {
      _loadFailed = true;
    } finally {
      _loading = false;
      _notify();
    }
  }

  void select(String? conversationId) {
    _selectedId = conversationId;
    _notify();
  }

  Future<bool> saveSettings(ApiSettings settings) async {
    if (busy) return false;
    _writing = true;
    _notify();
    try {
      await _store.writeSettings(settings);
      _settings = settings;
      return true;
    } catch (_) {
      return false;
    } finally {
      _writing = false;
      _notify();
    }
  }

  Future<bool> delete(String id) async {
    if (busy) return false;
    _writing = true;
    _notify();
    try {
      final remaining = _conversations.where((item) => item.id != id).toList();
      await _store.writeConversations(remaining);
      _conversations = List.unmodifiable(remaining);
      _errors.remove(id);
      if (_selectedId == id) _selectedId = null;
      return true;
    } catch (_) {
      return false;
    } finally {
      _writing = false;
      _notify();
    }
  }

  bool send(String input) => _send(ChatMessage(MessageRole.user, input.trim()));

  bool submitChoices(ChatMessage source, int block, List<Set<int>> choices) {
    if (selected?.messages.lastOrNull != source ||
        source.interrupted ||
        block < 0) {
      return false;
    }
    final form = parseReply(source.text).elementAtOrNull(block);
    if (form is! QuestionBlock || choices.length != form.questions.length) {
      return false;
    }
    final lines = <String>[];
    final selections = [for (final row in choices) row.toList()..sort()];
    for (final (i, indices) in selections.indexed) {
      if (indices.isEmpty) continue;
      final question = form.questions[i];
      if (!question.multiple && indices.length > 1) return false;
      if (indices.first < 0 || indices.last >= question.options.length) {
        return false;
      }
      final labels = indices.map((index) => question.options[index]);
      lines.add('${question.title} ${labels.join('、')}');
    }
    return _send(
      ChatMessage(
        MessageRole.user,
        lines.join('\n'),
        answer: (block: block, selections: selections),
      ),
    );
  }

  bool _send(ChatMessage message) {
    if (busy || !_settings.isConfigured || message.text.isEmpty) return false;
    final current = selected;
    final conversation = Conversation(
      id: current?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
      messages: [...?current?.messages, message],
    );
    _selectedId = conversation.id;
    unawaited(_generate(conversation));
    return true;
  }

  void retry() {
    final conversation = selected;
    if (busy || !_settings.isConfigured || conversation == null) return;
    final messages = conversation.messages;
    if (messages.isEmpty) return;
    final replaceReply = messages.last.role == MessageRole.assistant;
    final history = replaceReply
        ? messages.take(messages.length - 1)
        : messages;
    unawaited(
      _generate(
        conversation.withMessages(history),
        previous: replaceReply ? conversation : null,
      ),
    );
  }

  void stop() {
    _request?.stop();
    _notify();
  }

  Future<void> _generate(
    Conversation conversation, {
    Conversation? previous,
  }) async {
    final request = ChatCancellation();
    final id = conversation.id;
    _request = request;
    _generatingId = id;
    _errors.remove(id);
    _reply.clear();
    _putFirst(conversation);
    _notify();

    try {
      if (previous == null) await _store.writeConversations(_conversations);
      request.check();
      await _engine.generate(
        settings: _settings,
        history: conversation.messages,
        cancellation: request,
        onText: (text) {
          _reply.write(text);
          _notify();
        },
        onToolActivity: (active) {
          _usingTool = active;
          _notify();
        },
      );
    } on RequestStopped {
      // Keep any text received before the user stopped the request.
    } on ChatException catch (error) {
      if (!request.isStopped) _errors[id] = error.message;
    } catch (_) {
      if (!request.isStopped) _errors[id] = '未能完成请求，请检查本地存储后重试。';
    } finally {
      final text = _reply.toString();
      _reply.clear();
      if (previous != null && (request.isStopped || _errors.containsKey(id))) {
        _putFirst(previous);
      } else if (text.trim().isNotEmpty) {
        _putFirst(
          conversation.withMessages([
            ...conversation.messages,
            ChatMessage(
              MessageRole.assistant,
              text,
              interrupted: request.isStopped || _errors.containsKey(id),
            ),
          ]),
        );
        _notify();
        try {
          await _store.writeConversations(_conversations);
        } catch (_) {
          _errors[id] = '无法保存回复。回复仍可在当前窗口复制。';
        }
      } else if (previous != null) {
        _putFirst(previous);
      }
      _usingTool = false;
      _generatingId = null;
      _request = null;
      _notify();
    }
  }

  void _putFirst(Conversation conversation) {
    _conversations = List.unmodifiable([
      conversation,
      ..._conversations.where((item) => item.id != conversation.id),
    ]);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _request?.stop();
    super.dispose();
  }
}
