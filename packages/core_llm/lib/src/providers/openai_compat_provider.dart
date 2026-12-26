import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../contract/i_llm_provider.dart';
import '../contract/llm_exception.dart';
import '../contract/llm_models.dart';
import 'sse_stream_parser.dart';

/// OpenAI API Compatible Provider (Supports DeepSeek, ChatGPT, Moonshot, Ollama, etc.)
class OpenAiCompatProvider implements ILlmProvider {
  final String apiKey;
  final String baseUrl;
  final String modelName;
  final String _customProviderId;
  final Dio _dio;
  final bool _ownsDio;

  OpenAiCompatProvider({
    required this.apiKey,
    this.baseUrl = 'https://api.openai.com/v1',
    this.modelName = 'gpt-4o-mini',
    String? providerId,
    Dio? dio,
    Duration connectTimeout = const Duration(seconds: 15),
    Duration receiveTimeout = const Duration(seconds: 90),
    Duration sendTimeout = const Duration(seconds: 30),
  })  : _customProviderId = providerId ?? 'openai_compat',
        _ownsDio = dio == null,
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: connectTimeout,
                receiveTimeout: receiveTimeout,
                sendTimeout: kIsWeb ? null : sendTimeout,
              ),
            );

  @override
  String get providerId => _customProviderId;

  String get _endpoint {
    final trimmed = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed.endsWith('/chat/completions')) {
      return trimmed;
    }
    return '$trimmed/chat/completions';
  }

  Map<String, dynamic> _buildRequestBody(
    LlmRequest request, {
    required bool stream,
  }) {
    final messages = <Map<String, dynamic>>[];
    if (request.systemPrompt != null && request.systemPrompt!.trim().isNotEmpty) {
      messages.add({
        'role': 'system',
        'content': request.systemPrompt,
      });
    }

    for (final m in request.messages) {
      messages.add({
        'role': m.role.name,
        'content': m.content,
      });
    }

    if (messages.isEmpty) {
      throw LlmException(
        'OpenAI compatible request requires at least one message.',
        providerId: providerId,
      );
    }

    final body = <String, dynamic>{
      if (request.extraParams != null) ...request.extraParams!,
      'model': modelName.trim(),
      'messages': messages,
      if (request.temperature != null) 'temperature': request.temperature,
      if (request.maxTokens != null && request.maxTokens! > 0)
        'max_tokens': request.maxTokens,
      'stream': stream,
    };

    return body;
  }

  Never _throwHttpError(int? statusCode, dynamic rawBody) {
    final safeBody = redactSecrets(rawBody?.toString() ?? '', secret: apiKey);
    if (statusCode == 401 || statusCode == 403) {
      throw LlmAuthException(
        'OpenAI compatible auth failed ($statusCode): $safeBody',
        providerId: providerId,
        statusCode: statusCode,
        originalError: safeBody,
      );
    }
    if (statusCode == 429) {
      throw LlmRateLimitException(
        'Rate limit exceeded (429): $safeBody',
        providerId: providerId,
        statusCode: statusCode,
        originalError: safeBody,
      );
    }
    throw LlmException(
      'Request failed with status $statusCode: $safeBody',
      providerId: providerId,
      statusCode: statusCode,
      originalError: safeBody,
    );
  }

  static String _extractContentText(dynamic content) {
    if (content is String) return content;
    if (content is List) {
      final buffer = StringBuffer();
      for (final block in content) {
        if (block is String) {
          buffer.write(block);
        } else if (block is Map) {
          final text = block['text'];
          if (text is String) buffer.write(text);
        }
      }
      return buffer.toString();
    }
    return '';
  }

  @override
  Future<LlmResponse> generateText(LlmRequest request) async {
    try {
      final body = _buildRequestBody(request, stream: false);

      final response = await _dio.post<dynamic>(
        _endpoint,
        data: body,
        options: Options(
          headers: {
            'Content-Type': 'application/json',
            if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey',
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
          'OpenAI compatible endpoint returned non-JSON response payload',
          providerId: providerId,
          statusCode: response.statusCode,
        );
      }

      final choices = data['choices'];
      if (choices is! List || choices.isEmpty) {
        throw LlmException(
          'No choices returned in completion',
          providerId: providerId,
          originalError: data,
        );
      }

      final firstChoice = choices.first;
      final message = firstChoice is Map ? firstChoice['message'] : null;
      final text = message is Map ? _extractContentText(message['content']) : '';

      final usage = data['usage'] is Map
          ? Map<String, dynamic>.from(data['usage'] as Map)
          : null;

      return LlmResponse(
        text: text,
        promptTokens: (usage?['prompt_tokens'] as num?)?.toInt(),
        completionTokens: (usage?['completion_tokens'] as num?)?.toInt(),
        rawResponse: data,
      );
    } on LlmException {
      rethrow;
    } on DioException catch (e) {
      final safeMsg = redactSecrets(e.message ?? e.type.name, secret: apiKey);
      debugPrint('OpenAiCompatProvider.generateText DioException: $safeMsg');
      throw LlmException(
        'OpenAI compat request failed: $safeMsg',
        providerId: providerId,
        statusCode: e.response?.statusCode,
      );
    } catch (e) {
      final safeMsg = redactSecrets(e.toString(), secret: apiKey);
      debugPrint('OpenAiCompatProvider.generateText failed: $safeMsg');
      throw LlmException(
        'OpenAI compat request failed: $safeMsg',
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
        final body = _buildRequestBody(request, stream: true);

        final response = await _dio.post<ResponseBody>(
          _endpoint,
          data: body,
          cancelToken: cancelToken,
          options: Options(
            responseType: ResponseType.stream,
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'text/event-stream',
              if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey',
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
            'OpenAI compatible stream response body is empty',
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
          final choices = data['choices'];
          if (choices is! List || choices.isEmpty) continue;
          final firstChoice = choices.first;
          if (firstChoice is! Map) continue;
          final delta = firstChoice['delta'];
          if (delta is Map) {
            final chunkText = _extractContentText(delta['content']);
            if (chunkText.isNotEmpty && !controller.isClosed) {
              controller.add(chunkText);
            }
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
              'OpenAI compat stream failed: $safeMsg',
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
              'OpenAI compat stream failed: $safeMsg',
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
