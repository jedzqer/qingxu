import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu/features/chat/domain/chat_models.dart';
import 'package:qingxu/features/chat/domain/model_client.dart';
import 'package:qingxu/features/drawing/drawing.dart';
import 'package:qingxu/features/drawing/drawing_client.dart';

const _pixel =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

void main() {
  test('OpenRouter 使用图片模态和画面比例，解析内嵌图片', () async {
    const model = ApiProfile(
      name: '绘图',
      baseUrl: 'https://openrouter.ai/api/v1',
      model: 'google/gemini-image',
      apiKey: '',
      kind: ModelKind.drawing,
    );
    final body = drawingPayload(model, '海面', '3:2', 'auto');
    expect(body['modalities'], ['image', 'text']);
    expect(body['image_config'], {'aspect_ratio': '3:2'});
    final bytes = await decodeDrawing({
      'choices': [
        {
          'message': {
            'images': [
              {
                'image_url': {'url': 'data:image/png;base64,$_pixel'},
              },
            ],
          },
        },
      ],
    }, ChatCancellation());
    expect(bytes, base64Decode(_pixel));
    await expectLater(
      decodeDrawing({
        'data': [
          {'url': 'file:///untrusted'},
        ],
      }, ChatCancellation()),
      throwsFormatException,
    );
  });

  test('兼容服务生成后本地保存、重读、删除，拒绝无效图片与路径', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final root = await Directory.systemTemp.createTemp('qingxu-draw');
    addTearDown(() async {
      await server.close(force: true);
      await root.delete(recursive: true);
    });
    var calls = 0;
    server.listen((request) async {
      calls++;
      expect(request.uri.path, '/v1/images/generations');
      expect(jsonDecode(await utf8.decoder.bind(request).join()), {
        'model': 'painter',
        'prompt': '树',
        'size': '1024x1536',
        'quality': 'high',
      });
      request.response.write(
        jsonEncode({
          'data': [
            {'b64_json': calls == 1 ? _pixel : 'AAAA'},
          ],
        }),
      );
      await request.response.close();
    });
    final profile = ApiProfile(
      name: '兼容',
      baseUrl: 'http://127.0.0.1:${server.port}/v1/responses',
      model: 'painter',
      apiKey: '',
      kind: ModelKind.drawing,
    );
    final service = DrawingService(directory: root);
    Future<Drawing> generate(ChatCancellation cancellation) => service.generate(
      profile,
      ' 树 ',
      cancellation,
      aspectRatio: '2:3',
      quality: 'high',
    );
    final image = await generate(ChatCancellation());
    expect(await service.read(image.id), base64Decode(_pixel));
    expect(
      (await DrawingService(directory: root).history()).single.toJson(),
      image.toJson(),
    );
    await expectLater(service.read('../outside'), throwsFormatException);
    await expectLater(
      generate(ChatCancellation()),
      throwsA(isA<ChatException>()),
    );
    await expectLater(
      generate(ChatCancellation()..stop()),
      throwsA(isA<RequestStopped>()),
    );
    expect(calls, 2);
    await service.delete(image.id);
    expect(await service.history(), isEmpty);
    expect(await root.list().toList(), isEmpty);
  });
}
