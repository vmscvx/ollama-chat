import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class PlatformIconButton extends StatelessWidget {
  const PlatformIconButton({
    super.key,
    required this.icon,
    required this.symbol,
    required this.tooltip,
    required this.onPressed,
    this.prominent = false,
  });

  final Widget icon;
  final String symbol;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool prominent;

  @override
  Widget build(BuildContext context) {
    if (Platform.isIOS) {
      return IosControl(
        symbol: symbol,
        label: tooltip,
        prominent: prominent,
        onPressed: onPressed,
      );
    }
    return prominent
        ? IconButton.filled(icon: icon, tooltip: tooltip, onPressed: onPressed)
        : IconButton(icon: icon, tooltip: tooltip, onPressed: onPressed);
  }
}

class IosControl extends StatelessWidget {
  const IosControl({
    super.key,
    required this.symbol,
    required this.label,
    required this.onPressed,
    this.title,
    this.prominent = false,
  });

  final String symbol;
  final String label;
  final String? title;
  final bool prominent;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: title == null ? 44 : double.infinity,
    height: 44,
    child: _IosControlSurface(
      configuration: {
        'symbol': symbol,
        'label': label,
        'title': ?title,
        'prominent': prominent,
        'dark': Theme.of(context).brightness == Brightness.dark,
        'enabled': onPressed != null,
      },
      onPressed: onPressed,
    ),
  );
}

class _IosControlSurface extends StatefulWidget {
  const _IosControlSurface({required this.configuration, this.onPressed});

  final Map<String, Object?> configuration;
  final VoidCallback? onPressed;

  @override
  State<_IosControlSurface> createState() => _IosControlSurfaceState();
}

class _IosControlSurfaceState extends State<_IosControlSurface> {
  MethodChannel? _channel;

  @override
  void didUpdateWidget(_IosControlSurface oldWidget) {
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
    viewType: 'ollama_chat/ios_control',
    creationParams: widget.configuration,
    creationParamsCodec: const StandardMessageCodec(),
    onPlatformViewCreated: (id) {
      if (!mounted) return;
      final channel = MethodChannel('ollama_chat/ios_control/$id');
      _channel = channel;
      channel.setMethodCallHandler((call) async {
        if (call.method == 'press' && mounted) widget.onPressed?.call();
      });
      _configure();
    },
  );
}
