// The Markdown renderer still uses the SDK Material theme and localizations.
// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../features/chat/application/chat_controller.dart';
import '../features/chat/presentation/chat_page.dart';

class QingxuApp extends StatelessWidget {
  const QingxuApp({super.key, required this.chat});

  final ChatController chat;

  ThemeData _theme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF38675D),
      brightness: brightness,
      surface: dark ? const Color(0xFF191B1A) : const Color(0xFFFAFAF8),
      onSurface: dark ? const Color(0xFFF1F1ED) : const Color(0xFF20211F),
      surfaceContainerLow: dark
          ? const Color(0xFF222523)
          : const Color(0xFFF3F4F0),
      secondaryContainer: dark
          ? const Color(0xFF293E38)
          : const Color(0xFFE5F0EB),
    );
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
      title: '轻叙',
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      home: ChatPage(chat: chat),
    );
  }
}
