import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/models.dart';
import 'core/theme/app_theme.dart';
import 'features/chat/chat_controller.dart';
import 'features/chat/chat_page.dart';

void main() => runApp(const ProviderScope(child: OllamaChatApp()));

class OllamaChatApp extends ConsumerStatefulWidget {
  const OllamaChatApp({super.key});

  @override
  ConsumerState<OllamaChatApp> createState() => _OllamaChatAppState();
}

class _OllamaChatAppState extends ConsumerState<OllamaChatApp>
    with WidgetsBindingObserver {
  final _navigatorKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(ref.read(chatProvider).initialise(_confirmHost));
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    ref.read(chatProvider).setForeground(state == AppLifecycleState.resumed);
  }

  Future<bool> _confirmHost(OllamaProfile profile, String fingerprint) async {
    final dialogContext = _navigatorKey.currentContext;
    if (dialogContext == null || !mounted) return false;
    return await showDialog<bool>(
          context: dialogContext,
          builder: (context) => AlertDialog(
            title: const Text('Доверять SSH-серверу?'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${profile.host}:${profile.port}'),
                const SizedBox(height: 12),
                const Text('Сверьте отпечаток с ключом вашего SSH-сервера.'),
                const SizedBox(height: 8),
                SelectableText(fingerprint),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Отмена'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Доверять'),
              ),
            ],
          ),
        ) ??
        false;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorKey: _navigatorKey,
    title: 'Ollama Chat',
    debugShowCheckedModeBanner: false,
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    supportedLocales: const [Locale('ru'), Locale('en')],
    locale: const Locale('ru'),
    themeMode: ref.watch(chatProvider.select((state) => state.theme)),
    theme: appTheme(Brightness.light),
    darkTheme: appTheme(Brightness.dark),
    home: const ChatPage(),
  );
}
