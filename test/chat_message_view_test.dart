import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ollama_chat/core/agent_models.dart';
import 'package:ollama_chat/core/models.dart';
import 'package:ollama_chat/core/theme/app_theme.dart';
import 'package:ollama_chat/features/chat/chat_message_view.dart';

void main() {
  testWidgets('ответ Markdown показывает отдельную кнопку копирования кода', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(Brightness.dark),
        home: const Scaffold(
          body: ChatMessageView(
            message: ChatMessage(
              id: 'answer',
              role: MessageRole.assistant,
              text: 'Ответ\n\n```dart\nprint(42);\n```',
              thinking: 'Думала модель',
            ),
            streaming: false,
          ),
        ),
      ),
    );
    expect(find.byTooltip('Копировать код'), findsOneWidget);
    expect(find.text('Думала модель'), findsNothing);
    await tester.tap(find.text('Ход мыслей'));
    await tester.pumpAndSettle();
    expect(find.text('Думала модель'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('журнал агента раскрывает дату источника и статистику модели', (
    tester,
  ) async {
    final message = ChatMessage(
      id: 'web-answer',
      role: MessageRole.assistant,
      text: 'Оценка 91/100. [S1](https://example.com/review)',
      agentSteps: [
        AgentStep(
          tool: AgentTool.search,
          input: 'Harbor Atlas PS5',
          finishedAt: DateTime.utc(2026, 12, 15, 9),
          sources: [
            AgentSource(
              'Обзор Harbor Atlas',
              Uri.https('example.com', '/review'),
              id: 'S1',
              publishedAt: '2026-12-12',
              excerpt: 'PS5 Metascore 91 out of 100.',
            ),
          ],
        ),
        const AgentStep(
          tool: AgentTool.model,
          input: 'Ollama',
          elapsedMs: 1200,
          stats: OllamaTurnStats(
            doneReason: 'stop',
            promptTokens: 200,
            outputTokens: 30,
          ),
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(Brightness.dark),
        home: Scaffold(
          body: SingleChildScrollView(
            child: ChatMessageView(message: message, streaming: false),
          ),
        ),
      ),
    );
    expect(find.text('PS5 Metascore 91 out of 100.'), findsNothing);
    await tester.tap(find.text('Шаги агента'));
    await tester.pumpAndSettle();
    expect(find.text('Дата публикации: 2026-12-12'), findsOneWidget);
    expect(find.text('PS5 Metascore 91 out of 100.'), findsOneWidget);
    expect(
      find.text(
        '1,2 с · вход: 200 токенов · выход: 30 токенов · поток завершён',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
