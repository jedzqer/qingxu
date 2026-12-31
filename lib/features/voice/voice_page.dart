import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../chat/application/chat_controller.dart';
import '../chat/domain/chat_models.dart';
import '../chat/presentation/api_settings_page.dart';
import 'voice_session.dart';

class VoicePage extends StatefulWidget {
  const VoicePage({super.key, required this.chat});
  final ChatController chat;
  @override
  State<VoicePage> createState() => _VoicePageState();
}

class _VoicePageState extends State<VoicePage> {
  ApiProfile? _selected;
  VoiceSession? _call;
  bool _strictEchoProtection = false;
  late final AppLifecycleListener _lifecycle;
  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onHide: _hangUp, onPause: _hangUp);
  }

  void _hangUp() => _call?.stop();
  void _refresh() {
    if (mounted) setState(() {});
  }

  void _release() {
    _call?.removeListener(_refresh);
    _call?.dispose();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _release();
    super.dispose();
  }

  void _start(ApiProfile model) {
    _release();
    final call = VoiceSession(strictEchoProtection: _strictEchoProtection)
      ..addListener(_refresh);
    setState(() => _call = call);
    call.start(model);
  }

  Future<void> _add() async {
    await addVoiceModel(context, widget.chat);
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final models = widget.chat.settings.profiles
        .where((p) => p.canTalk)
        .toList();
    final model =
        models
            .where(
              (p) =>
                  p.name == _selected?.name &&
                  p.model == _selected?.model &&
                  p.apiKey == _selected?.apiKey,
            )
            .firstOrNull ??
        models.firstOrNull;
    final call = _call;
    final active = call != null && !call.closed;
    final speaking = call?.speaking ?? false;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final status = !active
        ? call == null
              ? '准备好了吗？'
              : '对话已结束'
        : !call.ready
        ? '正在连接…'
        : speaking
        ? 'AI 正在说话'
        : call.muted
        ? '麦克风已静音'
        : call.speechDetected
        ? '服务端已检测到说话声'
        : '正在聆听';
    return Scaffold(
      appBar: AppBar(
        title: const Text('语音对话'),
        actions: [
          IconButton(
            tooltip: '添加语音模型',
            onPressed: active ? null : _add,
            icon: const Icon(Icons.add_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: LayoutBuilder(
              builder: (context, box) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: box.maxHeight),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        if (model != null)
                          DropdownButtonFormField<ApiProfile>(
                            key: ValueKey(model),
                            initialValue: model,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: '语音模型',
                              border: OutlineInputBorder(),
                            ),
                            items: [
                              for (final p in models)
                                DropdownMenuItem(
                                  value: p,
                                  child: Text(
                                    '${p.model} · ${p.name}',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: active
                                ? null
                                : (p) => setState(() => _selected = p),
                          )
                        else
                          const Text(
                            '添加 OpenRouter 实时语音模型，开始第一次对话。',
                            textAlign: TextAlign.center,
                          ),
                        Column(
                          children: [
                            SizedBox.square(
                              dimension: math.min(
                                box.maxWidth * .72,
                                (box.maxHeight * .42).clamp(156.0, 300.0),
                              ),
                              child: _VoiceDisc(call: call, speaking: speaking),
                            ),
                            Text(status, style: theme.textTheme.titleMedium),
                            if (active && call.ready) ...[
                              const SizedBox(height: 8),
                              SizedBox(
                                height: 48,
                                child: Center(
                                  child: speaking && call.strictEchoProtection
                                      ? TextButton.icon(
                                          onPressed: call.interrupt,
                                          icon: const Icon(
                                            Icons.front_hand_outlined,
                                            size: 18,
                                          ),
                                          label: const Text('暂停上传 · 点按打断'),
                                        )
                                      : call.muted
                                      ? const Icon(Icons.mic_off_outlined)
                                      : _MicMeter(call: call),
                                ),
                              ),
                            ],
                            const SizedBox(height: 16),
                            if (call?.caption.isNotEmpty ?? false)
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxHeight: math.max(76, box.maxHeight * .18),
                                ),
                                child: SingleChildScrollView(
                                  reverse: true,
                                  primary: false,
                                  child: SelectableText(
                                    call!.caption,
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.bodyLarge,
                                  ),
                                ),
                              )
                            else if (!active)
                              Text(
                                '通话时会将麦克风音频发送给 OpenRouter，可能产生费用。建议佩戴耳机。',
                                style: theme.textTheme.bodySmall,
                                textAlign: TextAlign.center,
                              ),
                            if (call?.error case final error?)
                              Text(
                                error,
                                style: TextStyle(color: colors.error),
                                textAlign: TextAlign.center,
                              ),
                          ],
                        ),
                        Column(
                          children: [
                            if (!active && model != null)
                              SwitchListTile.adaptive(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('强防回声'),
                                subtitle: Text(
                                  _strictEchoProtection
                                      ? 'AI 说话时暂停上传，可点按打断'
                                      : '自动过滤回声，可直接开口打断',
                                ),
                                value: _strictEchoProtection,
                                onChanged: (value) => setState(
                                  () => _strictEchoProtection = value,
                                ),
                              ),
                            Padding(
                              padding: const EdgeInsets.only(top: 16),
                              child: active
                                  ? Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        IconButton.filledTonal(
                                          tooltip: call.muted ? '取消静音' : '静音',
                                          onPressed: call.ready
                                              ? call.toggleMute
                                              : null,
                                          icon: Icon(
                                            call.muted
                                                ? Icons.mic_off_rounded
                                                : Icons.mic_rounded,
                                          ),
                                          padding: const EdgeInsets.all(18),
                                        ),
                                        const SizedBox(width: 24),
                                        IconButton.filled(
                                          tooltip: '结束对话',
                                          style: IconButton.styleFrom(
                                            backgroundColor: colors.error,
                                            foregroundColor: colors.onError,
                                          ),
                                          onPressed: _hangUp,
                                          icon: const Icon(
                                            Icons.call_end_rounded,
                                          ),
                                          padding: const EdgeInsets.all(18),
                                        ),
                                      ],
                                    )
                                  : FilledButton.icon(
                                      onPressed: model == null
                                          ? _add
                                          : () => _start(model),
                                      icon: Icon(
                                        model == null
                                            ? Icons.add
                                            : Icons.graphic_eq_rounded,
                                      ),
                                      label: Text(
                                        model == null ? '添加语音模型' : '开始对话',
                                      ),
                                      style: FilledButton.styleFrom(
                                        minimumSize: const Size(172, 54),
                                      ),
                                    ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MicMeter extends StatelessWidget {
  const _MicMeter({required this.call});
  final VoiceSession call;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reduced = MediaQuery.disableAnimationsOf(context);
    return ValueListenableBuilder<double>(
      valueListenable: call.inputLevel,
      builder: (context, level, _) {
        final label = level == 0
            ? '等待声音'
            : level < .24
            ? '声音偏小'
            : level > .96
            ? '音量较高'
            : '正在收音';
        final color = level > .96 ? scheme.error : scheme.primary;
        return Semantics(
          label: '麦克风，$label',
          excludeSemantics: true,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.mic_rounded, size: 18, color: color),
              const SizedBox(width: 6),
              if (!reduced) ...[
                for (var i = 0; i < 14; i++)
                  Container(
                    margin: const EdgeInsets.symmetric(horizontal: 1.5),
                    width: 4,
                    height: 8 + i * .65,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(4),
                      color: i < level * 14
                          ? color
                          : scheme.surfaceContainerHighest,
                    ),
                  ),
                const SizedBox(width: 10),
              ],
              Text(
                label,
                style: Theme.of(context).textTheme.labelLarge
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        );
      },
    );
  }
}

// A flat disc with a waveform driven by PCM accepted by the output device.
class _VoiceDisc extends StatelessWidget {
  const _VoiceDisc({required this.call, required this.speaking});
  final VoiceSession? call;
  final bool speaking;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final session = call;
    Widget disc(double level) => FractionallySizedBox(
      widthFactor: .72,
      heightFactor: .72,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: speaking ? scheme.primary : scheme.primaryContainer,
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            final d = box.maxWidth;
            return Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (final (i, weight) in [
                  .24,
                  .64,
                  1.0,
                  .48,
                  .82,
                  .36,
                  .18,
                ].indexed)
                  Container(
                    margin: EdgeInsets.symmetric(horizontal: d * .014),
                    width: d * .044,
                    height:
                        d *
                        (.065 +
                            weight * (speaking ? .20 + .36 * level : .24) +
                            .035 * math.sin(i + level * 5)),
                    decoration: BoxDecoration(
                      color: speaking
                          ? scheme.onPrimary
                          : scheme.onPrimaryContainer,
                      borderRadius: BorderRadius.circular(d),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
    if (!speaking || session == null || reduced) return disc(.5);
    return RepaintBoundary(
      child: ValueListenableBuilder<double>(
        valueListenable: session.outputLevel,
        builder: (_, level, _) => disc(level),
      ),
    );
  }
}
