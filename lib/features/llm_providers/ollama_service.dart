import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/agent_models.dart';
import '../../core/models.dart';

class OllamaException implements Exception {
  const OllamaException(this.message);

  final String message;
}

class ChatDelta {
  const ChatDelta({
    this.text = '',
    this.thinking = '',
    this.toolCalls = const [],
    this.wireContent = '',
    this.resetText = false,
  });

  final String text;
  final String thinking;
  final List<Json> toolCalls;
  final String wireContent;
  final bool resetText;
}

class OllamaService {
  OllamaService(this._http);

  final http.Client _http;

  Future<List<String>> models(Uri base) async {
    final json = await _jsonRequest('GET', _endpoint(base, 'tags'));
    final models = json['models'] as List<Object?>;
    return [for (final model in models) decodeObject(model)['name'] as String]
      ..sort();
  }

  Future<Set<String>> capabilities(Uri base, String model) async {
    final json = await _jsonRequest(
      'POST',
      _endpoint(base, 'show'),
      body: {'model': model},
    );
    return (json['capabilities'] as List<Object?>? ?? const [])
        .whereType<String>()
        .toSet();
  }

  Future<bool> hasVision(Uri base, String model) async =>
      (await capabilities(base, model)).contains('vision');

  Future<int?> runningContext(Uri base, String model) async {
    try {
      final result = await _jsonRequest(
        'GET',
        _endpoint(base, 'ps'),
        timeout: const Duration(seconds: 2),
      );
      if (result['models'] case final List<Object?> models) {
        final name = model.toLowerCase();
        for (final entry in models.whereType<Json>()) {
          if ([
            entry['name'],
            entry['model'],
          ].whereType<String>().any((value) => value.toLowerCase() == name)) {
            if (entry['context_length'] case final int length when length > 0) {
              return length;
            }
          }
        }
      }
    } on Object {
      // Older servers and disconnected tunnels may lack this optional metadata.
    }
    return null;
  }

  Stream<ChatDelta> chat({
    required Uri base,
    required String model,
    required GenerationSettings settings,
    required List<ChatMessage> messages,
    required bool includePhotos,
    required Future<void> abort,
    List<Json> tools = const [],
    List<Json> continuation = const [],
    String? toolInstructions,
    bool? think,
    void Function(OllamaTurnStats stats)? onDone,
  }) async* {
    final uri = _endpoint(base, 'chat');
    final request = http.AbortableRequest('POST', uri, abortTrigger: abort)
      ..followRedirects = false
      ..headers['Content-Type'] = 'application/json'
      ..body = jsonEncode({
        'model': model,
        'stream': true,
        'options': settings.ollamaOptions,
        'think': ?think,
        if (tools.isNotEmpty) 'tools': tools,
        'messages': [
          if (toolInstructions != null)
            {
              'role': 'system',
              'content': [settings.prompt, toolInstructions]
                  .whereType<String>()
                  .where((text) => text.trim().isNotEmpty)
                  .join('\n\n'),
            }
          else if (settings.prompt case final prompt?
              when prompt.trim().isNotEmpty)
            {'role': 'system', 'content': prompt},
          for (final message in messages)
            if (message.role == MessageRole.user || message.text.isNotEmpty)
              {
                'role': message.role.name,
                'content': message.text,
                if (includePhotos && message.photo != null)
                  'images': [base64Encode(message.photo!.bytes)],
              },
          ...continuation,
        ],
      });
    final response = await _http
        .send(request)
        .timeout(const Duration(minutes: 5));
    if (response.statusCode != 200) {
      throw OllamaException(await _responseError(response));
    }

    final parser = ThinkParser();
    var finished = false;
    await for (final line
        in response.stream
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .timeout(const Duration(minutes: 5))) {
      if (line.trim().isEmpty) continue;
      final event = decodeObject(jsonDecode(line));
      if (event['error'] case final String error) throw OllamaException(error);
      if (event['message'] case final Json message) {
        if (message['thinking'] case final String thinking
            when thinking.isNotEmpty) {
          yield ChatDelta(thinking: thinking);
        }
        if (message['content'] case final String content
            when content.isNotEmpty) {
          final parsed = parser.add(content);
          yield ChatDelta(
            text: parsed.text,
            thinking: parsed.thinking,
            wireContent: content,
          );
        }
        if (message['tool_calls'] case final List<Object?> rawCalls
            when tools.isNotEmpty) {
          yield ChatDelta(
            toolCalls: [for (final item in rawCalls) decodeObject(item)],
          );
        }
      }
      if (event['done'] == true) {
        onDone?.call(OllamaTurnStats.fromJson(event));
        finished = true;
        break;
      }
    }
    yield parser.finish();
    if (!finished) {
      throw const OllamaException(
        'Поток ответа прервался. Полученный текст сохранён.',
      );
    }
  }

  Future<Json> _jsonRequest(
    String method,
    Uri uri, {
    Json? body,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final abort = Completer<void>();
    final request = http.AbortableRequest(
      method,
      uri,
      abortTrigger: abort.future,
    )..followRedirects = false;
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    try {
      return await (() async {
        final response = await _http.send(request);
        if (response.statusCode != 200) {
          throw OllamaException(await _responseError(response));
        }
        return decodeObject(jsonDecode(await response.stream.bytesToString()));
      })().timeout(timeout);
    } on TimeoutException {
      abort.complete();
      rethrow;
    }
  }

  Future<String> _responseError(http.StreamedResponse response) async {
    final body = await response.stream.bytesToString().timeout(
      const Duration(seconds: 15),
    );
    try {
      final json = decodeObject(jsonDecode(body));
      if (json['error'] case final String message) return message;
    } on FormatException {
      // Reverse proxies may return HTML rather than an Ollama error object.
    }
    return 'Ollama вернул HTTP ${response.statusCode}.';
  }

  Uri _endpoint(Uri base, String method) {
    final prefix = base.pathSegments
        .where((segment) => segment.isNotEmpty)
        .toList();
    if (prefix.isNotEmpty && prefix.last == 'v1') prefix.removeLast();
    return base.replace(pathSegments: [...prefix, 'api', method]);
  }
}

class ThinkParser {
  static const _start = '<think>';
  static const _end = '</think>';

  String _pending = '';
  bool _thinking = false;

  ChatDelta add(String chunk) {
    final answer = StringBuffer();
    final thinking = StringBuffer();
    var input = _pending + chunk;
    _pending = '';
    while (input.isNotEmpty) {
      final tag = _thinking ? _end : _start;
      final buffer = _thinking ? thinking : answer;
      final index = input.indexOf(tag);
      if (index >= 0) {
        buffer.write(input.substring(0, index));
        _thinking = !_thinking;
        input = input.substring(index + tag.length);
        continue;
      }
      for (var length = tag.length - 1; length > 0; length--) {
        if (input.endsWith(tag.substring(0, length))) {
          _pending = input.substring(input.length - length);
          input = input.substring(0, input.length - length);
          break;
        }
      }
      buffer.write(input);
      break;
    }
    return ChatDelta(text: answer.toString(), thinking: thinking.toString());
  }

  ChatDelta finish() {
    final rest = _pending;
    _pending = '';
    return _thinking ? ChatDelta(thinking: rest) : ChatDelta(text: rest);
  }
}
