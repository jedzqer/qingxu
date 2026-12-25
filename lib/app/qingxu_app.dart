// The Markdown renderer still uses the SDK Material theme and localizations.
// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../features/chat/application/chat_controller.dart';
import '../features/chat/domain/chat_models.dart';
import '../features/chat/presentation/accent_palette.dart';
import '../features/chat/presentation/chat_page.dart';
import '../features/chat/presentation/import_history_dialog.dart';
import '../features/chat/presentation/onboarding_dialog.dart';

class QingxuApp extends StatefulWidget {
  const QingxuApp({
    super.key,
    required this.chat,
    this.showOnboarding = false,
    this.pickBackup,
  });

  final ChatController chat;
  final bool showOnboarding;
  final BackupPicker? pickBackup;

  @override
  State<QingxuApp> createState() => _QingxuAppState();
}

class _QingxuAppState extends State<QingxuApp> {
  final _navigator = GlobalKey<NavigatorState>();
  bool _onboardingChecked = false;
  late ChatPreferences _preferences = widget.chat.settings.preferences;

  @override
  void initState() {
    super.initState();
    widget.chat.addListener(_onChange);
    _checkOnboarding();
  }

  @override
  void didUpdateWidget(QingxuApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.chat != oldWidget.chat) {
      oldWidget.chat.removeListener(_onChange);
      widget.chat.addListener(_onChange);
      _preferences = widget.chat.settings.preferences;
      _onboardingChecked = false;
      _checkOnboarding();
    }
  }

  void _onChange() {
    _checkOnboarding();
    final next = widget.chat.settings.preferences;
    if (_preferences.theme != next.theme ||
        _preferences.accent != next.accent ||
        _preferences.reduceMotion != next.reduceMotion) {
      setState(() => _preferences = next);
    }
  }

  void _checkOnboarding() {
    if (!widget.showOnboarding ||
        _onboardingChecked ||
        widget.chat.loading ||
        widget.chat.loadFailed) {
      return;
    }
    _onboardingChecked = true;
    if (!widget.chat.needsOnboarding) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.chat.needsOnboarding) return;
      showDialog<void>(
        useRootNavigator: false,
        context: _navigator.currentState!.overlay!.context,
        barrierDismissible: false,
        builder: (_) =>
            OnboardingDialog(chat: widget.chat, pickBackup: widget.pickBackup),
      );
    });
  }

  @override
  void dispose() {
    widget.chat.removeListener(_onChange);
    super.dispose();
  }

  ThemeData _theme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    var scheme = ColorScheme.fromSeed(
      seedColor: _preferences.accent.color,
      brightness: brightness,
    );
    if (_preferences.accent == AppAccent.jade) {
      scheme = scheme.copyWith(
        surface: dark ? const Color(0xFF191B1A) : const Color(0xFFFAFAF8),
        onSurface: dark ? const Color(0xFFF1F1ED) : const Color(0xFF20211F),
        surfaceContainerLow: dark
            ? const Color(0xFF222523)
            : const Color(0xFFF3F4F0),
        secondaryContainer: dark
            ? const Color(0xFF293E38)
            : const Color(0xFFE5F0EB),
      );
    }
    return ThemeData(
      colorScheme: scheme,
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerLow,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navigator,
      title: '轻叙',
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      themeMode: switch (_preferences.theme) {
        AppTheme.system => ThemeMode.system,
        AppTheme.light => ThemeMode.light,
        AppTheme.dark => ThemeMode.dark,
      },
      themeAnimationDuration:
          _preferences.reduceMotion || MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : kThemeAnimationDuration,
      builder: (context, child) {
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(
            disableAnimations:
                media.disableAnimations || _preferences.reduceMotion,
          ),
          child: child!,
        );
      },
      home: ChatPage(chat: widget.chat, pickBackup: widget.pickBackup),
    );
  }
}
