import 'package:cupertino_ui/cupertino_ui.dart' as ios;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ollama_chat/core/database/chat_database.dart';
import 'package:ollama_chat/core/models.dart';
import 'package:ollama_chat/core/theme/platform_button.dart';
import 'package:ollama_chat/features/chat/chat_controller.dart';
import 'package:ollama_chat/features/ssh_tunnel/ssh_tunnel.dart';
import 'package:ollama_chat/main.dart';

void main() {
  testWidgets('Android keeps the Material app bar and chat drawer', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [chatProvider.overrideWith((ref) => _TestChatController())],
        child: const OllamaChatApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AppBar), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.byType(ios.CupertinoNavigationBar), findsNothing);
    await tester.tap(find.byType(DrawerButton));
    await tester.pumpAndSettle();
    expect(find.byType(Drawer), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets(
    'iPhone uses Cupertino in chat, history and connection settings',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(375, 812));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            chatProvider.overrideWith((ref) => _TestChatController()),
          ],
          child: const OllamaChatApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(ios.CupertinoNavigationBar), findsOneWidget);
      expect(find.byType(ios.CupertinoTextField), findsOneWidget);
      expect(find.byType(AppBar), findsNothing);

      await tester.tap(find.text('llava:latest'));
      await tester.pumpAndSettle();
      expect(find.text('Модели Ollama'), findsOneWidget);
      final modelSearch = find.byType(ios.CupertinoSearchTextField);
      await tester.enterText(modelSearch, 'qwen');
      await tester.pumpAndSettle();
      expect(find.text('qwen:latest'), findsOneWidget);
      expect(find.text('llava:latest').hitTestable(), findsNothing);
      await tester.tap(_button('Закрыть выбор модели'));
      await tester.pumpAndSettle();

      await tester.tap(_button('История чатов'));
      await tester.pumpAndSettle();
      expect(find.byType(ios.CupertinoSliverNavigationBar), findsOneWidget);
      expect(find.byType(ios.CupertinoSearchTextField), findsOneWidget);
      expect(find.byType(Drawer), findsNothing);

      await tester.tap(_button('Настройки'));
      await tester.pumpAndSettle();
      expect(find.byType(ios.CupertinoListSection), findsNWidgets(3));
      expect(find.byType(DropdownButton<ThemeMode>), findsNothing);
      await tester.tap(find.text('Добавить подключение'));
      await tester.pumpAndSettle();
      expect(
        find.byType(ios.CupertinoSlidingSegmentedControl<ConnectionMode>),
        findsOneWidget,
      );
      await tester.enterText(
        find.byType(ios.CupertinoTextField).last,
        'не адрес',
      );
      await tester.tap(find.text('Сохранить'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Введите адрес'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets('iPhone composer stays above the keyboard with larger text', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 568));
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(() {
      tester.binding.setSurfaceSize(null);
      tester.view.resetDevicePixelRatio();
      tester.view.resetViewInsets();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [chatProvider.overrideWith((ref) => _TestChatController())],
        child: const OllamaChatApp(),
      ),
    );
    await tester.pumpAndSettle();
    final composer = find.byType(ios.CupertinoTextField);
    await tester.enterText(composer, 'Первая строка\nВторая строка');
    tester.view.viewInsets = const FakeViewPadding(bottom: 265);
    await tester.pumpAndSettle();

    final send = find.ancestor(
      of: find.bySemanticsLabel('Отправить'),
      matching: find.byType(ios.CupertinoButton),
    );
    expect(send.hitTestable(), findsOneWidget);
    expect(tester.getSize(send).width, greaterThanOrEqualTo(44));
    expect(tester.getSize(send).height, greaterThanOrEqualTo(44));
    expect(tester.getBottomLeft(send).dy, lessThanOrEqualTo(303));
    expect(tester.takeException(), isNull);
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));
  testWidgets(
    'кольцо контекста показывает долю окна и раскрывает токены по нажатию',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 568));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const usage = ContextUsage(
        promptTokens: 7000,
        outputTokens: 420,
        window: 32768,
        windowReported: true,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            chatProvider.overrideWith(
              (ref) => _TestChatController(
                initialMessages: [
                  ChatMessage(
                    id: 'reply',
                    role: MessageRole.assistant,
                    model: 'llava:latest',
                    text: 'Привет',
                    contextUsage: ContextUsage.fromJson(usage.toJson()),
                  ),
                ],
              ),
            ),
          ],
          child: const OllamaChatApp(),
        ),
      );
      await tester.pumpAndSettle();

      final button = _button('Контекст');
      final ring = find.descendant(
        of: button,
        matching: find.byType(CircularProgressIndicator),
      );
      expect(button.hitTestable(), findsOneWidget);
      expect(tester.getSize(button).width, greaterThanOrEqualTo(44));
      expect(
        tester.widget<CircularProgressIndicator>(ring).value,
        closeTo(7420 / 32768, .001),
      );
      const tokens = '7\u202f420 / 32\u202f768 токенов';
      expect(find.textContaining(tokens), findsNothing);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.textContaining(tokens), findsOneWidget);
      expect(
        find.textContaining('Вход: 7\u202f000 · Выход: 420'),
        findsOneWidget,
      );
      await tester.tap(find.text('Готово'));
      await tester.pumpAndSettle();
      expect(find.textContaining(tokens), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}

Finder _button(String label) => find.byWidgetPredicate(
  (widget) => widget is PlatformIconButton && widget.tooltip == label,
);

class _TestChatController extends ChatController {
  _TestChatController({this.initialMessages = const []});

  final List<ChatMessage> initialMessages;
  final _database = _TestDatabase();

  @override
  ChatDatabase get database => _database;

  @override
  Future<void> initialise(HostTrustPrompt confirmHost) async {
    const server = OllamaProfile(
      id: 'local',
      name: 'Ollama',
      mode: ConnectionMode.ssh,
      host: 'example.test',
      username: 'ollama',
    );
    profile = server;
    profiles = [server];
    models = ['llava:latest', 'qwen:latest'];
    messages = initialMessages;
    chat = ChatSummary(
      id: 'chat',
      title: 'Тестовый чат',
      updatedAt: DateTime(2026),
      model: models.first,
    );
    loading = false;
    notifyListeners();
  }
}

class _TestDatabase extends ChatDatabase {
  @override
  Future<List<ChatSummary>> chats([String search = '']) async => [];
}
