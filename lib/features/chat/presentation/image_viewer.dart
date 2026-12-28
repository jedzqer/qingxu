// ignore: deprecated_member_use
import 'package:flutter/material.dart';

Future<void> showImageViewer(
  BuildContext context, {
  required ImageProvider image,
  required String description,
  bool generated = false,
  VoidCallback? onCopyLink,
}) => showDialog<void>(
  context: context,
  builder: (context) => Dialog.fullscreen(
    child: Scaffold(
      appBar: AppBar(
        leading: const CloseButton(),
        title: Text(generated ? '生成图片' : '图片预览'),
        actions: [
          if (onCopyLink != null)
            IconButton(
              tooltip: '复制图片链接',
              onPressed: onCopyLink,
              icon: const Icon(Icons.link_rounded),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: InteractiveViewer(
                maxScale: 6,
                child: Image(
                  image: image,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => const Center(child: Text('图片不可用')),
                ),
              ),
            ),
            if (description.trim().isNotEmpty)
              Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: 760,
                    maxHeight: MediaQuery.sizeOf(context).height * .3,
                  ),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          generated ? '提示词' : '图片介绍',
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(
                                color: Theme.of(context).colorScheme.primary,
                              ),
                        ),
                        const SizedBox(height: 6),
                        SelectableText(description),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  ),
);
