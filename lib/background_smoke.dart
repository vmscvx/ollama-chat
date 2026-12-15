import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import 'core/models.dart';
import 'core/security/secret_store.dart';
import 'features/chat/chat_controller.dart';

void main() => runApp(const MaterialApp(home: _Smoke()));

class _Smoke extends StatefulWidget {
  const _Smoke();

  @override
  State<_Smoke> createState() => _SmokeState();
}

class _SmokeState extends State<_Smoke> with WidgetsBindingObserver {
  final _chat = ChatController();
  final _paused = Completer<void>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_run()));
  }

  @override
  Widget build(BuildContext context) => const Scaffold(
    body: Center(child: Text('Testing an Ollama reply with the screen off')),
  );

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _chat.setForeground(state == AppLifecycleState.resumed);
    if (state == AppLifecycleState.paused && !_paused.isCompleted) {
      _paused.complete();
    }
  }

  Future<void> _run() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      try {
        await request.drain<void>();
        final response = request.response;
        switch (request.uri.path) {
          case '/api/tags':
            response.write(jsonEncode({
              'models': [{'name': 'mock:model'}],
            }));
          case '/api/show':
            response.write('{"capabilities":[]}');
          case '/api/chat':
            await response.flush();
            print('OLLAMA_BACKGROUND_READY');
            await _paused.future.timeout(const Duration(seconds: 45));
            await Future<void>.delayed(const Duration(seconds: 2));
            response.writeln('{"message":{"content":"While "},"done":false}');
            await response.flush();
            await Future<void>.delayed(const Duration(seconds: 2));
            response.writeln('{"message":{"content":"locked."},"done":true}');
          default:
            response.statusCode = HttpStatus.notFound;
        }
        await response.close();
      } catch (error, stack) {
        print('OLLAMA_BACKGROUND_FAIL: $error\n$stack');
      }
    });
    try {
      await _chat.initialise((_, _) async => false);
      await _chat.saveProfile(
        OllamaProfile(
          id: 'mock',
          name: 'Mock Ollama',
          url: 'http://127.0.0.1:${server.port}',
        ),
        const SshCredentials(),
      );
      if (_chat.model != 'mock:model') {
        throw StateError('Mock model unavailable: ${_chat.connectionError}');
      }
      await _chat.send('Test lock-screen streaming', null);
      final saved = await _chat.database.messages(_chat.chat!.id);
      if (!_paused.isCompleted ||
          _chat.replyError != null ||
          saved.last.text != 'While locked.' ||
          saved.last.interrupted) {
        throw StateError('The complete reply did not persist: ${_chat.replyError}');
      }
      print('OLLAMA_BACKGROUND_PASS');
    } catch (error, stack) {
      print('OLLAMA_BACKGROUND_FAIL: $error\n$stack');
    } finally {
      await server.close(force: true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _chat.dispose();
    super.dispose();
  }
}
