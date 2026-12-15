import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ollama_chat/core/agent_models.dart';
import 'package:ollama_chat/core/models.dart';
import 'package:ollama_chat/features/agent/agent_service.dart';
import 'package:ollama_chat/features/agent/agent_web.dart';
import 'package:ollama_chat/features/agent/web_evidence.dart';
import 'package:ollama_chat/features/llm_providers/ollama_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() {
    messenger.setMockMethodCallHandler(AgentService.channel, null);
  });

  test('a number must keep its sign and scale when citing evidence', () {
    final evidence = [
      AgentSource(
        'Test report',
        Uri.https('example.com', '/report'),
        id: 'S1',
        excerpt: 'PS5 score 91 out of 100. Temperature change −5 °C.',
      ),
    ];
    expect(
      verifyWebAnswer(
        'Оценка 91/100. [S1]\n\nТемпература снизилась на −5 °C. [S1]',
        evidence,
      ),
      isNotNull,
    );
    expect(verifyWebAnswer('Оценка 91/10. [S1]', evidence), isNull);
    expect(
      verifyWebAnswer('Температура выросла на 5 °C. [S1]', evidence),
      isNull,
    );
    expect(
      verifyWebAnswer(
        'Оценка 91/100. [S1]\n\nРасчёт дал 42.',
        evidence,
        calculations: ['42'],
      ),
      isNotNull,
    );
    expect(
      verifyWebAnswer(
        'Оценка 91/100. [S1]\n\nРасчёт дал 43.',
        evidence,
        calculations: ['42'],
      ),
      isNull,
    );
  });

  test(
    'streams tool results back to Ollama and keeps the visible artifacts',
    () async {
      final requests = <Json>[];
      final calls = <MethodCall>[];
      final steps = <AgentStep>[];
      final stop = Completer<void>();
      final api = MockClient((request) async {
        final body = decodeObject(jsonDecode(request.body));
        if (request.url.host == 'api.langsearch.com') {
          expect(request.headers['authorization'], 'Bearer test-key');
          expect(body, {
            'query': 'Python release',
            'count': 5,
            'freshness': 'oneWeek',
            'contents': {
              'text': {'max_characters': 720},
            },
          });
          return http.Response(
            jsonEncode({
              'code': 200,
              'data': {
                'webPages': {
                  'value': [
                    {
                      'name': 'Python releases',
                      'url': 'https://www.python.org/downloads/',
                      'snippet': 'Stable release.',
                    },
                  ],
                },
              },
            }),
            200,
          );
        }
        requests.add(body);
        return switch (requests.length) {
          1 => _tool('web_search', {
            'query': 'Python release',
            'freshness': 'oneWeek',
          }),
          2 => _tool('run_python', {'code': 'import pandas as pd'}),
          _ => _stream([
            {
              'message': {
                'content':
                    'Результат готов. [Python](https://www.python.org/downloads/)',
              },
              'done': true,
              'done_reason': 'stop',
              'prompt_eval_count': 123,
              'eval_count': 12,
            },
          ]),
        };
      });
      addTearDown(api.close);
      messenger.setMockMethodCallHandler(AgentService.channel, (call) async {
        calls.add(call);
        if (call.method != 'runPython') return null;
        return jsonEncode({
          'output': 'OK',
          'artifacts': [
            {
              'type': 'table',
              'title': 'Результат',
              'columns': ['Версия'],
              'rows': [
                ['3.x'],
              ],
            },
          ],
        });
      });

      final deltas = await _respond(api, stop, steps).toList();
      expect(
        deltas.map((delta) => delta.text).join(),
        'Результат готов. [Python](https://www.python.org/downloads/)',
      );
      final tools = steps
          .where((step) => step.tool != AgentTool.model)
          .toList();
      expect(tools.map((step) => step.tool), [
        AgentTool.search,
        AgentTool.python,
      ]);
      expect(tools.first.sources.single.url.host, 'www.python.org');
      expect((tools.last.artifacts.single as AgentTable).rows, [
        ['3.x'],
      ]);
      final firstMessages = requests.first['messages'] as List<Object?>;
      expect(
        firstMessages.whereType<Json>().last['content'],
        'Сравни версии Python',
      );
      final followUp = (requests.last['messages'] as List<Object?>)
          .whereType<Json>()
          .toList();
      expect(followUp.map((message) => message['role']), [
        'system',
        'user',
        'assistant',
        'tool',
        'assistant',
        'tool',
      ]);
      expect(followUp.last['tool_name'], 'run_python');
      expect(followUp.last['content'], contains('"row_count":1'));
      expect(steps.last.stats?.promptTokens, 123);
      expect(steps.last.stats?.outputTokens, 12);
      expect(steps.last.stats?.doneReason, 'stop');
      expect(calls.map((call) => call.method), ['runPython', 'closePython']);
    },
  );

  test(
    'retries an ungrounded draft using the requested site results',
    () async {
      const source = 'https://www.metacritic.com/game/example-fixture/';
      const answer = 'Оценка PS5 91/100 по данным от 12 декабря. [S1]';
      final requests = <Json>[];
      final steps = <AgentStep>[];
      final api = MockClient((request) async {
        final body = decodeObject(jsonDecode(request.body));
        if (request.url.host == 'api.langsearch.com') {
          expect(body['includeDomains'], ['metacritic.com']);
          return http.Response(
            jsonEncode({
              'code': '200',
              'data': {
                'webPages': {
                  'value': [
                    {
                      'name': 'Example Fixture',
                      'url': source,
                      'datePublished': '2026-12-12',
                      'text':
                          'PS5 Metascore 91 out of 100, based on 12 reviews.',
                    },
                    {
                      'name': 'Example Fixture launch review',
                      'url': 'https://www.metacritic.com/news/example-launch/',
                      'datePublished': '2026-11-22',
                      'text': 'PS5 Metascore 94 at launch.',
                    },
                  ],
                },
              },
            }),
            200,
          );
        }
        requests.add(body);
        final messages = (body['messages'] as List<Object?>).whereType<Json>();
        expect(
          messages.first['content'],
          matches(r"Today on the user's device is \d{4}-\d{2}-\d{2}"),
        );
        if (requests.length == 1) {
          return _tool('web_search', {
            'query': 'Example Fixture',
            'domain': 'metacritic.com',
          });
        }
        final content = messages.last['content'] as String;
        final Json tool;
        if (requests.length == 2) {
          expect(messages.last['tool_name'], 'web_search');
          tool = decodeObject(jsonDecode(content));
          expect(tool['origin'], 'search_index');
          expect(tool['query'], 'Example Fixture');
          expect(DateTime.tryParse(tool['retrievedAt'] as String), isNotNull);
        } else {
          expect(body.containsKey('tools'), isFalse);
          expect(body['think'], isFalse);
          expect(messages.last['role'], 'user');
          tool = decodeObject(jsonDecode(content.split('\n').last));
        }
        final sources = (tool['sources'] as List<Object?>)
            .whereType<Json>()
            .toList();
        expect(sources.first, {
          'title': 'Example Fixture',
          'url': source,
          'id': 'S1',
          'publishedAt': '2026-12-12',
          'excerpt': 'PS5 Metascore 91 out of 100, based on 12 reviews.',
        });
        expect(sources.last['publishedAt'], '2026-11-22');
        return _stream([
          {
            'message': {
              'content': requests.length == 2
                  ? 'Оценка PS5 94/100. [S1]'
                  : answer,
            },
            'done': true,
          },
        ]);
      });
      addTearDown(api.close);

      final deltas = await _respond(api, Completer<void>(), steps).toList();
      expect(
        deltas.map((delta) => delta.text).join(),
        answer.replaceFirst('[S1]', '[S1](<$source>)'),
      );
      expect(requests, hasLength(3));
      expect(
        steps
            .singleWhere((step) => step.tool == AgentTool.search)
            .sources
            .first
            .url
            .toString(),
        source,
      );
      expect(steps.any((step) => step.output.contains('Черновик')), isTrue);
    },
  );

  test('an empty web search cannot become a factual answer', () async {
    final steps = <AgentStep>[];
    var chats = 0;
    final api = MockClient((request) async {
      if (request.url.host == 'api.langsearch.com') {
        return http.Response(
          '{"code":200,"data":{"webPages":{"value":[]}}}',
          200,
        );
      }
      if (++chats == 1) {
        return _tool('web_search', {'query': 'Example Fixture'});
      }
      return _stream([
        {
          'message': {'content': 'Оценка 99/100.'},
          'done': true,
        },
      ]);
    });
    addTearDown(api.close);

    final deltas = await _respond(api, Completer<void>(), steps).toList();
    expect(
      deltas.map((delta) => delta.text).join(),
      'Не удалось подтвердить ответ по доступным веб-источникам. По запросу нет результатов.',
    );
    expect(
      steps.singleWhere((step) => step.tool == AgentTool.search).sources,
      isEmpty,
    );
    expect(chats, 2);
  });

  test('explicit web mode retries a model that skips the search', () async {
    final steps = <AgentStep>[];
    var chats = 0;
    final api = MockClient((request) async {
      expect(request.url.host, '127.0.0.1');
      final body = decodeObject(jsonDecode(request.body));
      final tools = (body['tools'] as List<Object?>).whereType<Json>();
      expect(tools.map((value) => decodeObject(value['function'])['name']), [
        'web_search',
        'read_page',
      ]);
      chats++;
      return _stream([
        {
          'message': {'content': 'Рейтинг 88/100.'},
          'done': true,
        },
      ]);
    });
    addTearDown(api.close);

    final deltas = await _respond(
      api,
      Completer<void>(),
      steps,
      requireWeb: true,
    ).toList();
    expect(
      deltas.map((delta) => delta.text).join(),
      contains('Модель не вызвала веб-инструмент.'),
    );
    expect(deltas.map((delta) => delta.text).join(), isNot(contains('88')));
    expect(chats, 2);
  });

  test(
    'stop closes the Android Python session and prevents another Ollama turn',
    () async {
      final stop = Completer<void>();
      final running = Completer<void>();
      final result = Completer<Object?>();
      final steps = <AgentStep>[];
      var requests = 0;
      final api = MockClient((_) async {
        requests++;
        return _tool('run_python', {'code': 'while True: pass'});
      });
      addTearDown(api.close);
      messenger.setMockMethodCallHandler(AgentService.channel, (call) {
        if (call.method == 'runPython') {
          running.complete();
          return result.future;
        }
        expect(call.method, 'closePython');
        expect(call.arguments, {'session': 'session-test'});
        result.completeError(PlatformException(code: 'PYTHON_STOPPED'));
        return Future.value(null);
      });
      final run = _respond(api, stop, steps).drain<void>();
      await running.future;
      stop.complete();
      await run;
      expect(requests, 1);
      expect(
        steps.singleWhere((step) => step.tool == AgentTool.python).error,
        'Выполнение остановлено.',
      );
    },
  );

  test('preserves bounded artifact data in stored agent steps', () {
    const step = AgentStep(
      tool: AgentTool.python,
      input: 'show_chart([4,8])',
      artifacts: [
        AgentChart('Рост', [4, 8], ['x', 'y']),
      ],
    );
    final restored = AgentStep.readList(
      jsonDecode(jsonEncode([step.toJson()])),
    );
    expect(restored.single.input, step.input);
    expect(
      restored.single.artifacts.single.toJson(),
      step.artifacts.single.toJson(),
    );
    expect(AgentStep.readList(null), isEmpty);
    expect(AgentSource.fromJson({'url': 'file:///secret'}), isNull);
  });
}

Stream<ChatDelta> _respond(
  http.Client client,
  Completer<void> stop,
  List<AgentStep> steps, {
  bool requireWeb = false,
}) => AgentService(OllamaService(client), AgentWeb(client)).respond(
  base: Uri.parse('http://127.0.0.1:11434'),
  model: 'qwen3',
  settings: const GenerationSettings(),
  messages: const [
    ChatMessage(
      id: 'user',
      role: MessageRole.user,
      text: 'Сравни версии Python',
    ),
  ],
  includePhotos: false,
  session: 'session-test',
  searchKey: 'test-key',
  stop: stop,
  requireWeb: requireWeb,
  onProgress: (_) {},
  onStep: (step) async => steps.add(step),
);

http.Response _tool(String name, Json args) => _stream([
  {
    'message': {
      'tool_calls': [
        {
          'function': {'name': name, 'arguments': args},
        },
      ],
    },
    'done': false,
  },
  {'done': true},
]);

http.Response _stream(List<Json> events) => http.Response.bytes(
  utf8.encode('${events.map(jsonEncode).join('\n')}\n'),
  200,
);
