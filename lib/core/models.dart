import 'dart:typed_data';

import 'agent_models.dart';

typedef Json = Map<String, Object?>;

const maximumPhotoBytes = 1024 * 1024;

String displayModelName(String id) => id.substring(id.lastIndexOf('/') + 1);

enum ConnectionMode { direct, ssh }

enum SshAuth { key, password }

enum MessageRole { user, assistant }

class OllamaProfile {
  const OllamaProfile({
    required this.id,
    required this.name,
    this.mode = ConnectionMode.direct,
    this.url = 'http://127.0.0.1:11434',
    this.host = '',
    this.port = 22,
    this.username = '',
    this.auth = SshAuth.key,
    this.localPort = 11434,
    this.remotePort = 11434,
  });

  factory OllamaProfile.fromJson(Json json) => OllamaProfile(
    id: json['id'] as String,
    name: json['name'] as String,
    mode: ConnectionMode.values.byName(json['mode'] as String),
    url: json['url'] as String,
    host: json['host'] as String,
    port: json['port'] as int,
    username: json['username'] as String,
    auth: SshAuth.values.byName(json['auth'] as String),
    localPort: json['localPort'] as int,
    remotePort: json['remotePort'] as int,
  );

  final String id;
  final String name;
  final ConnectionMode mode;
  final String url;
  final String host;
  final int port;
  final String username;
  final SshAuth auth;
  final int localPort;
  final int remotePort;

  Uri get endpoint => mode == ConnectionMode.ssh
      ? Uri(scheme: 'http', host: '127.0.0.1', port: localPort)
      : Uri.parse(url);

  Json toJson() => {
    'id': id,
    'name': name,
    'mode': mode.name,
    'url': url,
    'host': host,
    'port': port,
    'username': username,
    'auth': auth.name,
    'localPort': localPort,
    'remotePort': remotePort,
  };
}

class GenerationSettings {
  const GenerationSettings({
    this.prompt,
    this.temperature,
    this.topP,
    this.repeatPenalty,
    this.context,
    this.maxOutput,
  });

  factory GenerationSettings.fromJson(Json json) {
    final settings = GenerationSettings(
      prompt: json['prompt'] as String?,
      temperature: (json['temperature'] as num?)?.toDouble(),
      topP: (json['topP'] as num?)?.toDouble(),
      repeatPenalty: (json['repeatPenalty'] as num?)?.toDouble(),
      context: json['context'] as int?,
      maxOutput: json['maxOutput'] as int?,
    );
    settings.validate();
    return settings;
  }

  final String? prompt;
  final double? temperature;
  final double? topP;
  final double? repeatPenalty;
  final int? context;
  final int? maxOutput;

  GenerationSettings withDefaults(GenerationSettings defaults) =>
      GenerationSettings(
        prompt: prompt ?? defaults.prompt,
        temperature: temperature ?? defaults.temperature,
        topP: topP ?? defaults.topP,
        repeatPenalty: repeatPenalty ?? defaults.repeatPenalty,
        context: context ?? defaults.context,
        maxOutput: maxOutput ?? defaults.maxOutput,
      );

  void validate() {
    void range(num? value, num min, num max, String field) {
      if (value != null && (!value.isFinite || value < min || value > max)) {
        throw FormatException('$field: от $min до $max.');
      }
    }

    range(temperature, 0, 2, 'Temperature');
    range(topP, 0, 1, 'Top P');
    range(repeatPenalty, 0, 10, 'Штраф за повторы');
    range(context, 128, 1048576, 'Размер контекста');
    range(maxOutput, 1, 1048576, 'Длина ответа');
  }

  Json toJson() => {
    'prompt': ?prompt,
    'temperature': ?temperature,
    'topP': ?topP,
    'repeatPenalty': ?repeatPenalty,
    'context': ?context,
    'maxOutput': ?maxOutput,
  };

  Json get ollamaOptions => {
    'temperature': ?temperature,
    'top_p': ?topP,
    'repeat_penalty': ?repeatPenalty,
    'num_ctx': ?context,
    'num_predict': ?maxOutput,
  };
}

class ChatSummary {
  const ChatSummary({
    required this.id,
    required this.title,
    required this.updatedAt,
    this.model = '',
    this.settings = const GenerationSettings(),
    this.mode = ChatMode.standard,
  });

  final String id;
  final String title;
  final DateTime updatedAt;
  final String model;
  final GenerationSettings settings;
  final ChatMode mode;

  ChatSummary copyWith({
    String? title,
    DateTime? updatedAt,
    String? model,
    GenerationSettings? settings,
    ChatMode? mode,
  }) => ChatSummary(
    id: id,
    title: title ?? this.title,
    updatedAt: updatedAt ?? this.updatedAt,
    model: model ?? this.model,
    settings: settings ?? this.settings,
    mode: mode ?? this.mode,
  );
}

sealed class Attachment {
  const Attachment();
}

class PhotoAttachment extends Attachment {
  PhotoAttachment(this.bytes) {
    if (bytes.isEmpty || bytes.length > maximumPhotoBytes) {
      throw const FormatException('Фото должно занимать до 1 МБ.');
    }
  }

  final Uint8List bytes;
}

class ContextUsage {
  const ContextUsage({
    required this.promptTokens,
    required this.outputTokens,
    this.window,
    this.windowReported = false,
  });

  final int promptTokens;
  final int outputTokens;
  final int? window;
  final bool windowReported;

  int get totalTokens => promptTokens + outputTokens;

  ContextUsage withReportedWindow(int size) => ContextUsage(
    promptTokens: promptTokens,
    outputTokens: outputTokens,
    window: size,
    windowReported: true,
  );

  static ContextUsage? fromJson(Object? json) {
    if (json is! Json) return null;
    final prompt = json['prompt'];
    final output = json['output'];
    final window = json['window'];
    if (prompt is! int || prompt < 0 || output is! int || output < 0) {
      return null;
    }
    return ContextUsage(
      promptTokens: prompt,
      outputTokens: output,
      window: window is int && window > 0 ? window : null,
      windowReported: json['windowReported'] == true,
    );
  }

  Json toJson() => {
    'prompt': promptTokens,
    'output': outputTokens,
    'window': ?window,
    if (windowReported) 'windowReported': true,
  };
}

class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.role,
    required this.text,
    this.thinking = '',
    this.model = '',
    this.photo,
    this.interrupted = false,
    this.agentSteps = const [],
    this.contextUsage,
  });

  final String id;
  final MessageRole role;
  final String text;
  final String thinking;
  final String model;
  final PhotoAttachment? photo;
  final bool interrupted;
  final List<AgentStep> agentSteps;
  final ContextUsage? contextUsage;
}

class PromptPreset {
  const PromptPreset(this.id, this.name, this.prompt);

  final String id;
  final String name;
  final String prompt;
}

Json decodeObject(Object? value) {
  if (value is! Map<String, Object?>) {
    throw const FormatException('Ожидался объект JSON.');
  }
  return value;
}
