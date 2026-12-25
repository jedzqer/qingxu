import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../domain/chat_models.dart';

class LocalChatStore implements ChatStore {
  static const _vault = FlutterSecureStorage();
  static const _profile = 'qingxu.api.v1';

  @override
  Future<ApiSettings> readSettings() async {
    final saved = await _vault.read(key: _profile);
    if (saved == null) return const ApiSettings();
    final json = jsonDecode(saved) as Map<String, dynamic>;
    return ApiSettings(
      baseUrl: json['baseUrl'] as String,
      model: json['model'] as String,
      apiKey: json['apiKey'] as String,
      toolsEnabled: json['toolsEnabled'] as bool? ?? false,
    );
  }

  @override
  Future<void> writeSettings(ApiSettings settings) => _vault.write(
    key: _profile,
    value: jsonEncode({
      'baseUrl': settings.baseUrl,
      'model': settings.model,
      'apiKey': settings.apiKey,
      'toolsEnabled': settings.toolsEnabled,
    }),
  );

  Future<File> _historyFile() async {
    final directory = await getApplicationSupportDirectory();
    return File('${directory.path}${Platform.pathSeparator}conversations.json');
  }

  @override
  Future<List<Conversation>> readConversations() async {
    final file = await _historyFile();
    if (!await file.exists()) return [];
    final json = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    if (json['version'] != 1) throw const FormatException();
    return [
      for (final entry in json['conversations'] as List)
        Conversation(
          id: entry['id'] as String,
          messages: [
            for (final message in entry['messages'] as List)
              ChatMessage(
                MessageRole.values.byName(message['role'] as String),
                message['text'] as String,
                interrupted: message['interrupted'] as bool? ?? false,
                answer: switch (message['answer']) {
                  {'block': int block, 'selections': List choices} => (
                    block: block,
                    selections: [
                      for (final row in choices) (row as List).cast<int>(),
                    ],
                  ),
                  _ => null,
                },
              ),
          ],
        ),
    ];
  }

  @override
  Future<void> writeConversations(List<Conversation> conversations) async {
    final file = await _historyFile();
    await file.parent.create(recursive: true);
    final temporary = await file.parent.createTemp('history-');
    try {
      final snapshot = File(
        '${temporary.path}${Platform.pathSeparator}snapshot.json',
      );
      await snapshot.writeAsString(
        jsonEncode({
          'version': 1,
          'conversations': [
            for (final conversation in conversations)
              {
                'id': conversation.id,
                'messages': [
                  for (final message in conversation.messages)
                    {
                      'role': message.role.name,
                      'text': message.text,
                      if (message.interrupted) 'interrupted': true,
                      if (message.answer case final answer?)
                        'answer': {
                          'block': answer.block,
                          'selections': answer.selections,
                        },
                    },
                ],
              },
          ],
        }),
        flush: true,
      );
      await snapshot.rename(file.path);
    } finally {
      try {
        await temporary.delete(recursive: true);
      } on FileSystemException {
        // The snapshot may already have been committed; cleanup is best-effort.
      }
    }
  }
}
