import 'dart:async';
import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart' as ios;
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/platform_button.dart';
import '../../core/theme/platform_widgets.dart';

class IosChatNavigation extends StatelessWidget
    implements ios.ObstructingPreferredSizeWidget {
  const IosChatNavigation({
    super.key,
    required this.title,
    required this.actions,
    this.fullTitle,
    this.status,
  });

  final String title;
  final String? fullTitle;
  final String? status;
  final Map<String, VoidCallback?> actions;

  @override
  Size get preferredSize => const Size.fromHeight(52);

  @override
  bool shouldFullyObstruct(BuildContext context) => true;

  @override
  Widget build(BuildContext context) {
    final dark = ios.CupertinoTheme.brightnessOf(context) == Brightness.dark;
    if (Platform.isIOS) {
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
        child: SafeArea(
          bottom: false,
          child: SizedBox(
            height: preferredSize.height,
            child: _NativeNavigation(
              configuration: {
                'dark': dark,
                'title': title,
                'fullTitle': ?fullTitle,
                'status': ?status,
                'canCompose': actions['compose'] != null,
                'canPick': actions['model'] != null,
                'canConfigure': actions['generation'] != null,
                'canReconnect': actions['reconnect'] != null,
              },
              actions: actions,
            ),
          ),
        ),
      );
    }

    final model = Text(
      title,
      semanticsLabel: fullTitle,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final chooseModel = actions['model'];
    return ios.CupertinoNavigationBar(
      transitionBetweenRoutes: false,
      backgroundColor: ios.CupertinoColors.systemBackground.resolveFrom(
        context,
      ),
      border: null,
      leading: PlatformIconButton(
        icon: const Icon(ios.CupertinoIcons.list_bullet),
        tooltip: 'История чатов',
        onPressed: actions['history'],
      ),
      middle: chooseModel == null
          ? model
          : ios.CupertinoButton(
              key: const ValueKey('model-picker'),
              padding: EdgeInsets.zero,
              onPressed: chooseModel,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(child: model),
                  const SizedBox(width: 4),
                  const Icon(ios.CupertinoIcons.chevron_down, size: 12),
                ],
              ),
            ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          PlatformIconButton(
            icon: const Icon(ios.CupertinoIcons.ellipsis),
            tooltip: 'Действия чата',
            onPressed: () async {
              final action = await showIosChoices(context, {
                if (actions['generation'] != null)
                  'generation': 'Настройки чата',
                'settings': 'Настройки приложения',
                if (actions['reconnect'] != null) 'reconnect': 'Проверить SSH',
              });
              if (context.mounted) actions[action]?.call();
            },
          ),
          PlatformIconButton(
            icon: const Icon(ios.CupertinoIcons.square_pencil),
            tooltip: 'Новый чат',
            onPressed: actions['compose'],
          ),
        ],
      ),
    );
  }
}

class _NativeNavigation extends StatefulWidget {
  const _NativeNavigation({required this.configuration, required this.actions});

  final Map<String, Object?> configuration;
  final Map<String, VoidCallback?> actions;

  @override
  State<_NativeNavigation> createState() => _NativeNavigationState();
}

class _NativeNavigationState extends State<_NativeNavigation> {
  static const _viewType = 'ollama_chat/ios_chat_navigation';
  MethodChannel? _channel;

  @override
  void didUpdateWidget(_NativeNavigation oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!mapEquals(oldWidget.configuration, widget.configuration)) {
      _configure();
    }
  }

  void _configure() {
    final channel = _channel;
    if (channel != null) {
      unawaited(channel.invokeMethod<void>('configure', widget.configuration));
    }
  }

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => UiKitView(
    viewType: _viewType,
    creationParams: widget.configuration,
    creationParamsCodec: const StandardMessageCodec(),
    onPlatformViewCreated: (id) {
      if (!mounted) return;
      final channel = MethodChannel('$_viewType/$id');
      _channel = channel;
      channel.setMethodCallHandler((call) async {
        if (call.method == 'action' && mounted) {
          widget.actions[call.arguments]?.call();
        }
      });
      _configure();
    },
  );
}
