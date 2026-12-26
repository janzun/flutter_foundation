import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../contract/i_llm_provider.dart';
import '../contract/llm_exception.dart';
import '../contract/llm_models.dart';
import 'sse_stream_parser.dart';

/// Google Gemini REST API Provider implementation (supports real SSE streaming).
class GeminiProvider implements ILlmProvider {
  final String apiKey;
  final String modelName;
  final Dio _dio;
  final bool _ownsDio;

  GeminiProvider({
    required this.apiKey,
    this.modelName = 'gemini-2.5-flash',
    Dio? dio,
    Duration connectTimeout = const Duration(seconds: 15),
    Duration receiveTimeout = const Duration(seconds: 90),
    Duration sendTimeout = const Duration(seconds: 30),
  })  : _ownsDio = dio == null,
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: connectTimeout,
                receiveTimeout: receiveTimeout,
                sendTimeout: kIsWeb ? null : sendTimeout,
              ),
            );

  @override
  String get providerId => 'gemini';

  String get _normalizedModel {
    final trimmed = modelName.trim();
    return trimmed.startsWith('models/') ? trimmed.substring(7) : trimmed;
  }

  Map<String, dynamic> _buildRequestBody(LlmRequest request) {
    final systemParts = <Map<String, String>>[];
    if (request.systemPrompt != null && request.systemPrompt!.trim().isNotEmpty) {
      systemParts.add({'text': request.systemPrompt!});
    }

    final contents = <Map<String, dynamic>>[];
    for (final m in request.messages) {
      if (m.role == LlmRole.system) {
        if (m.content.trim().isNotEmpty) {
          systemParts.add({'text': m.content});
        }
        continue;
      }
      contents.add({
        'role': m.role == LlmRole.user ? 'user' : 'model',
        'parts': [
          {'text': m.content},
        ],
      });
    }

    if (contents.isEmpty) {
      throw LlmException(
        'Gemini request requires at least one non-system message.',
        providerId: providerId,
      );
    }

    final generationConfig = <String, dynamic>{
      if (request.temperature != null) 'temperature': request.temperature,
      if (request.maxTokens != null && request.maxTokens! > 0)
        'maxOutputTokens': request.maxTokens,
    };

    final body = <String, dynamic>{
      'contents': contents,
      if (systemParts.isNotEmpty) 'systemInstruction': {'parts': systemParts},
      if (generationConfig.isNotEmpty) 'generationConfig': generationConfig,
    };

    if (request.extraParams != null && request.extraParams!.isNotEmpty) {
      for (final entry in request.extraParams!.entries) {
        if (entry.key == 'generationConfig' && entry.value is Map) {
          generationConfig.addAll(Map<String, dynamic>.from(entry.value as Map));
          body['generationConfig'] = generationConfig;
        } else if (entry.key != 'contents') {
          body[entry.key] = entry.value;
        }
      }
    }

    return body;
  }

  Never _throwHttpError(int? statusCode, dynamic rawBody) {
    final safeBody = redactSecrets(rawBody?.toString() ?? '', secret: apiKey);
    if (statusCode == 401 || statusCode == 403) {
      throw LlmAuthException(
        'Gemini authorization failed ($statusCode): $safeBody',
        providerId: providerId,
        statusCode: statusCode,
        originalError: safeBody,
      );
    }
    if (statusCode == 429) {
      throw LlmRateLimitException(
        'Gemini rate limit exceeded (429): $safeBody',
        providerId: providerId,
        statusCode: statusCode,
        originalError: safeBody,
      );
    }
    throw LlmException(
      'Gemini request failed ($statusCode): $safeBody',
      providerId: providerId,
      statusCode: statusCode,
      originalError: safeBody,
    );
  }

  String _extractCandidateText(Map<String, dynamic> data, {bool strict = true}) {
    final promptFeedback = data['promptFeedback'];
    if (promptFeedback is Map && promptFeedback['blockReason'] != null) {
      throw LlmException(
        'Gemini blocked prompt: ${promptFeedback['blockReason']}',
        providerId: providerId,
        originalError: promptFeedback,
      );
    }

    final candidates = data['candidates'];
    if (candidates is! List || candidates.isEmpty) {
      if (strict) {
        throw LlmException(
          'Gemini returned no candidates',
          providerId: providerId,
          originalError: data,
        );
      }
      return '';
    }

    final firstCandidate = candidates.first;
    if (firstCandidate is! Map) {
      return '';
    }

    final content = firstCandidate['content'];
    final parts = content is Map ? content['parts'] : null;
    final buffer = StringBuffer();
    if (parts is List) {
      for (final part in parts) {
        if (part is Map) {
          // 过滤 Gemini 2.5 thinking 模型的内部思考片段
          if (part['thought'] == true) continue;
          final partText = part['text'];
          if (partText is String) {
            buffer.write(partText);
          }
        }
      }
    }

    final finishReason = firstCandidate['finishReason']?.toString();
    if (buffer.isEmpty &&
        finishReason != null &&
        (finishReason == 'SAFETY' ||
            finishReason == 'RECITATION' ||
            finishReason == 'PROHIBITED_CONTENT' ||
            finishReason == 'BLOCKLIST')) {
      throw LlmException(
        'Gemini blocked response with finishReason: $finishReason',
        providerId: providerId,
        originalError: firstCandidate,
      );
    }

    return buffer.toString();
  }

  @override
  Future<LlmResponse> generateText(LlmRequest request) async {
    try {
      final url =
          'https://generativelanguage.googleapis.com/v1beta/models/$_normalizedModel:generateContent';
      final body = _buildRequestBody(request);

      final response = await _dio.post<dynamic>(
        url,
        data: body,
        options: Options(
          headers: {
            'Content-Type': 'application/json',
            if (apiKey.isNotEmpty) 'x-goog-api-key': apiKey,
          },
          validateStatus: (_) => true,
        ),
      );

      if (response.statusCode != 200) {
        _throwHttpError(response.statusCode, response.data);
      }

      final data = tryDecodeJsonMap(response.data);
      if (data == null) {
        throw LlmException(
          'Gemini returned non-JSON response payload',
          providerId: providerId,
          statusCode: response.statusCode,
        );
      }

      final text = _extractCandidateText(data, strict: true);
      final usageMetadata = data['usageMetadata'] is Map
          ? Map<String, dynamic>.from(data['usageMetadata'] as Map)
          : null;

      return LlmResponse(
        text: text,
        promptTokens: (usageMetadata?['promptTokenCount'] as num?)?.toInt(),
        completionTokens:
            (usageMetadata?['candidatesTokenCount'] as num?)?.toInt(),
        rawResponse: data,
      );
    } on LlmException {
      rethrow;
    } on DioException catch (e) {
      final safeMsg = redactSecrets(e.message ?? e.type.name, secret: apiKey);
      debugPrint('GeminiProvider.generateText DioException: $safeMsg');
      throw LlmException(
        'Gemini request failed: $safeMsg',
        providerId: providerId,
        statusCode: e.response?.statusCode,
      );
    } catch (e) {
      final safeMsg = redactSecrets(e.toString(), secret: apiKey);
      debugPrint('GeminiProvider.generateText failed: $safeMsg');
      throw LlmException(
        'Gemini request failed: $safeMsg',
        providerId: providerId,
      );
    }
  }

  @override
  Stream<String> generateStream(LlmRequest request) {
    final cancelToken = CancelToken();
    late final StreamController<String> controller;

    controller = StreamController<String>(
      onCancel: () {
        if (!cancelToken.isCancelled) {
          cancelToken.cancel('Stream subscription cancelled');
        }
      },
    );

    () async {
      try {
        final url =
            'https://generativelanguage.googleapis.com/v1beta/models/$_normalizedModel:streamGenerateContent?alt=sse';
        final body = _buildRequestBody(request);

        final response = await _dio.post<ResponseBody>(
          url,
          data: body,
          cancelToken: cancelToken,
          options: Options(
            responseType: ResponseType.stream,
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'text/event-stream',
              if (apiKey.isNotEmpty) 'x-goog-api-key': apiKey,
            },
            validateStatus: (_) => true,
          ),
        );

        final responseBody = response.data;
        if (response.statusCode != 200) {
          final errText = responseBody != null
              ? await readStreamAsString(responseBody.stream)
              : '';
          _throwHttpError(response.statusCode, errText);
        }

        if (responseBody == null) {
          throw LlmException(
            'Gemini stream response body is empty',
            providerId: providerId,
            statusCode: response.statusCode,
          );
        }

        await for (final payload in parseSseDataStream(responseBody.stream)) {
          if (controller.isClosed) break;
          final data = tryDecodeJsonMap(payload);
          if (data == null) continue;
          if (data['error'] != null) {
            _throwHttpError(response.statusCode, data['error']);
          }
          final chunkText = _extractCandidateText(data, strict: false);
          if (chunkText.isNotEmpty && !controller.isClosed) {
            controller.add(chunkText);
          }
        }
      } on LlmException catch (e, st) {
        if (!controller.isClosed) controller.addError(e, st);
      } on DioException catch (e, st) {
        if (e.type == DioExceptionType.cancel) return;
        final safeMsg = redactSecrets(e.message ?? e.type.name, secret: apiKey);
        if (!controller.isClosed) {
          controller.addError(
            LlmException(
              'Gemini stream failed: $safeMsg',
              providerId: providerId,
              statusCode: e.response?.statusCode,
            ),
            st,
          );
        }
      } catch (e, st) {
        final safeMsg = redactSecrets(e.toString(), secret: apiKey);
        if (!controller.isClosed) {
          controller.addError(
            LlmException(
              'Gemini stream failed: $safeMsg',
              providerId: providerId,
            ),
            st,
          );
        }
      } finally {
        if (!controller.isClosed) {
          await controller.close();
        }
      }
    }();

    return controller.stream;
  }

  @override
  void close({bool force = false}) {
    if (_ownsDio) {
      _dio.close(force: force);
    }
  }
}
