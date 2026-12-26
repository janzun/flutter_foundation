import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:core_llm/core_llm.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class MockLlmProvider implements ILlmProvider {
  bool closed = false;

  @override
  String get providerId => 'mock';

  @override
  Future<LlmResponse> generateText(LlmRequest request) async {
    return LlmResponse(
      text: 'Mock response for: ${request.messages.first.content}',
      promptTokens: 10,
      completionTokens: 20,
    );
  }

  @override
  Stream<String> generateStream(LlmRequest request) async* {
    yield 'Hello ';
    yield 'world!';
  }

  @override
  void close({bool force = false}) {
    closed = true;
  }
}

class _FakeHttpAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) handler;

  RequestOptions? lastOptions;
  String? lastBody;

  _FakeHttpAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    lastOptions = options;
    if (requestStream != null) {
      final bytes = await requestStream.expand((c) => c).toList();
      lastBody = utf8.decode(bytes);
    } else {
      lastBody = null;
    }
    return handler(options, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) {}
}

class _StaticTextProvider implements ILlmProvider {
  final String reply;
  _StaticTextProvider(this.reply);

  @override
  String get providerId => 'static';

  @override
  Future<LlmResponse> generateText(LlmRequest request) async =>
      LlmResponse(text: reply);

  @override
  Stream<String> generateStream(LlmRequest request) async* {
    yield reply;
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('CoreLlm Models & Client Tests', () {
    test('LlmChatMessage and LlmRequest helpers work', () {
      final userMsg = LlmChatMessage.user('Hi');
      expect(userMsg.role, LlmRole.user);
      expect(userMsg.content, 'Hi');
      expect(userMsg.toJson()['role'], 'user');

      final req = LlmRequest.prompt('Test prompt', systemPrompt: 'System rule');
      expect(req.messages.length, 1);
      expect(req.messages.first.content, 'Test prompt');
      expect(req.systemPrompt, 'System rule');
    });

    test('CoreLlmClient delegates to provider and closes cleanly', () async {
      final provider = MockLlmProvider();
      final client = CoreLlmClient(provider);
      final res = await client.generate(LlmRequest.prompt('Ping'));
      expect(res.text, 'Mock response for: Ping');
      expect(res.promptTokens, 10);

      final chunks =
          await client.generateStream(LlmRequest.prompt('Stream')).toList();
      expect(chunks.join(), 'Hello world!');

      client.close();
      expect(provider.closed, isTrue);
    });
  });

  group('GeminiProvider Tests', () {
    test(
      'sends x-goog-api-key header, maps system role to systemInstruction, filters thought parts',
      () async {
        final adapter = _FakeHttpAdapter((options, _, _) async {
          return ResponseBody.fromString(
            jsonEncode({
              'candidates': [
                {
                  'content': {
                    'parts': [
                      {'thought': true, 'text': 'internal reasoning'},
                      {'text': 'Hello '},
                      {'text': 'Gemini'},
                    ],
                  },
                },
              ],
              'usageMetadata': {
                'promptTokenCount': 12,
                'candidatesTokenCount': 5,
              },
            }),
            200,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType],
            },
          );
        });
        final dio = Dio()..httpClientAdapter = adapter;
        final provider = GeminiProvider(
          apiKey: 'secret-gemini-key',
          modelName: 'models/gemini-2.5-flash',
          dio: dio,
        );

        final res = await provider.generateText(
          LlmRequest(
            systemPrompt: 'Global rule',
            messages: [
              LlmChatMessage.system('Extra system'),
              LlmChatMessage.user('Hi'),
            ],
          ),
        );

        expect(res.text, 'Hello Gemini');
        expect(res.promptTokens, 12);
        expect(res.completionTokens, 5);
        expect(adapter.lastOptions!.uri.toString(), isNot(contains('key=')));
        expect(
          adapter.lastOptions!.headers['x-goog-api-key'],
          'secret-gemini-key',
        );
        final sent = jsonDecode(adapter.lastBody!) as Map<String, dynamic>;
        expect(sent['systemInstruction']['parts'], hasLength(2));
        expect(sent['contents'], hasLength(1));
        expect(sent['contents'][0]['role'], 'user');
      },
    );

    test('throws LlmException on safety block and redacts apiKey on 500', () async {
      final safetyAdapter = _FakeHttpAdapter((_, _, _) async {
        return ResponseBody.fromString(
          jsonEncode({
            'candidates': [
              {'finishReason': 'SAFETY', 'content': {'parts': []}},
            ],
          }),
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
      });
      final safetyProvider = GeminiProvider(
        apiKey: 'top-secret-key',
        dio: Dio()..httpClientAdapter = safetyAdapter,
      );
      await expectLater(
        safetyProvider.generateText(LlmRequest.prompt('blocked')),
        throwsA(
          isA<LlmException>().having((e) => e.message, 'message', contains('SAFETY')),
        ),
      );

      final errAdapter = _FakeHttpAdapter((_, _, _) async {
        return ResponseBody.fromString(
          'upstream error for key=top-secret-key',
          503,
        );
      });
      final errProvider = GeminiProvider(
        apiKey: 'top-secret-key',
        dio: Dio()..httpClientAdapter = errAdapter,
      );
      await expectLater(
        errProvider.generateText(LlmRequest.prompt('fail')),
        throwsA(
          isA<LlmException>()
              .having((e) => e.statusCode, 'statusCode', 503)
              .having((e) => e.message, 'message', isNot(contains('top-secret-key'))),
        ),
      );
    });

    test('streams real SSE chunks including split multi-byte UTF-8', () async {
      final chunk1 = utf8.encode(
        'data: ${jsonEncode({'candidates': [{'content': {'parts': [{'text': '你好'}]}}]})}\n\n',
      );
      final chunk2 = utf8.encode(
        'data: ${jsonEncode({'candidates': [{'content': {'parts': [{'text': '世界'}]}}]})}\n\n',
      );
      // Split right in the middle of a 3-byte UTF-8 character
      final splitAt = chunk1.length - 8;
      final adapter = _FakeHttpAdapter((options, _, _) async {
        expect(options.uri.toString(), contains('alt=sse'));
        return ResponseBody(
          Stream<Uint8List>.fromIterable([
            Uint8List.fromList(chunk1.sublist(0, splitAt)),
            Uint8List.fromList(chunk1.sublist(splitAt)),
            Uint8List.fromList(chunk2),
          ]),
          200,
        );
      });

      final provider = GeminiProvider(
        apiKey: 'k',
        dio: Dio()..httpClientAdapter = adapter,
      );

      final chunks =
          await provider.generateStream(LlmRequest.prompt('hi')).toList();
      expect(chunks, ['你好', '世界']);
    });
  });

  group('OpenAiCompatProvider Tests', () {
    test(
      'normalizes baseUrl, parses list content blocks, prevents stream override',
      () async {
        final adapter = _FakeHttpAdapter((options, _, _) async {
          return ResponseBody.fromString(
            jsonEncode({
              'choices': [
                {
                  'message': {
                    'content': [
                      {'type': 'text', 'text': 'Part A '},
                      {'type': 'text', 'text': 'Part B'},
                    ],
                  },
                },
              ],
              'usage': {'prompt_tokens': 7, 'completion_tokens': 3},
            }),
            200,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType],
            },
          );
        });

        final provider = OpenAiCompatProvider(
          apiKey: 'sk-test-secret',
          baseUrl: 'https://example.com/v1///',
          dio: Dio()..httpClientAdapter = adapter,
        );

        final res = await provider.generateText(
          LlmRequest.prompt(
            'hi',
            extraParams: const {'stream': true, 'top_p': 0.9},
          ),
        );

        expect(res.text, 'Part A Part B');
        expect(
          adapter.lastOptions!.uri.toString(),
          'https://example.com/v1/chat/completions',
        );
        final sent = jsonDecode(adapter.lastBody!) as Map<String, dynamic>;
        expect(sent['stream'], isFalse);
        expect(sent['top_p'], 0.9);
      },
    );

    test('streams real SSE deltas until [DONE]', () async {
      final sse = [
        'data: ${jsonEncode({'choices': [{'delta': {'content': 'Hello '}}]})}\n\n',
        'data: ${jsonEncode({'choices': [{'delta': {'content': 'OpenAI'}}]})}\n\n',
        'data: [DONE]\n\n',
      ];
      final adapter = _FakeHttpAdapter((_, _, _) async {
        return ResponseBody(
          Stream<Uint8List>.fromIterable(
            sse.map((s) => Uint8List.fromList(utf8.encode(s))),
          ),
          200,
        );
      });

      final provider = OpenAiCompatProvider(
        apiKey: 'sk-test',
        baseUrl: 'https://example.com/v1/chat/completions',
        dio: Dio()..httpClientAdapter = adapter,
      );

      final chunks =
          await provider.generateStream(LlmRequest.prompt('hi')).toList();
      expect(chunks, ['Hello ', 'OpenAI']);
    });
  });

  group('SummaryHelper Tests', () {
    test('detectLanguage handles mixed English, Chinese, Japanese, Korean', () {
      expect(
        SummaryHelper.detectLanguage(
          'Today we discussed the Q4 roadmap with Zhang San (张三) and finalized launch dates.',
        ),
        'en',
      );
      expect(
        SummaryHelper.detectLanguage('本日の定例会議では新規事業計画と予算配分について議論しました。'),
        'ja',
      );
      expect(
        SummaryHelper.detectLanguage('오늘 회의에서는 분기별 제품 로드맵과 일정에 대해 논의했습니다.'),
        'ko',
      );
      expect(
        SummaryHelper.detectLanguage('今天的产品例会重点讨论了离线备份方案与下季度迭代计划。'),
        'zh',
      );
    });

    test('generateSummary parses structured Markdown output accurately', () async {
      const mdReply = '''```MARKDOWN
# Q4 Product Sync

## Executive Summary
Aligned on shipping backup and offline search in Q4.

## Key Discussions & Decisions
- Ship streaming zip archive in October
- Add SHA-256 verification before restore

## Action Items
- [ ] Alice to finish storage migration
- [ ] Bob to write regression tests
```''';

      final helper = SummaryHelper(_StaticTextProvider(mdReply));
      final result = await helper.generateSummary(
        'We agreed to ship backup and offline search in Q4.',
      );

      expect(result.overview, 'Aligned on shipping backup and offline search in Q4.');
      expect(result.keyPoints, [
        'Ship streaming zip archive in October',
        'Add SHA-256 verification before restore',
      ]);
      expect(result.actionItems, [
        'Alice to finish storage migration',
        'Bob to write regression tests',
      ]);
    });

    test('parseSummaryResponse supports JSON and defensive fromJson', () {
      final parsed = SummaryHelper.parseSummaryResponse(
        '```JSON\n{"overview":"Done","keyPoints":"Single point","actionItems":[123, null, "Task A"]}\n```',
      );
      expect(parsed.overview, 'Done');
      expect(parsed.keyPoints, ['Single point']);
      expect(parsed.actionItems, ['123', 'Task A']);
    });

    test('MeetingSummaryResult markdown and json roundtrip', () {
      const summary = MeetingSummaryResult(
        overview: 'Overview test',
        keyPoints: ['Point 1', 'Point 2'],
        actionItems: ['Item 1'],
      );
      final md = summary.toFormattedMarkdown();
      expect(md.contains('Overview test'), isTrue);
      expect(md.contains('Point 1'), isTrue);
      expect(md.contains('- [ ] Item 1'), isTrue);

      final json = summary.toJson();
      final restored = MeetingSummaryResult.fromJson(json);
      expect(restored.overview, 'Overview test');
      expect(restored.keyPoints.length, 2);
    });
  });
}
