import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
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
}
