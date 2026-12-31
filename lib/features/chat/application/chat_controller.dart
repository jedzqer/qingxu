import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../drawing/drawing.dart';
import '../../sync/sync_controller.dart';
import '../domain/chat_models.dart';
import '../domain/model_client.dart';
import '../domain/reply_content.dart';
import '../domain/web_search.dart';
import 'chat_engine.dart';
import 'history_import.dart';
import 'message_time.dart';

String _conversationId() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

class ChatController extends ChangeNotifier {
  ChatController(
    this._store,
    this._engine, {
    this.listModels,
    this.listDecisionModels,
    this.listVoiceModels,
    this.loadCapabilities,
    this.sync,
  });

  final ModelListLoader? listModels;
  final DecisionModelListLoader? listDecisionModels;
  final ModelListLoader? listVoiceModels;
  final ModelCapabilityLoader? loadCapabilities;
  final ChatStore _store;
  final SyncController? sync;
  final _branchChanges = StreamController<Map<String, String>>.broadcast(
    sync: true,
  );
  Stream<Map<String, String>> get branchChanges => _branchChanges.stream;
  final ChatEngine _engine;
  DrawingService? get drawing => _engine.drawing;
  final _rounds = <Map<String, int>>[];
  Map<String, Object?> get replyExtras =>
      _rounds.isEmpty ? const {} : {'toolRounds': List.unmodifiable(_rounds)};
  final _reply = StringBuffer();
  final _errors = <String, String>{};
  final _titleRequests = <ChatCancellation, String>{};
  bool isNaming(Conversation item) =>
      item.customTitle == null &&
      _titleRequests.entries.any((e) => e.value == item.id && !e.key.isStopped);
  ApiSettings _settings = const ApiSettings();
  List<Conversation> _conversations = const [];
  String? _selectedId;
  String? _generatingId;
  final _seen = <(String, String)>{};
  Future<void>? _savingReads;
  ChatCancellation? _request;
  bool _usingTool = false;
  bool _searching = false;
  SearchResults? _searchResults;
  // Only the newly generated reply in the open conversation can load images
  // automatically. Never reauthorize requests by reopening a saved reply.
  SearchResults? _freshImages;
  bool _writing = false;
  bool _disposed = false;
  bool _loading = true;
  String? _loadError;

  ApiSettings get settings => _settings;
  List<Conversation> get conversations => _conversations;
  String? get selectedId => _selectedId;
  String? get generatingId => _generatingId;
  bool hasUnreadReply(Conversation item) {
    if (item.id == selectedId) return false;
    final at = item.unreadReplyAt;
    return item.id == generatingId ||
        at != null && !_seen.contains((item.id, at));
  }

  bool get loading => _loading;
  bool get loadFailed => _loadError != null;
  String? get loadError => _loadError;
  bool get needsOnboarding =>
      !loading &&
      !loadFailed &&
      !_settings.onboardingCompleted &&
      _conversations.isEmpty &&
      !_settings.hasDecisionModels &&
      !_settings.hasVoiceModels &&
      !_settings.hasDrawingModels &&
      !_settings.isConfigured;
  bool get busy => loading || loadFailed || _writing || _request != null;
  bool get generating => _request != null;
  bool get stopping => _request?.isStopped ?? false;
  bool get generatingHere =>
      _generatingId != null && _generatingId == _selectedId;
  bool get usingTool => generatingHere && _usingTool;
  bool get searching => generatingHere && _searching;
  SearchResults? get searchResults => generatingHere ? _searchResults : null;
  bool autoLoadImagesFor(SearchResults? results) =>
      results != null && identical(results, _freshImages);
  String get partialReply => generatingHere ? _reply.toString() : '';
  ModelTurn? _partialTurn;
  ModelTurn? get partialTurn => generatingHere ? _partialTurn : null;
  String? get responseError => _errors[_selectedId];

  Conversation? get selected {
    for (final conversation in _conversations) {
      if (conversation.id == _selectedId) return conversation;
    }
    return null;
  }

  Future<void> load() async {
    if (_writing || generating) return;
    _loading = true;
    _notify();
    try {
      if (_savingReads != null) await _savingReads;
      final settings = await _store.readSettings();
      _conversations = List.unmodifiable(await _store.readConversations());
      _markSelectedRead();
      _settings = settings;
      _loadError = null;
    } on UnsupportedStorageVersion catch (error) {
      _loadError = error.message;
    } catch (_) {
      _loadError = '未能读取本地数据。';
    } finally {
      _loading = false;
      _notify();
    }
    if (!loadFailed && !_disposed && sync != null) unawaited(sync!.start(this));
  }

  // The network transfer can run alongside generation. Only committing the
  // merged rows shares the same short write lock as local history edits.
  Future<void> commitSync(
    Future<({List<Conversation>? history, Map<String, String> redirects})>
    Function()
    commit,
  ) async {
    if (busy || _disposed) throw StateError('会话正在使用中。');
    _writing = true;
    _notify();
    try {
      if (_savingReads != null) await _savingReads;
      final result = await commit();
      final history = result.history;
      if (history == null) return;
      _conversations = history;
      _selectedId = result.redirects[_selectedId] ?? _selectedId;
      if (selected == null) _selectedId = null;
      if (result.redirects.isNotEmpty && !_disposed) {
        final seen = _seen.toList();
        _seen.clear();
        for (final (id, at) in seen) {
          _seen.add((result.redirects[id] ?? id, at));
        }
        final oldErrors = {..._errors};
        _errors.clear();
        for (final entry in oldErrors.entries) {
          _errors[result.redirects[entry.key] ?? entry.key] = entry.value;
        }
        _branchChanges.add(result.redirects);
      }
      _markSelectedRead();
    } finally {
      _writing = false;
      _notify();
    }
  }

  void select(String? conversationId) {
    if (conversationId != _selectedId) _freshImages = null;
    _selectedId = conversationId;
    _markSelectedRead();
    _notify();
  }

  void _markSelectedRead() {
    if (_selectedId == null) return;
    final item = selected;
    final at = item?.unreadReplyAt;
    if (at != null) _seen.add((item!.id, at));
  }

  // A receipt can be followed immediately by another selection or a send.
  // Serialize database revisions without disabling the composer on selection.
  Future<void> _writeHistory(List<Conversation> history) async {
    if (_savingReads != null) await _savingReads;
    await _store.writeConversations(history);
  }

  Future<void> _saveReads(List<Conversation> history) async {
    try {
      await _writeHistory(history);
      sync?.changed();
    } catch (_) {
      // Keep the in-memory receipt. The next history write includes it again.
    }
  }

  // Never persist an in-progress retry or replace a newer incoming reply
  // with the one visible when the user first opened this conversation.
  void _flushReads() {
    final next = _conversations.toList();
    var changed = false;
    for (final (i, item) in _conversations.indexed) {
      if (_seen.contains((item.id, item.unreadReplyAt))) {
        next[i] = item.copyWith(unreadReply: false);
        changed = true;
      }
    }
    _seen.clear();
    if (!changed) return;
    _conversations = List.unmodifiable(next);
    _savingReads = _saveReads(_conversations);
  }

  Future<bool> completeOnboarding() =>
      saveSettings(_settings.copyWith(onboardingCompleted: true));

  Future<bool> saveSearchSettings({
    required String apiKey,
    required bool enabled,
    bool? imageSearchEnabled,
    bool? autoLoadImages,
  }) => saveSettings(
    _settings.copyWith(
      tavilyApiKey: apiKey.trim(),
      searchEnabled: enabled,
      imageSearchEnabled: imageSearchEnabled,
      autoLoadSearchImages: apiKey.trim().isEmpty ? false : autoLoadImages,
    ),
  );

  Future<bool> saveSettings(ApiSettings settings) async {
    if (busy) return false;
    if (settings.validateTavilyKey(settings.tavilyApiKey) != null) return false;
    _writing = true;
    _notify();
    try {
      if (settings.isConfigured ||
          settings.hasDecisionModels ||
          settings.hasVoiceModels ||
          settings.hasDrawingModels ||
          _settings.onboardingCompleted) {
        settings = settings.copyWith(onboardingCompleted: true);
      }
      await _store.writeSettings(settings);
      if (!_sameTitleModel(_settings.titleProfile, settings.titleProfile)) {
        for (final request in _titleRequests.keys) {
          request.stop();
        }
      }
      _settings = settings;
      if (!settings.canSearchImages || !settings.autoLoadSearchImages) {
        _freshImages = null;
      }
      return true;
    } catch (_) {
      return false;
    } finally {
      _writing = false;
      _notify();
    }
  }

  Future<int> importConversations(List<Conversation> incoming) async =>
      (await importHistory(incoming)).added;

  Future<HistoryImport> importHistory(List<Conversation> incoming) async {
    if (busy) throw StateError('当前无法导入对话。');
    final result = mergeHistory(_conversations, incoming);
    if (result.added + result.updated == 0) return result;
    _writing = true;
    _notify();
    try {
      await _writeHistory(result.history);
      _conversations = result.history;
      sync?.changed();
      return result;
    } finally {
      _writing = false;
      _notify();
    }
  }

  Future<int> importProfiles(List<ApiProfile> incoming) async =>
      (await importModels(incoming)).added;

  Future<({int added, int updated})> importModels(
    List<ApiProfile> incoming,
  ) async {
    if (busy) throw StateError('当前无法导入配置。');
    (ApiFormat, Uri, String) identity(
      ApiFormat format,
      String url,
      String model,
    ) {
      final base = url.trim().replaceFirst(RegExp(r'/+$'), '');
      final suffix = switch (format) {
        ApiFormat.chatCompletions => '/chat/completions',
        ApiFormat.responses => '/responses',
        ApiFormat.anthropic => '/messages',
        ApiFormat.gemini => '',
      };
      final endpoint = base.endsWith(suffix) ? base : '$base$suffix';
      return (format, Uri.parse(endpoint), model.trim());
    }

    final current = _settings.isConfigured
        ? identity(_settings.format, _settings.baseUrl, _settings.model)
        : null;
    final profiles = _settings.profiles.toList();
    final existing = {
      for (final (i, item) in profiles.indexed)
        identity(item.format, item.baseUrl, item.model): i,
    };
    final providers = {
      for (final item in profiles)
        (item.name, item.format, item.baseUrl, item.apiKey): item,
    };
    final seen = <(ApiFormat, Uri, String)>{};
    var capabilities = _settings.capabilities;
    var updated = 0;
    final added = <ApiProfile>[];
    for (final item in incoming) {
      if (!ApiSettings.isValidBaseUrl(item.baseUrl) ||
          _settings.hasSearchKey && item.apiKey == _settings.tavilyApiKey ||
          item.model.trim().isEmpty ||
          RegExp(r'[^!-~]').hasMatch(item.apiKey)) {
        continue;
      }
      final key = identity(item.format, item.baseUrl, item.model);
      if (!seen.add(key)) continue;
      final index = existing[key];
      if (index != null || key == current) {
        // Upgrade only entries saved before capability flags existed. Never
        // overwrite user choices, credentials, or provider permissions.
        var changed = false;
        if (index != null && profiles[index].capabilities.legacy) {
          profiles[index] = profiles[index].copyWith(
            capabilities: item.capabilities,
          );
          changed = true;
        }
        if (key == current && capabilities.legacy) {
          capabilities = item.capabilities;
          changed = true;
        }
        if (changed) updated++;
        continue;
      }
      final provider =
          providers[(item.name, item.format, item.baseUrl, item.apiKey)];
      added.add(
        provider == null ? item : item.copyWith(enabled: provider.enabled),
      );
    }
    if (added.isEmpty && updated == 0) return (added: 0, updated: 0);
    final active = _settings.isConfigured
        ? null
        : added
              .where((item) => item.enabled && item.kind == ModelKind.chat)
              .firstOrNull;
    final next = _settings.copyWith(
      format: active?.format,
      capabilities: active?.capabilities ?? capabilities,
      profiles: List.unmodifiable([...profiles, ...added]),
      baseUrl: active?.baseUrl,
      model: active?.model,
      apiKey: active?.apiKey,
    );
    if (!await saveSettings(next)) throw StateError('无法将配置写入系统安全存储。');
    return (added: added.length, updated: updated);
  }

  Future<bool> rename(String id, String title) async {
    final name = title.trim();
    if (name.isEmpty) return false;
    return _edit(id, (item) => item.copyWith(customTitle: name));
  }

  Future<bool> togglePin(String id) =>
      _edit(id, (item) => item.copyWith(pinned: !item.pinned));

  final _imageScopes = <String, Object>{};
  Object imageCacheScope(String id) => _imageScopes[id] ??= Object();

  Future<bool> delete(String id) async {
    final removed = await _edit(id, (_) => null);
    if (removed) _imageScopes.remove(id);
    return removed;
  }

  Future<bool> selectVersion(String id, int index, int version) async {
    final item = selected;
    if (busy || item == null || item.id != id || index < 0) return false;
    final message = item.messages.elementAtOrNull(index);
    if (message == null || version < 0 || version >= message.versions.length) {
      return false;
    }
    final changed = item.messages.toList();
    changed[index] = ChatMessage.fromVersions(
      message.versions,
      version,
      versionExtras: message.versionExtras,
    );
    final saved = await _edit(id, (item) => item.withMessages(changed));
    if (saved) _freshImages = null;
    if (saved && _errors.remove(id) != null) _notify();
    return saved;
  }

  // A branch owns its selection and all further turns independently. Return
  // its id so the page can switch drafts only after storage succeeds.
  Future<String?> duplicate(String id, {int? through}) async {
    final item = selected;
    if (busy ||
        item == null ||
        item.id != id ||
        through != null && (through < 0 || through >= item.messages.length)) {
      return null;
    }
    final now = DateTime.now();
    final copy = Conversation(
      id: _conversationId(),
      messages: through == null
          ? item.messages
          : item.messages.take(through + 1),
      customTitle: '${through == null ? '副本' : '分支'} · ${item.title}',
      createdAtMs: now.millisecondsSinceEpoch,
      updatedAtMs: now.millisecondsSinceEpoch,
    );
    _writing = true;
    _notify();
    try {
      final next = List<Conversation>.unmodifiable([copy, ..._conversations]);
      await _writeHistory(next);
      _conversations = next;
      sync?.changed();
      return copy.id;
    } catch (_) {
      return null;
    } finally {
      _writing = false;
      _notify();
    }
  }

  Future<bool> _edit(
    String id,
    Conversation? Function(Conversation) update,
  ) async {
    if (busy) return false;
    final index = _conversations.indexWhere((item) => item.id == id);
    if (index < 0) return false;
    final item = update(_conversations[index]);
    final next = _conversations.toList();
    if (item == null) {
      next.removeAt(index);
    } else {
      next[index] = item;
    }
    _writing = true;
    _notify();
    try {
      await _writeHistory(next);
      _conversations = List.unmodifiable(next);
      sync?.changed();
      if (item == null) {
        _errors.remove(id);
        if (_selectedId == id) _selectedId = null;
      }
      return true;
    } catch (_) {
      return false;
    } finally {
      _writing = false;
      _notify();
    }
  }

  bool send(String input, {List<ChatAttachment> attachments = const []}) =>
      _send(input.trim(), attachments: attachments);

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
      lines.add('${i + 1}. ${labels.join('、')}');
    }
    return _send(
      lines.join('\n'),
      answer: (block: block, selections: selections),
    );
  }

  bool _send(
    String text, {
    List<ChatAttachment> attachments = const [],
    ({int block, List<List<int>> selections})? answer,
  }) {
    if (busy ||
        !_settings.isConfigured ||
        text.isEmpty && attachments.isEmpty) {
      return false;
    }
    final current = selected;
    final now = DateTime.now();
    final message = ChatMessage(
      MessageRole.user,
      text,
      attachments: List.unmodifiable(attachments),
      answer: answer,
      createdAt: now.toUtc().toIso8601String(),
      timeContextOffsetMinutes: messageTimeOffset(
        current?.messages ?? const [],
        _settings.preferences,
        now,
        now.timeZoneOffset.inMinutes,
      ),
    );
    final conversation = current == null
        ? Conversation(
            id: _conversationId(),
            createdAtMs: now.millisecondsSinceEpoch,
            updatedAtMs: now.millisecondsSinceEpoch,
            messages: [message],
          )
        : current.copyWith(
            messages: [...current.messages, message],
            updatedAtMs: now.millisecondsSinceEpoch,
          );
    _selectedId = conversation.id;
    unawaited(_generate(conversation, attachments: message.attachments));
    return true;
  }

  void retry({bool includeAttachments = false}) {
    final conversation = selected;
    if (busy || !_settings.isConfigured || conversation == null) return;
    final messages = conversation.messages;
    if (messages.isEmpty) return;
    final replaceReply = messages.last.role == MessageRole.assistant;
    final history = replaceReply
        ? messages.take(messages.length - 1)
        : messages;
    final prompt = history.lastOrNull;
    final attachments = includeAttachments && prompt?.role == MessageRole.user
        ? prompt!.attachments
        : const <ChatAttachment>[];
    unawaited(
      _generate(
        conversation.withMessages(history),
        attachments: attachments,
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
    required List<ChatAttachment> attachments,
    Conversation? previous,
  }) async {
    final request = ChatCancellation();
    var compactedTurns = 0;
    TokenUsage? usage;
    ModelTurn? modelTurn;
    final id = conversation.id;
    _request = request;
    _generatingId = id;
    _freshImages = null;
    _searching = false;
    _errors.remove(id);
    _reply.clear();
    _putFirst(conversation);
    _notify();

    try {
      if (previous == null) await _writeHistory(_conversations);
      request.check();
      await _engine.generate(
        settings: _settings,
        history: conversation.messages,
        reservedImageOffset: previous == null
            ? 0
            : ConversationImages(previous.messages).offset,
        conversationId: id,
        onCompleted: (counts, turn) {
          usage = counts;
          modelTurn = turn;
        },
        attachments: attachments,
        cancellation: request,
        onContextCompacted: (count) => compactedTurns = count,
        onSearchActivity: (active) {
          if (_searching == active) return;
          _searching = active;
          _notify();
        },
        onSearchResults: (results) {
          _searchResults = results;
          if (_settings.canSearchImages &&
              _settings.autoLoadSearchImages &&
              generatingHere) {
            _freshImages = results;
          }
          _notify();
        },
        onText: (text) {
          _reply.write(text);
          _notify();
        },
        onToolRound: (searches, tools) {
          if (searches + tools == 0) return;
          if (_rounds.lastOrNull?['offset'] == _reply.length) {
            final previousRound = _rounds.removeLast();
            searches += previousRound['searches']!;
            tools += previousRound['tools']!;
          }
          _rounds.add({
            'offset': _reply.length,
            'searches': searches,
            'tools': tools,
          });
        },
        onToolResults: (turn) => _partialTurn = turn,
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
      // A drawing may have completed before the first text token arrived.
      var text = _reply.toString();
      final results = _searchResults;
      if (text.trim().isEmpty && results != null) {
        text = [
          for (final (i, image) in results.images.indexed)
            if (image.drawingId != null)
              '![生成图片](image://${results.imageOffset + i + 1})',
        ].join('\n\n');
      }
      _reply.clear();
      _partialTurn = null;
      if (request.isStopped || _errors.containsKey(id) || text.trim().isEmpty) {
        _freshImages = null;
      }
      if (previous != null && (request.isStopped || _errors.containsKey(id))) {
        _putFirst(previous);
      } else if (text.trim().isNotEmpty) {
        final now = DateTime.now().toUtc();
        final reply = ChatMessage(
          MessageRole.assistant,
          text,
          createdAt: now.toIso8601String(),
          modelId: _settings.model,
          compactedTurns: compactedTurns,
          usage: usage,
          modelTurn: modelTurn,
          extras: replyExtras,
          search: _searchResults,
          interrupted: request.isStopped || _errors.containsKey(id),
        );
        final prior = previous?.messages.last.versions;
        _putFirst(
          conversation.copyWith(
            updatedAtMs: now.millisecondsSinceEpoch,
            unreadReply: !generatingHere,
            messages: [
              ...conversation.messages,
              prior == null
                  ? reply
                  : ChatMessage.fromVersions(
                      [...prior, reply],
                      prior.length,
                      versionExtras: previous!.messages.last.versionExtras,
                    ),
            ],
          ),
        );
        _notify();
        try {
          await _writeHistory(_conversations);
          sync?.changed(upload: !reply.interrupted);
          final profile = _settings.titleProfile;
          if (profile != null &&
              !reply.interrupted &&
              previous == null &&
              conversation.customTitle == null &&
              conversation.messages.length == 1 &&
              conversation.messages.first.text.trim().isNotEmpty) {
            unawaited(_nameConversation(conversation, profile));
          }
        } catch (_) {
          _errors[id] = '无法保存回复。回复仍可在当前窗口复制。';
        }
      } else if (previous != null) {
        _putFirst(previous);
      } else {
        sync?.changed(upload: false);
      }
      _usingTool = false;
      _searching = false;
      _rounds.clear();
      _searchResults = null;
      _generatingId = null;
      _request = null;
      _notify();
    }
  }

  bool _sameTitleModel(ApiProfile? a, ApiProfile? b) =>
      a?.baseUrl == b?.baseUrl &&
      a?.format == b?.format &&
      a?.model == b?.model &&
      a?.apiKey == b?.apiKey;

  Future<void> _nameConversation(
    Conversation original,
    ApiProfile profile,
  ) async {
    if (_disposed) return;
    final request = ChatCancellation();
    _titleRequests[request] = original.id;
    try {
      final question = original.messages.first.text;
      final title = await _engine.generateTitle(profile, question, request);
      if (title == null || _disposed || request.isStopped) return;
      // Another chat may be generating. Apply the result to the latest
      // revision only when normal history edits are safe again.
      while (busy && !_disposed) {
        final ready = Completer<void>();
        void checkReady() {
          if (busy) return;
          removeListener(checkReady);
          ready.complete();
        }

        addListener(checkReady);
        await ready.future;
      }
      if (_disposed ||
          request.isStopped ||
          !_sameTitleModel(profile, _settings.titleProfile)) {
        return;
      }
      final current = _conversations
          .where((c) => c.id == original.id)
          .firstOrNull;
      if (current == null ||
          current.customTitle != null ||
          current.messages.firstOrNull?.text != question) {
        return;
      }
      await rename(current.id, title);
    } catch (_) {
      // The question remains the title if the optional model is unavailable.
    } finally {
      _titleRequests.remove(request);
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
    if (_seen.isNotEmpty && !busy) _flushReads();
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final request in _titleRequests.keys) {
      request.stop();
    }
    unawaited(_branchChanges.close());
    sync?.dispose();
    _request?.stop();
    super.dispose();
  }
}
