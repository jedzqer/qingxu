import 'dart:async';

import 'package:flutter/widgets.dart';

import 'app/qingxu_app.dart';
import 'features/chat/application/chat_controller.dart';
import 'features/chat/application/chat_engine.dart';
import 'features/chat/data/backup_picker.dart';
import 'features/chat/data/local_chat_store.dart';
import 'features/chat/data/model_capabilities.dart';
import 'features/chat/data/openai_chat_client.dart';
import 'features/chat/data/tavily_search.dart';
import 'features/drawing/drawing.dart';
import 'features/sync/sync_controller.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final store = LocalChatStore();
  final chat = ChatController(
    store,
    ChatEngine(
      const OpenAiChatClient(),
      const [],
      search: const TavilySearchClient(),
      drawing: const DrawingService(),
    ),
    listModels: fetchProviderModels,
    listDecisionModels: fetchOpenRouterDecisionModels,
    listVoiceModels: fetchOpenRouterVoiceModels,
    sync: SyncController(store),
    loadCapabilities: fetchModelCapabilities,
  );
  runApp(
    QingxuApp(chat: chat, showOnboarding: true, pickBackup: pickRikkaHubBackup),
  );
  unawaited(chat.load());
}
