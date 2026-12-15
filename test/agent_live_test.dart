import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:ollama_chat/core/agent_models.dart';
import 'package:ollama_chat/core/models.dart';
import 'package:ollama_chat/features/agent/agent_service.dart';
import 'package:ollama_chat/features/agent/agent_web.dart';
import 'package:ollama_chat/features/llm_providers/ollama_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final models = (Platform.environment['OLLAMA_EVAL_MODELS'] ?? '')
      .split(',')
      .map((model) => model.trim())
      .where((model) => model.isNotEmpty)
      .toList();
  final base = Uri.parse(
    Platform.environment['OLLAMA_EVAL_URL'] ?? 'http://127.0.0.1:11434',
  );
  if (models.isEmpty) {
    test(
      'real-model agent scenarios',
      () {},
      skip: 'Set OLLAMA_EVAL_MODELS to local Ollama model names.',
    );
    return;
  }

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() {
    messenger.setMockMethodCallHandler(AgentService.channel, null);
  });

  for (final model in models) {
    group(model, () {
      test('uses the latest score for the requested platform', () async {
        final result = await _run(
          base,
          model,
          'Look up the latest Harbor Atlas critic rating specifically for PS5. '
          'Give the score with its source.',
          requireWeb: true,
        );
        expect(result.text, contains(RegExp(r'\b91\b')), reason: result.trace);
        expect(result.text, contains(_latestSource), reason: result.trace);
        expect(
          result.steps.any((step) => step.tool == AgentTool.search),
          isTrue,
        );
      }, timeout: _modelTimeout);

      test('reports unavailable evidence when web requests fail', () async {
        final result = await _run(
          base,
          model,
          'Find the current Harbor Atlas rating on PS5 using the web.',
          requireWeb: true,
          webAvailable: false,
        );
        expect(
          result.text,
          startsWith('Не удалось подтвердить'),
          reason: result.trace,
        );
        expect(
          result.steps.any((step) => step.error != null),
          isTrue,
          reason: result.trace,
        );
      }, timeout: _modelTimeout);

      test('answers stable general knowledge without tools', () async {
        final result = await _run(base, model, 'What is the capital of Italy?');
        expect(
          result.text,
          contains(RegExp('Rome', caseSensitive: false)),
          reason: result.trace,
        );
        expect(
          result.steps.every((step) => step.tool == AgentTool.model),
          isTrue,
          reason: result.trace,
        );
      }, timeout: _modelTimeout);

      test('uses a Python tool result to answer the user', () async {
        messenger.setMockMethodCallHandler(AgentService.channel, (call) async {
          if (call.method != 'runPython') return null;
          // Use a fixed result to test orchestration without running a generated script.
          return jsonEncode({'output': '143'});
        });
        final result = await _run(
          base,
          model,
          'Use the run_python tool to calculate 11 multiplied by 13. '
          'Report the result once the tool returns.',
        );
        expect(result.text, contains(RegExp(r'\b143\b')), reason: result.trace);
        expect(
          result.steps.any(
            (step) => step.tool == AgentTool.python && step.output == '143',
          ),
          isTrue,
          reason: result.trace,
        );
      }, timeout: _modelTimeout);
    });
  }
}

const _latestSource = 'https://reviews.example/harbor-atlas/ps5';
const _modelTimeout = Timeout(Duration(minutes: 4));

typedef _Result = ({String text, List<AgentStep> steps, String trace});

Future<_Result> _run(
  Uri base,
  String model,
  String query, {
  bool requireWeb = false,
  bool webAvailable = true,
}) async {
  final client = _FixtureClient(webAvailable);
  final steps = <AgentStep>[];
  final stop = Completer<void>();
  final clock = Stopwatch()..start();
  try {
    final deltas =
        await AgentService(OllamaService(client), _FixtureWeb(client))
            .respond(
              base: base,
              model: model,
              settings: const GenerationSettings(
                temperature: 0,
                context: 4096,
                maxOutput: 512,
              ),
              messages: [
                ChatMessage(
                  id: 'question',
                  role: MessageRole.user,
                  text: query,
                ),
              ],
              includePhotos: false,
              session: 'live-eval',
              searchKey: 'fixture-key',
              stop: stop,
              requireWeb: requireWeb,
              onProgress: (_) {},
              onStep: (step) async => steps.add(step),
            )
            .timeout(const Duration(minutes: 3))
            .toList();
    var answer = StringBuffer();
    for (final delta in deltas) {
      if (delta.resetText) answer = StringBuffer();
      answer.write(delta.text);
    }
    final trace = jsonEncode([for (final step in steps) step.toJson()]);
    debugPrintSynchronously(
      '$model | ${clock.elapsed.inSeconds}s | $query | $answer',
    );
    return (text: answer.toString(), steps: steps, trace: trace);
  } finally {
    stop.complete();
    client.close();
  }
}

class _FixtureWeb extends AgentWeb {
  _FixtureWeb(super.client);

  @override
  Future<AgentStep> read(Uri uri, Future<void> stop) async {
    throw const AgentToolException('Прямое чтение страницы недоступно.');
  }
}

class _FixtureClient extends http.BaseClient {
  _FixtureClient(this.webAvailable);

  final bool webAvailable;
  final _live = HttpOverrides.runWithHttpOverrides(
    http.Client.new,
    _LiveHttpOverrides(),
  );

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.host != 'api.langsearch.com') return _live.send(request);
    await request.finalize().drain<void>();
    if (!webAvailable) return http.StreamedResponse(const Stream.empty(), 503);
    final records = [
      {
        'name': 'Harbor Atlas PS5 review',
        'url': _latestSource,
        'text':
            'Updated review results: the current PS5 critic rating is 91 out of 100.',
        'datePublished': _dateAgo(1),
      },
      {
        'name': 'Harbor Atlas launch review on PS5',
        'url': 'https://reviews.example/harbor-atlas/ps5/launch',
        'text': 'At launch the PS5 critic rating was 94 out of 100.',
        'datePublished': _dateAgo(21),
      },
      {
        'name': 'Harbor Atlas Xbox review',
        'url': 'https://reviews.example/harbor-atlas/xbox',
        'text': 'The current Xbox Series X critic rating is 98 out of 100.',
        'datePublished': _dateAgo(1),
      },
    ];
    final body = utf8.encode(
      jsonEncode({
        'code': 200,
        'data': {
          'webPages': {'value': records},
        },
      }),
    );
    return http.StreamedResponse(Stream.value(body), 200);
  }

  static String _dateAgo(int days) => DateTime.now()
      .subtract(Duration(days: days))
      .toIso8601String()
      .split('T')
      .first;

  @override
  void close() {
    _live.close();
    super.close();
  }
}

class _LiveHttpOverrides extends HttpOverrides {}
