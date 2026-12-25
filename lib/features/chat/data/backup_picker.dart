import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../domain/chat_models.dart';
import 'rikkahub_importer.dart';

Future<ImportedBackup?> pickRikkaHubBackup({
  required bool includeProfiles,
}) async {
  final file = await FilePicker.pickFile(
    dialogTitle: '选择 RikkaHub 备份',
    type: FileType.custom,
    allowedExtensions: const ['zip'],
  );
  if (file == null) return null;
  final path = file.path;
  if (path == null || path.isEmpty) throw const FormatException();
  try {
    return await readRikkaHubBackup(path, includeProfiles: includeProfiles);
  } finally {
    // The Android picker caches a copy, which can include provider credentials.
    if (Platform.isAndroid) {
      try {
        final cache = await (await getTemporaryDirectory())
            .resolveSymbolicLinks();
        final copy = File(await File(path).resolveSymbolicLinks());
        if (copy.path.startsWith('$cache/file_picker/')) await copy.delete();
      } catch (_) {
        // The OS can still reclaim files in the plugin cache.
      }
    }
  }
}
