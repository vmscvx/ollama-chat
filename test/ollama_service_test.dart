import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ollama_chat/core/agent_models.dart';
import 'package:ollama_chat/core/models.dart';
import 'package:ollama_chat/features/llm_providers/ollama_service.dart';

void main() {
  test('теги размышлений могут быть разбиты между частями ответа', () {
    final parser = ThinkParser();
    final parts = [
      parser.add('До <th'),
      parser.add('ink>Мысль</th'),
      parser.add('ink>Ответ. <'),
      parser.finish(),
    ];
    expect(parts.map((part) => part.text).join(), 'До Ответ. <');
    expect(parts.map((part) => part.thinking).join(), 'Мысль');
  });

  test(
    'Ollama получает параметры, промпт и фото и возвращает два вида текста',
    () async {
      final base = Uri.parse('https://example.test/ollama/v1');
      final client = MockClient((request) async {
        expect(request.url.path, '/ollama/api/chat');
        expect(request.followRedirects, isFalse);
        expect(jsonDecode(request.body), {
          'model': 'vision:latest',
          'stream': true,
          'options': {'num_ctx': 16384, 'repeat_penalty': 1.1},
          'messages': [
            {'role': 'system', 'content': 'Рассмотри внимательно.'},
            {
              'role': 'user',
              'content': 'Что здесь?',
              'images': ['AQID'],
            },
          ],
        });
        return http.Response(
          '''{"message":{"thinking":"Анализ"},"done":false}
{"message":{"content":"Ответ"},"done":false}
{"done":true,"prompt_eval_count":110,"prompt_eval_cached_count":80,"eval_count":18}
''',
          200,
          headers: {'content-type': 'application/x-ndjson; charset=utf-8'},
        );
      });
      addTearDown(client.close);
      OllamaTurnStats? stats;
      final result = await OllamaService(client)
          .chat(
            base: base,
            model: 'vision:latest',
            settings: const GenerationSettings(
              prompt: 'Рассмотри внимательно.',
              context: 16384,
              repeatPenalty: 1.1,
            ),
            messages: [
              ChatMessage(
                id: '1',
                role: MessageRole.user,
                text: 'Что здесь?',
                photo: PhotoAttachment(Uint8List.fromList([1, 2, 3])),
              ),
            ],
            includePhotos: true,
            abort: Completer<void>().future,
            onDone: (value) => stats = value,
          )
          .toList();
      expect(result.map((delta) => delta.text).join(), 'Ответ');
      expect(result.map((delta) => delta.thinking).join(), 'Анализ');
      expect(stats?.promptTokens, 110);
      expect(stats?.outputTokens, 18);
    },
  );

  test(
    'окно берётся из запущенной модели, а старый сервер может его не вернуть',
    () async {
      final client = MockClient((request) async {
        expect(request.url.path, '/ollama/api/ps');
        return http.Response(
          '{"models":[{"model":"other:latest","context_length":4096},'
          '{"name":"older:latest"},'
          '{"name":"vision:latest","context_length":32768}]}',
          200,
        );
      });
      addTearDown(client.close);
      final ollama = OllamaService(client);
      final base = Uri.parse('https://example.test/ollama/v1');
      expect(await ollama.runningContext(base, 'vision:latest'), 32768);
      expect(await ollama.runningContext(base, 'older:latest'), isNull);
      expect(await ollama.runningContext(base, 'missing:latest'), isNull);
    },
  );

  test('поток без done сообщает об обрыве после частичного ответа', () async {
    final client = MockClient((request) async {
      expect(request.body, isNot(contains('images')));
      return http.Response(
        '{"message":{"content":"partial"},"done":false}\n',
        200,
      );
    });
    addTearDown(client.close);
    final stream = OllamaService(client).chat(
      base: Uri.parse('http://127.0.0.1:11434'),
      model: 'text',
      settings: const GenerationSettings(),
      messages: [
        ChatMessage(
          id: '1',
          role: MessageRole.user,
          text: 'Test',
          photo: PhotoAttachment(Uint8List.fromList([1])),
        ),
      ],
      includePhotos: false,
      abort: Completer<void>().future,
    );
    await expectLater(
      stream,
      emitsInOrder([
        isA<ChatDelta>().having((delta) => delta.text, 'text', 'partial'),
        isA<ChatDelta>(),
        emitsError(isA<OllamaException>()),
        emitsDone,
      ]),
    );
  });
}
