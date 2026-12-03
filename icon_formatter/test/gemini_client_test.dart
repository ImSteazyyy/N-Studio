// Gemini client tests against a loopback fake server. No request ever leaves the machine.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/services/gemini_client.dart';

const _fakeKey = 'TEST-KEY-0123456789abcdef';

final _png = Uint8List.fromList([
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  1,
  2,
]);
final _jpg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3]);

/// A generateContent answer holding one inline image (camelCase key).
String _imageBody(Uint8List png, {bool snake = false}) {
  final key = snake ? 'inline_data' : 'inlineData';
  final inline = snake
      ? {'mime_type': 'image/png', 'data': base64Encode(png)}
      : {'mimeType': 'image/png', 'data': base64Encode(png)};
  return jsonEncode({
    'candidates': [
      {
        'content': {
          'parts': [
            {'text': 'here it is'},
            {key: inline},
          ],
        },
        'finishReason': 'STOP',
      },
    ],
  });
}

class _Seen {
  _Seen(this.path, this.query, this.key, this.body);
  final String path;
  final String query;
  final String? key;
  final Map<String, Object?> body;
}

void main() {
  late HttpServer server;
  late Uri base;
  final seen = <_Seen>[];
  // answers one request: (path, body) -> (status, json)
  late Future<(int, String)> Function(String path, Map<String, Object?> body)
  answer;

  setUp(() async {
    seen.clear();
    answer = (path, body) async => (200, _imageBody(_png));
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = Uri.parse('http://127.0.0.1:${server.port}/v1beta/models/');
    server.listen((req) async {
      final raw = await utf8.decoder.bind(req).join();
      final body = raw.isEmpty
          ? <String, Object?>{}
          : jsonDecode(raw) as Map<String, Object?>;
      seen.add(
        _Seen(
          req.uri.path,
          req.uri.query,
          req.headers.value('x-goog-api-key'),
          body,
        ),
      );
      try {
        final (status, text) = await answer(req.uri.path, body);
        req.response
          ..statusCode = status
          ..headers.contentType = ContentType.json
          ..write(text);
        await req.response.close();
      } catch (_) {
        // the client went away (cancel or timeout)
      }
    });
  });

  tearDown(() async {
    await server.close(force: true);
  });

  GeminiClient client() =>
      GeminiClient(baseUrl: base, timeout: const Duration(seconds: 10));

  test('the key travels only in the x-goog-api-key header, never in the URL or body', () async {
    final out = await client().generateImage(
      apiKey: _fakeKey,
      model: kGeminiDefaultModel,
      prompt: 'a fox',
    );
    expect(out, _png);
    expect(seen, hasLength(1));
    expect(seen.single.key, _fakeKey);
    expect(
      seen.single.path,
      '/v1beta/models/gemini-3.1-flash-image:generateContent',
    );
    expect(seen.single.query, isEmpty);
    expect(jsonEncode(seen.single.body), isNot(contains(_fakeKey)));
  });

  test('request body: text part, optional inlineData reference, IMAGE modality, 1:1', () {
    final body = geminiRequestBody(prompt: 'a fox', reference: _jpg);
    final parts = ((body['contents'] as List).first as Map)['parts'] as List;
    expect(parts.first, {'text': 'a fox'});
    expect(parts[1], {
      'inlineData': {'mimeType': 'image/jpeg', 'data': base64Encode(_jpg)},
    });
    final gen = body['generationConfig'] as Map;
    expect(gen['responseModalities'], ['IMAGE']);
    expect(gen['imageConfig'], {'aspectRatio': '1:1'});
  });

  test('a reference of unknown format is left out of the body', () {
    final body = geminiRequestBody(
      prompt: 'p',
      reference: Uint8List.fromList([1, 2, 3]),
    );
    final parts = ((body['contents'] as List).first as Map)['parts'] as List;
    expect(parts.length, 1);
  });

  test('the image is read from inlineData, and from inline_data too', () async {
    expect(
      await client().generateImage(apiKey: _fakeKey, model: 'm', prompt: 'p'),
      _png,
    );
    answer = (path, body) async => (200, _imageBody(_png, snake: true));
    expect(
      await client().generateImage(apiKey: _fakeKey, model: 'm', prompt: 'p'),
      _png,
    );
  });

  test(
    'a text-only answer is reported as blocked, with the model text as detail',
    () async {
      answer = (path, body) async => (
        200,
        jsonEncode({
          'candidates': [
            {
              'content': {
                'parts': [
                  {'text': 'I cannot draw that'},
                ],
              },
              'finishReason': 'SAFETY',
            },
          ],
        }),
      );
      await expectLater(
        client().generateImage(apiKey: _fakeKey, model: 'm', prompt: 'p'),
        throwsA(
          isA<GeminiException>()
              .having((e) => e.kind, 'kind', GeminiErrorKind.blocked)
              .having((e) => e.detail, 'detail', 'I cannot draw that'),
        ),
      );
    },
  );

  test(
    '404 on the default model falls back once to gemini-2.5-flash-image',
    () async {
      answer = (path, body) async {
        if (path.contains('gemini-3.1-flash-image')) {
          return (404, '{"error":{"status":"NOT_FOUND"}}');
        }
        return (200, _imageBody(_png));
      };
      final out = await client().generateImage(
        apiKey: _fakeKey,
        model: kGeminiDefaultModel,
        prompt: 'p',
      );
      expect(out, _png);
      expect(seen.map((s) => s.path), [
        '/v1beta/models/gemini-3.1-flash-image:generateContent',
        '/v1beta/models/gemini-2.5-flash-image:generateContent',
      ]);
    },
  );

  test('400 that refuses the IMAGE-only modality is retried once with TEXT and IMAGE', () async {
    answer = (path, body) async {
      final gen = body['generationConfig'] as Map;
      if ((gen['responseModalities'] as List).length == 1) {
        return (
          400,
          '{"error":{"message":"responseModalities value not supported"}}',
        );
      }
      return (200, _imageBody(_png));
    };
    final out = await client().generateImage(
      apiKey: _fakeKey,
      model: 'm',
      prompt: 'p',
    );
    expect(out, _png);
    expect(seen, hasLength(2));
    expect((seen.last.body['generationConfig'] as Map)['responseModalities'], [
      'TEXT',
      'IMAGE',
    ]);
  });

  test('429 maps to quota and 403 maps to a bad key', () async {
    answer = (path, body) async =>
        (429, '{"error":{"status":"RESOURCE_EXHAUSTED"}}');
    await expectLater(
      client().generateImage(apiKey: _fakeKey, model: 'm', prompt: 'p'),
      throwsA(
        isA<GeminiException>().having(
          (e) => e.kind,
          'kind',
          GeminiErrorKind.quota,
        ),
      ),
    );
    answer = (path, body) async =>
        (403, '{"error":{"status":"PERMISSION_DENIED"}}');
    await expectLater(
      client().generateImage(apiKey: _fakeKey, model: 'm', prompt: 'p'),
      throwsA(
        isA<GeminiException>().having(
          (e) => e.kind,
          'kind',
          GeminiErrorKind.badKey,
        ),
      ),
    );
  });

  test('a missing key is refused before any request', () async {
    await expectLater(
      client().generateImage(apiKey: '  ', model: 'm', prompt: 'p'),
      throwsA(
        isA<GeminiException>().having(
          (e) => e.kind,
          'kind',
          GeminiErrorKind.noKey,
        ),
      ),
    );
    expect(seen, isEmpty);
  });

  test('count 3 makes three parallel requests and keeps all images', () async {
    final out = await client().generateCandidates(
      apiKey: _fakeKey,
      model: 'm',
      prompt: 'p',
      count: 3,
    );
    expect(out, hasLength(3));
    expect(seen, hasLength(3));
  });

  test('count is capped at 4 requests', () async {
    final out = await client().generateCandidates(
      apiKey: _fakeKey,
      model: 'm',
      prompt: 'p',
      count: 9,
    );
    expect(out, hasLength(kGeminiMaxCandidates));
    expect(seen, hasLength(kGeminiMaxCandidates));
  });

  test('cancel closes the pending requests and fails with cancelled', () async {
    final gate = Completer<void>();
    answer = (path, body) async {
      await gate.future;
      return (200, _imageBody(_png));
    };
    final cancel = GeminiCancel();
    final future = client().generateImage(
      apiKey: _fakeKey,
      model: 'm',
      prompt: 'p',
      cancel: cancel,
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    cancel.cancel();
    await expectLater(
      future,
      throwsA(
        isA<GeminiException>().having(
          (e) => e.kind,
          'kind',
          GeminiErrorKind.cancelled,
        ),
      ),
    );
    if (!gate.isCompleted) gate.complete();
  });
}
