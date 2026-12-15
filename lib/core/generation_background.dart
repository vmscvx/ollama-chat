import 'package:flutter/services.dart';

/// Keeps the mobile process available while a user-initiated reply is running.
class GenerationBackground {
  static const _channel = MethodChannel('ollama_chat/generation_background');

  String? _id;

  Future<void> start(
    String id, {
    required void Function(String? reason) onInterrupted,
  }) async {
    _id = id;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'interrupt' || _id != id) return null;
      final arguments = call.arguments;
      if (arguments is Map<Object?, Object?> && arguments['id'] == id) {
        onInterrupted(arguments['reason'] as String?);
      }
      return null;
    });
    await _invoke('start', {'id': id});
  }

  Future<void> report(String id, int receivedCharacters) => _id == id
      ? _invoke('progress', {'id': id, 'characters': receivedCharacters})
      : Future.value();

  Future<void> finish(String id, {required bool success}) async {
    if (_id != id) return;
    _id = null;
    _channel.setMethodCallHandler(null);
    await _invoke('finish', {'id': id, 'success': success});
  }

  Future<void> _invoke(String method, Map<String, Object?> arguments) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on MissingPluginException {
      // Generation still works on platforms without a background bridge.
    } on PlatformException {
      // The OS may decline a background grant. Foreground generation can continue.
    }
  }
}
