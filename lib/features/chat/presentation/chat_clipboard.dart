// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

Future<void> copyChatText(
  BuildContext context,
  String text,
  String label,
) async {
  try {
    await Clipboard.setData(ClipboardData(text: text));
  } on PlatformException {
    label = '剪贴板暂时不可用，请重试。';
  } on MissingPluginException {
    label = '当前环境不支持复制。';
  }
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(content: Text(label), duration: const Duration(seconds: 2)),
    );
}
