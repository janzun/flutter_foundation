import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

/// Spec-compliant Server-Sent Events (SSE) parser over chunked UTF-8 byte streams.
///
/// Properly handles:
/// - Multi-byte UTF-8 sequences split across TCP/HTTP chunks
/// - Partial lines split across chunks (`\r\n`, `\n`, `\r`)
/// - Multi-line `data:` fields accumulated until a blank event delimiter
/// - Comment keep-alive lines (`:...`)
/// - Optional `[DONE]` terminator
Stream<String> parseSseDataStream(Stream<Uint8List> byteStream) async* {
  final lineStream = byteStream
      .map<List<int>>((chunk) => chunk)
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter());

  final dataLines = <String>[];

  await for (final line in lineStream) {
    if (line.isEmpty) {
      if (dataLines.isNotEmpty) {
        final payload = dataLines.join('\n').trim();
        dataLines.clear();
        if (payload == '[DONE]') return;
        if (payload.isNotEmpty) {
          yield payload;
        }
      }
      continue;
    }

    // Comment / keep-alive line
    if (line.startsWith(':')) continue;

    if (line.startsWith('data:')) {
      var value = line.substring(5);
      if (value.startsWith(' ')) {
        value = value.substring(1);
      }
      dataLines.add(value);
    }
  }

  // Flush any trailing buffered event if the server closed without a final blank line
  if (dataLines.isNotEmpty) {
    final payload = dataLines.join('\n').trim();
    dataLines.clear();
    if (payload.isNotEmpty && payload != '[DONE]') {
      yield payload;
    }
  }
}

/// Decodes a dynamic Dio response payload into a JSON Map if possible.
Map<String, dynamic>? tryDecodeJsonMap(dynamic raw) {
  if (raw is Map<String, dynamic>) return raw;
  if (raw is Map) return Map<String, dynamic>.from(raw);
  if (raw is String) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
  }
  return null;
}

/// Reads a [ResponseBody]-style byte stream into a UTF-8 string (used for non-200 error bodies).
Future<String> readStreamAsString(Stream<Uint8List> stream) async {
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in stream) {
    bytes.add(chunk);
  }
  return utf8.decode(bytes.takeBytes(), allowMalformed: true);
}

/// Redacts common secret tokens/keys from error strings before logging or throwing.
String redactSecrets(String input, {String? secret}) {
  var result = input;
  if (secret != null && secret.isNotEmpty) {
    result = result.replaceAll(secret, '[REDACTED]');
  }
  result = result.replaceAll(
    RegExp(r'([?&](?:key|api_key|token)=)[^&\s]+', caseSensitive: false),
    r'$1[REDACTED]',
  );
  result = result.replaceAll(
    RegExp(r'Bearer\s+[A-Za-z0-9\-._~+/]+=*', caseSensitive: false),
    'Bearer [REDACTED]',
  );
  return result;
}
