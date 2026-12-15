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
import 'package:ollama_chat/features/llm_providers/ollama_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() {
    messenger.setMockMethodCallHandler(AgentService.channel, null);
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
              'message': {'content': 'Результат готов.'},
              'done': true,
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
      expect(deltas.map((delta) => delta.text).join(), 'Результат готов.');
      expect(steps.map((step) => step.tool), [
        AgentTool.search,
        AgentTool.python,
      ]);
      expect(steps.first.sources.single.url.host, 'www.python.org');
      expect((steps.last.artifacts.single as AgentTable).rows, [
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
      expect(calls.map((call) => call.method), ['runPython', 'closePython']);
    },
  );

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
      expect(steps.single.error, 'Выполнение остановлено.');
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
  List<AgentStep> steps,
) => AgentService(OllamaService(client), AgentWeb(client)).respond(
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
