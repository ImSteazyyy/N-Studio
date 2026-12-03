import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Image model used by default, from the user's spec (not yet verified with a
/// real key; see docs/GEMINI.md). Editable in the Developer section.
const kGeminiDefaultModel = 'gemini-3.1-flash-image';

/// Tried once when the default model answers 404 (model not found).
const kGeminiFallbackModel = 'gemini-2.5-flash-image';

/// Base of the generateContent call: `<base>/<model>:generateContent`.
/// The key goes in the x-goog-api-key header only, never in the URL.
final kGeminiBaseUrl = Uri.parse(
  'https://generativelanguage.googleapis.com/v1beta/models/',
);

/// Largest response body accepted (a 1:1 PNG is far below this).
const kGeminiMaxResponseBytes = 12 * 1024 * 1024;

/// Largest reference image sent with a request.
const kGeminiMaxReferenceBytes = 4 * 1024 * 1024;

const kGeminiMaxCandidates = 4;

enum GeminiErrorKind {
  noKey,
  badKey,
  quota,
  modelUnavailable,
  blocked,
  network,
  timeout,
  cancelled,
  tooLarge,
  server,
  badResponse,
  unknown,
}

/// A failure with a kind the UI can explain. Never carries the key or the
/// response body. [detail] is the model's own text when it sent no image
/// (for example a refusal), capped and safe to show.
class GeminiException implements Exception {
  const GeminiException(this.kind, {this.httpStatus, this.detail});

  final GeminiErrorKind kind;
  final int? httpStatus;
  final String? detail;

  @override
  String toString() =>
      'GeminiException(${kind.name}${httpStatus == null ? '' : ', HTTP $httpStatus'})';
}

/// Cancels running requests: closes their connections, so pending calls fail at once.
class GeminiCancel {
  bool _cancelled = false;
  final Set<HttpClient> _clients = {};

  bool get isCancelled => _cancelled;

  void cancel() {
    _cancelled = true;
    for (final c in _clients) {
      c.close(force: true);
    }
  }

  void _attach(HttpClient c) {
    _clients.add(c);
    if (_cancelled) c.close(force: true);
  }

  void _detach(HttpClient c) => _clients.remove(c);
}

/// PNG, JPEG or WebP by its first bytes, or null for anything else.
String? geminiImageMime(Uint8List b) {
  if (b.length >= 8 &&
      b[0] == 0x89 &&
      b[1] == 0x50 &&
      b[2] == 0x4E &&
      b[3] == 0x47)
    return 'image/png';
  if (b.length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF)
    return 'image/jpeg';
  if (b.length >= 12 &&
      b[0] == 0x52 &&
      b[1] == 0x49 &&
      b[2] == 0x46 &&
      b[3] == 0x46 &&
      b[8] == 0x57 &&
      b[9] == 0x45 &&
      b[10] == 0x42 &&
      b[11] == 0x50) {
    return 'image/webp';
  }
  return null;
}

/// JSON body of one generateContent request. The reference image is the
/// second part of contents[0], as inlineData.
Map<String, Object?> geminiRequestBody({
  required String prompt,
  Uint8List? reference,
  List<String> modalities = const ['IMAGE'],
}) {
  final refMime = reference == null ? null : geminiImageMime(reference);
  return {
    'contents': [
      {
        'parts': [
          {'text': prompt},
          if (reference != null && refMime != null)
            {
              'inlineData': {
                'mimeType': refMime,
                'data': base64Encode(reference),
              },
            },
        ],
      },
    ],
    'generationConfig': {
      'responseModalities': modalities,
      'imageConfig': {'aspectRatio': '1:1'},
    },
  };
}

final _blockRe = RegExp(
  r'SAFETY|PROHIBITED|BLOCK|RECITATION',
  caseSensitive: false,
);

/// Reads the first image of candidates[0].content.parts (inlineData or the
/// snake_case inline_data) and returns its bytes. When there is no image, it
/// throws `blocked` (with the model's text as [GeminiException.detail]) or
/// `badResponse`.
Uint8List geminiParseImage(String body) {
  Object? root;
  try {
    root = jsonDecode(body);
  } on FormatException {
    throw const GeminiException(GeminiErrorKind.badResponse);
  }
  final texts = <String>[];
  var blocked = false;
  if (root is Map) {
    final feedback = root['promptFeedback'];
    if (feedback is Map && feedback['blockReason'] != null) blocked = true;
    final cands = root['candidates'];
    if (cands is List && cands.isNotEmpty && cands.first is Map) {
      final cand = cands.first as Map;
      final finish = '${cand['finishReason'] ?? ''}';
      if (_blockRe.hasMatch(finish)) blocked = true;
      final content = cand['content'];
      final parts = content is Map ? content['parts'] : null;
      if (parts is List) {
        for (final p in parts) {
          if (p is! Map) continue;
          final inline = p['inlineData'] ?? p['inline_data'];
          if (inline is Map && inline['data'] is String) {
            final Uint8List bytes;
            try {
              bytes = base64Decode(inline['data'] as String);
            } on FormatException {
              throw const GeminiException(GeminiErrorKind.badResponse);
            }
            // only real images are accepted; anything else is refused
            if (geminiImageMime(bytes) == null) {
              throw const GeminiException(GeminiErrorKind.badResponse);
            }
            return bytes;
          }
          if (p['text'] is String) texts.add(p['text'] as String);
        }
      }
    }
  }
  final detail = texts.join(' ').trim();
  throw GeminiException(
    blocked ? GeminiErrorKind.blocked : GeminiErrorKind.badResponse,
    detail: detail.isEmpty
        ? null
        : (detail.length > 200 ? '${detail.substring(0, 200)}…' : detail),
  );
}

/// Maps an HTTP failure to a kind, from the status code and Google's status word.
GeminiErrorKind geminiMapHttpError(int status, String body) {
  final word =
      RegExp(r'"status"\s*:\s*"([A-Z_]+)"').firstMatch(body)?.group(1) ?? '';
  if (status == 429 || word == 'RESOURCE_EXHAUSTED')
    return GeminiErrorKind.quota;
  if (status == 400 && word == 'FAILED_PRECONDITION')
    return GeminiErrorKind.badKey;
  if (status == 401 ||
      status == 403 ||
      word == 'API_KEY_INVALID' ||
      word == 'PERMISSION_DENIED') {
    return GeminiErrorKind.badKey;
  }
  if (status == 404 || word == 'NOT_FOUND')
    return GeminiErrorKind.modelUnavailable;
  if (status == 400 && word == 'INVALID_ARGUMENT' && body.contains('API key'))
    return GeminiErrorKind.badKey;
  if (status >= 500) return GeminiErrorKind.server;
  if (status == 400 && _blockRe.hasMatch(body)) return GeminiErrorKind.blocked;
  return GeminiErrorKind.unknown;
}

/// Calls the Gemini image API. One image per request; no retry beyond the
/// two documented ones (model fallback on 404, modality retry on 400).
class GeminiClient {
  GeminiClient({
    Uri? baseUrl,
    this.timeout = const Duration(seconds: 90),
    HttpClient Function()? httpClientFactory,
  }) : baseUrl = baseUrl ?? kGeminiBaseUrl,
       _factory = httpClientFactory ?? HttpClient.new;

  final Uri baseUrl;
  final Duration timeout;
  final HttpClient Function() _factory;

  // string concat, not resolve(): a model id followed by ':' would read as a scheme
  Uri _url(String model) => Uri.parse('$baseUrl$model:generateContent');

  /// Generates one image. The key is sent only in the `x-goog-api-key` header.
  Future<Uint8List> generateImage({
    required String apiKey,
    required String model,
    required String prompt,
    Uint8List? reference,
    GeminiCancel? cancel,
  }) async {
    if (apiKey.trim().isEmpty)
      throw const GeminiException(GeminiErrorKind.noKey);
    try {
      return await _generate(apiKey, model, prompt, reference, cancel);
    } on GeminiException catch (e) {
      // the default model is missing for this key: try the fallback once
      if (e.kind == GeminiErrorKind.modelUnavailable &&
          model == kGeminiDefaultModel) {
        return _generate(
          apiKey,
          kGeminiFallbackModel,
          prompt,
          reference,
          cancel,
        );
      }
      rethrow;
    }
  }

  Future<Uint8List> _generate(
    String apiKey,
    String model,
    String prompt,
    Uint8List? reference,
    GeminiCancel? cancel,
  ) async {
    if (cancel?.isCancelled ?? false)
      throw const GeminiException(GeminiErrorKind.cancelled);
    var modalities = const ['IMAGE'];
    for (var attempt = 0; attempt < 2; attempt++) {
      final r = await _post(
        _url(model),
        geminiRequestBody(
          prompt: prompt,
          reference: reference,
          modalities: modalities,
        ),
        apiKey,
        cancel,
      );
      if (r.status == 200) return geminiParseImage(r.body);
      // the model refused the IMAGE-only setting: retry once with text too
      if (attempt == 0 &&
          r.status == 400 &&
          RegExp(
            r'modalit|responseModalities',
            caseSensitive: false,
          ).hasMatch(r.body)) {
        modalities = const ['TEXT', 'IMAGE'];
        continue;
      }
      throw GeminiException(
        geminiMapHttpError(r.status, r.body),
        httpStatus: r.status,
      );
    }
    throw const GeminiException(GeminiErrorKind.unknown);
  }

  Future<({int status, String body})> _post(
    Uri url,
    Map<String, Object?> json,
    String apiKey,
    GeminiCancel? cancel,
  ) async {
    final payload = utf8.encode(jsonEncode(json));
    final client = _factory()..connectionTimeout = timeout;
    cancel?._attach(client);
    try {
      final req = await client.postUrl(url).timeout(timeout);
      req.headers
        ..set('x-goog-api-key', apiKey.trim())
        ..contentType = ContentType('application', 'json', charset: 'utf-8');
      req.contentLength = payload.length;
      req.add(payload);
      final res = await req.close().timeout(timeout);
      final bytes = await _readCapped(res);
      if (cancel?.isCancelled ?? false)
        throw const GeminiException(GeminiErrorKind.cancelled);
      return (
        status: res.statusCode,
        body: utf8.decode(bytes, allowMalformed: true),
      );
    } on GeminiException {
      rethrow;
    } on TimeoutException {
      throw GeminiException(
        cancel?.isCancelled ?? false
            ? GeminiErrorKind.cancelled
            : GeminiErrorKind.timeout,
      );
    } on SocketException {
      throw GeminiException(
        cancel?.isCancelled ?? false
            ? GeminiErrorKind.cancelled
            : GeminiErrorKind.network,
      );
    } on HttpException {
      throw GeminiException(
        cancel?.isCancelled ?? false
            ? GeminiErrorKind.cancelled
            : GeminiErrorKind.network,
      );
    } on HandshakeException {
      throw const GeminiException(GeminiErrorKind.network);
    } finally {
      cancel?._detach(client);
      client.close(force: true);
    }
  }

  /// Up to [count] images (capped at 4), one request each, in parallel. Keeps
  /// what succeeded; rethrows the first failure when nothing came back.
  Future<List<Uint8List>> generateCandidates({
    required String apiKey,
    required String model,
    required String prompt,
    required int count,
    Uint8List? reference,
    GeminiCancel? cancel,
  }) async {
    final n = count.clamp(1, kGeminiMaxCandidates);
    final results = await Future.wait(
      List.generate(
        n,
        (_) => generateImage(
          apiKey: apiKey,
          model: model,
          prompt: prompt,
          reference: reference,
          cancel: cancel,
        ).then<Object>((b) => b, onError: (Object e) => e),
      ),
    );
    final out = <Uint8List>[];
    Object? firstError;
    for (final r in results) {
      if (r is Uint8List) {
        out.add(r);
      } else {
        firstError ??= r;
      }
    }
    if (out.isEmpty && firstError != null) throw firstError;
    if (cancel?.isCancelled ?? false) {
      throw const GeminiException(GeminiErrorKind.cancelled);
    }
    return out;
  }

  static Future<Uint8List> _readCapped(HttpClientResponse res) async {
    final sink = BytesBuilder(copy: false);
    await for (final chunk in res) {
      if (sink.length + chunk.length > kGeminiMaxResponseBytes) {
        throw const GeminiException(GeminiErrorKind.tooLarge);
      }
      sink.add(chunk);
    }
    return sink.takeBytes();
  }
}
