import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ollama_chat/core/models.dart';
import 'package:ollama_chat/features/chat/chat_controller.dart';
import 'package:ollama_chat/features/ssh_tunnel/ssh_tunnel.dart';
import 'package:ollama_chat/main.dart';

void main() => runApp(
  ProviderScope(
    overrides: [chatProvider.overrideWith((_) => _PreviewController())],
    child: const OllamaChatApp(),
  ),
);

class _PreviewController extends ChatController {
  static const modelId = 'hf.co/mradermacher/gemma-4-26B-A4B-it-GGUF:Q6_K';

  @override
  bool get supportsPhotos => true;

  @override
  Future<void> initialise(HostTrustPrompt confirmHost) async {
    const server = OllamaProfile(
      id: 'preview',
      name: 'Ollama',
      mode: ConnectionMode.ssh,
      host: 'example.test',
      username: 'ollama',
    );
    theme = ThemeMode.system;
    profile = server;
    profiles = [server];
    tunnelStatus = TunnelStatus.connected;
    models = [modelId, 'qwen3:8b'];
    chat = ChatSummary(
      id: 'preview',
      title: 'Вопрос про SSH',
      updatedAt: DateTime(2026, 12, 15),
      model: models.first,
    );
    messages = const [
      ChatMessage(
        id: '1',
        role: MessageRole.user,
        text: 'Как работает SSH-туннель?',
      ),
      ChatMessage(
        id: '2',
        role: MessageRole.assistant,
        model: modelId,
        contextUsage: ContextUsage(
          promptTokens: 6600,
          outputTokens: 280,
          window: 16384,
          windowReported: true,
        ),
        thinking: 'Коротко объясню, куда уходят запросы.',
        text: 'Приложение открывает SSH-соединение с сервером и через него передаёт запросы к Ollama. '
            'Для чата Ollama выглядит как локальный сервис.\n\n'
            '**Что понадобится**\n\n'
            '- Адрес сервера и имя пользователя.\n'
            '- Пароль или приватный ключ.\n\n'
            'После подключения список моделей появится в шапке чата.',
      ),
    ];
    loading = false;
    notifyListeners();
  }
}
