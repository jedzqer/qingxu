import 'dart:convert';

import '../domain/chat_models.dart';
import '../domain/model_client.dart';

const maxAttachments = 8;
const maxAttachmentBytes = 5 * 1024 * 1024;
const maxTextBytes = 256 * 1024;
const _maxTotalBytes = 12 * 1024 * 1024;

const _textExtensions = {
  'txt',
  'md',
  'markdown',
  'csv',
  'tsv',
  'log',
  'json',
  'jsonl',
  'yaml',
  'yml',
  'xml',
  'html',
  'css',
  'js',
  'ts',
  'jsx',
  'tsx',
  'py',
  'dart',
  'java',
  'kt',
  'go',
  'rs',
  'c',
  'h',
  'cpp',
  'hpp',
  'cs',
  'swift',
  'php',
  'rb',
  'sql',
  'sh',
  'ps1',
  'ini',
  'toml',
  'tex',
  'vue',
  'lua',
  'r',
};

const _attachmentTypes = {
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'png': 'image/png',
  'webp': 'image/webp',
  'pdf': 'application/pdf',
};

final attachmentExtensions = [..._attachmentTypes.keys, ..._textExtensions];

String? attachmentMimeType(String? extension) =>
    _textExtensions.contains(extension)
    ? 'text/plain'
    : _attachmentTypes[extension];

bool isTextAttachment(ChatAttachment file) =>
    file.mimeType.startsWith('text/') ||
    const {
      'application/json',
      'application/xml',
      'application/javascript',
    }.contains(file.mimeType) ||
    file.mimeType.startsWith('application/') &&
        file.mimeType != 'application/pdf' &&
        _textExtensions.contains(file.name.split('.').last.toLowerCase());

// Imported or partially synced messages can have missing or unsupported files.
// A bad historical file must not prevent sending the rest of the conversation.
List<ChatAttachment> historyAttachments(
  ChatMessage message,
  ApiSettings settings,
) {
  final files = <ChatAttachment>[];
  var total = 0;
  for (final file in message.attachments) {
    if (files.length == maxAttachments) break;
    try {
      validateAttachments([file], settings: settings);
    } on ChatException {
      continue;
    }
    final size = file.bytes!.length;
    if (total + size > _maxTotalBytes) continue;
    files.add(file);
    total += size;
  }
  return files;
}

void validateAttachments(
  List<ChatAttachment> attachments, {
  ApiSettings? settings,
}) {
  if (attachments.length > maxAttachments) {
    throw const ChatException('每条消息最多添加 $maxAttachments 个附件。');
  }
  var total = 0;
  for (final file in attachments) {
    final bytes = file.bytes;
    if (bytes == null || bytes.isEmpty) {
      throw const ChatException('附件为空或未包含在备份中，无法发送。');
    }
    total += bytes.length;
    if (bytes.length > maxAttachmentBytes || total > _maxTotalBytes) {
      throw const ChatException('单个附件不能超过 5 MB，每条消息的附件合计不能超过 12 MB。');
    }
    if (isTextAttachment(file)) {
      if (bytes.length > maxTextBytes) {
        throw const ChatException('每个文本文件不能超过 256 KB。');
      }
      try {
        if (bytes.contains(0)) throw const FormatException();
        utf8.decode(bytes);
      } on FormatException {
        throw const ChatException('请使用 UTF-8 编码的文本文件。');
      }
      continue;
    }
    if (!_attachmentTypes.containsValue(file.mimeType)) {
      throw const ChatException('支持 JPG、PNG、WebP、PDF 和 UTF-8 文本或代码文件。');
    }
    final valid = switch ((file.mimeType, bytes)) {
      ('image/jpeg', [0xff, 0xd8, 0xff, ...]) ||
      ('image/png', [137, 80, 78, 71, 13, 10, 26, 10, ...]) ||
      ('image/webp', [82, 73, 70, 70, _, _, _, _, 87, 69, 66, 80, ...]) ||
      ('application/pdf', [37, 80, 68, 70, 45, ...]) => true,
      _ => false,
    };
    if (!valid) throw const ChatException('附件内容与文件格式不符，请检查文件。');
    if (settings != null && !settings.capabilities.vision) {
      throw const ChatException('发送图片或 PDF 需要视觉能力。请切换到支持视觉的模型，或在模型设置中确认能力。');
    }
  }
}
