import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ollama_chat/core/generation_background.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('ollama_chat/generation_background');

  test(
    'background events and cleanup apply only to the active reply',
    () async {
      final messenger = binding.defaultBinaryMessenger;
      final methods = <String>[];
      final interruptions = <String?>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        methods.add(call.method);
        return null;
      });

      Future<void> interrupt(String id, String? reason) async {
        final event = channel.codec.encodeMethodCall(
          MethodCall('interrupt', {'id': id, 'reason': reason}),
        );
        await messenger.handlePlatformMessage(channel.name, event, null);
      }

      final background = GenerationBackground();
      await background.start('reply', onInterrupted: interruptions.add);
      await interrupt('previous', 'Expired');
      await background.report('previous', 10);
      await background.finish('previous', success: false);
      await background.report('reply', 12);
      await interrupt('reply', null);
      await background.finish('reply', success: false);
      await interrupt('reply', 'Expired');

      expect(methods, ['start', 'progress', 'finish']);
      expect(interruptions, [null]);
    },
  );
}
