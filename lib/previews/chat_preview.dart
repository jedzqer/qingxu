import 'package:flutter/widgets.dart';
import 'package:flutter/widget_previews.dart';

import '../app/qingxu_app.dart';
import '../features/chat/application/chat_controller.dart';
import '../features/chat/application/chat_engine.dart';
import '../features/chat/data/reading_sample.dart';
import '../features/chat/data/openai_chat_client.dart' show fetchProviderModels;
import '../features/chat/domain/chat_models.dart';
import '../features/chat/domain/model_client.dart';

@Preview(name: '轻叙 · 手机 390 × 844', size: Size(390, 844))
Widget phoneChatPreview() => const _ChatPreview();

@Preview(name: '轻叙 · 桌面聊天', size: Size(1100, 760))
Widget desktopChatPreview() => const _ChatPreview();

class _ChatPreview extends StatefulWidget {
  const _ChatPreview();

  @override
  State<_ChatPreview> createState() => _ChatPreviewState();
}

class _ChatPreviewState extends State<_ChatPreview> {
  final chat = ChatController(
    _PreviewStore(),
    ChatEngine(_PreviewModel(), const []),
    listModels: (settings, cancellation) {
      if (settings.baseUrl != ApiSettings.demoUrl) {
        throw const ChatException('预览中仅支持离线测试地址。');
      }
      return fetchProviderModels(settings, cancellation);
    },
  );

  @override
  void initState() {
    super.initState();
    chat.select(_PreviewStore.sample.id);
    chat.load();
  }

  @override
  void dispose() {
    chat.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => QingxuApp(chat: chat);
}

class _PreviewStore implements ChatStore {
  static final sample = Conversation(
    id: 'sample',
    messages: const [
      ChatMessage(MessageRole.user, '周末想去湖边散步，带些什么好？'),
      ChatMessage(MessageRole.assistant, readingSample),
    ],
  );
  var _history = [sample];
  var _settings = const ApiSettings(
    baseUrl: ApiSettings.demoUrl,
    model: 'mock',
  );

  @override
  Future<ApiSettings> readSettings() async => _settings;
  @override
  Future<List<Conversation>> readConversations() async => _history;
  @override
  Future<void> writeSettings(ApiSettings settings) async {
    _settings = settings;
  }

  @override
  Future<void> writeConversations(List<Conversation> conversations) async {
    _history = conversations;
  }
}

class _PreviewModel implements ModelClient {
  @override
  Future<ModelReply> complete({
    required ApiSettings settings,
    required List<ModelMessage> messages,
    required List<ToolDefinition> tools,
    required ChatCancellation cancellation,
    required void Function(String delta) onText,
  }) async {
    const walk = '''清晨六点，第一班渡船刚刚离岸。码头边的小店开着半扇门，老板把一摞白瓷碗摆在窗台上，热气沿着玻璃慢慢往上爬。沿湖的小路还没有人，只有几只水鸟在浅滩上来回踱步。

从这里往北走，大约十五分钟就能到达旧灯塔。路分成两条，一条穿过松林，另一条贴着水面。我选了靠水的那条，因为昨晚下过雨，石板之间的小水洼里还映着一片片蓝天。

**沿途值得停下来的地方**

- 木桥中央可以听到水流拍打桥墩的声音。站一会儿，等风停下来，远山的倒影会重新连在一起。
- 旧书亭旁边有一排长椅，适合歇脚。书亭的主人每天都会在黑板上写一句从旧书里读到的话。
- 走到芦苇荡尽头，回头看，刚才经过的灯塔只剩下一点白色。

下午，云层渐渐散开。回程的船还要等半个小时，我把背包放在脚边，翻开随身带的小本子，画下今天走过的路线。等最后一笔落下，远处恰好传来两声汽笛。''';
    final text = List.generate(
      16,
      (i) => '## 环湖手记 · 第${i + 1}天\n\n$walk',
    ).join('\n\n');
    // Repeatable bursts and pauses, independent of the UI frame clock.
    const schedule = [
      (40, 32),
      (60, 3),
      (90, 2),
      (460, 8),
      (35, 24),
      (650, 6),
      (120, 4),
      (180, 3),
    ];
    var offset = 0;
    var step = 0;
    while (offset < text.length) {
      final (ms, count) = schedule[step++ % schedule.length];
      await Future<void>.delayed(Duration(milliseconds: ms));
      cancellation.check();
      final end = (offset + count).clamp(0, text.length);
      onText(text.substring(offset, end));
      offset = end;
    }
    return ModelReply(text, const []);
  }
}
