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
    final call = VoiceSession()..addListener(_refresh);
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
                              child: _Orb(speaking: speaking),
                            ),
                            Text(status, style: theme.textTheme.titleMedium),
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
                        Padding(
                          padding: const EdgeInsets.only(top: 20),
                          child: active
                              ? Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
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
                                      icon: const Icon(Icons.call_end_rounded),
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

class _Orb extends StatefulWidget {
  const _Orb({required this.speaking});
  final bool speaking;
  @override
  State<_Orb> createState() => _OrbState();
}

class _OrbState extends State<_Orb> with SingleTickerProviderStateMixin {
  late final _phase = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );
  void _sync() {
    if (widget.speaking && !MediaQuery.disableAnimationsOf(context)) {
      _phase.repeat();
    } else {
      _phase.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_Orb old) {
    super.didUpdateWidget(old);
    if (old.speaking != widget.speaking) _sync();
  }

  @override
  void dispose() {
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _phase,
        builder: (context, _) {
          final t = _phase.value * math.pi * 2;
          final pulse = widget.speaking
              ? 0.06 * math.sin(3 * t) + .025 * math.cos(7 * t)
              : 0.0;
          return Transform.scale(
            scale: (widget.speaking ? 0.83 : .72) + pulse,
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  center: Alignment(
                    -.34 + .22 * math.sin(t),
                    -.4 + .18 * math.cos(t),
                  ),
                  radius: .88,
                  colors: [
                    Colors.white,
                    const Color(0xff9deafb),
                    const Color(0xff558fe9),
                    scheme.primary,
                    scheme.tertiary,
                  ],
                  stops: const [0, .26, .6, .85, 1],
                ),
                boxShadow: [
                  BoxShadow(
                    color: scheme.primary.withValues(
                      alpha: widget.speaking ? 0.28 : .12,
                    ),
                    blurRadius: 32,
                    spreadRadius: 6,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
