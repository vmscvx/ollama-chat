import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart';

import '../../core/models.dart';
import '../../core/security/secret_store.dart';

enum TunnelStatus { disconnected, connecting, connected, error }

typedef HostTrustPrompt =
    Future<bool> Function(OllamaProfile profile, String fingerprint);

class TunnelException implements Exception {
  const TunnelException(this.message);

  final String message;
}

class SshTunnel {
  SshTunnel(this._secrets, this._onChange);

  final SecretStore _secrets;
  final void Function(TunnelStatus, String?) _onChange;
  final _sockets = <Socket>{};
  SSHClient? _client;
  ServerSocket? _server;
  StreamSubscription<Socket>? _listener;
  Future<void>? _opening;
  int _epoch = 0;

  Future<void> open(
    OllamaProfile profile,
    HostTrustPrompt confirmHost, {
    bool verifyAlive = false,
  }) {
    if (_opening case final pending?) return pending;
    final client = _server == null ? null : _client;
    if (!verifyAlive && client?.isClosed == false) return Future.value();
    return _opening = _openOrVerify(profile, confirmHost, client).whenComplete(
      () {
        _opening = null;
      },
    );
  }

  Future<void> _openOrVerify(
    OllamaProfile profile,
    HostTrustPrompt confirmHost,
    SSHClient? existing,
  ) async {
    final epoch = _epoch;
    if (existing != null && !existing.isClosed) {
      try {
        await existing.ping().timeout(const Duration(seconds: 4));
        if (identical(_client, existing) && !existing.isClosed) return;
      } on Object {
        // A sleeping network can leave an apparently open but unusable socket.
      }
    }
    if (epoch == _epoch) await _connect(profile, confirmHost, ++_epoch);
  }

  static List<SSHKeyPair> parseIdentities(SshCredentials credentials) {
    try {
      return SSHKeyPair.fromPem(
        credentials.privateKey.trim(),
        credentials.passphrase.isEmpty ? null : credentials.passphrase,
      );
    } on Object {
      throw const TunnelException(
        'Не удалось прочитать SSH-ключ. Проверьте формат и парольную фразу.',
      );
    }
  }

  Future<void> _connect(
    OllamaProfile profile,
    HostTrustPrompt confirmHost,
    int epoch,
  ) async {
    await _release();
    if (epoch != _epoch) return;
    _onChange(TunnelStatus.connecting, null);
    SSHClient? client;
    SSHSocket? transport;
    String? trustError;
    try {
      final credentials = await _secrets.credentials(profile.id);
      final useKey = profile.auth == SshAuth.key;
      final identities = useKey ? parseIdentities(credentials) : null;
      transport = await SSHSocket.connect(
        profile.host,
        profile.port,
        timeout: const Duration(seconds: 12),
      );
      if (epoch != _epoch) {
        await transport.close();
        return;
      }
      client = SSHClient(
        transport,
        username: profile.username,
        identities: identities,
        onPasswordRequest: useKey ? null : () => credentials.password,
        handshakeTimeout: const Duration(minutes: 2),
        authTimeout: const Duration(seconds: 20),
        keepAliveInterval: const Duration(seconds: 15),
        onVerifyHostKey: (type, bytes) async {
          final fingerprint = utf8.decode(bytes);
          final expected = await _secrets.hostKey(profile.host, profile.port);
          if (epoch != _epoch) return false;
          if (expected != null) {
            if (expected == fingerprint) return true;
            trustError =
                'Ключ SSH-сервера изменился. Проверьте отпечаток в настройках подключения.';
            return false;
          }
          if (!await confirmHost(profile, fingerprint) || epoch != _epoch) {
            trustError = 'Отпечаток SSH-сервера не подтверждён.';
            return false;
          }
          await _secrets.trustHost(profile.host, profile.port, fingerprint);
          return true;
        },
      );
      _client = client;
      unawaited(
        client.done.then<void>(
          (_) => _connectionEnded(epoch),
          onError: (Object error, StackTrace stack) => _connectionEnded(epoch),
        ),
      );
      await client.authenticated;

      // Check the SSH forwarding permission and remote listener before reporting success.
      final probe = await client
          .forwardLocal('127.0.0.1', profile.remotePort)
          .timeout(const Duration(seconds: 12));
      await probe.close();
      if (epoch != _epoch) return;
      final server = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        profile.localPort,
      );
      if (epoch != _epoch) {
        await server.close();
        return;
      }
      _server = server;
      final authenticated = client;
      _listener = server.listen(
        (socket) =>
            unawaited(_forward(socket, authenticated, profile.remotePort)),
        onError: (Object error, StackTrace stack) => _connectionEnded(epoch),
      );
      _onChange(TunnelStatus.connected, null);
    } on Object catch (error) {
      if (epoch != _epoch) return;
      final message =
          trustError ??
          switch (error) {
            TunnelException(:final message) => message,
            SSHAuthFailError() => 'SSH-сервер отклонил пароль или ключ.',
            SSHChannelOpenError() =>
              'SSH-сервер не смог открыть проброс к Ollama. Проверьте удалённый порт и настройки проброса.',
            SocketException() when client != null =>
              'Не удалось открыть локальный порт ${profile.localPort}.',
            SocketException() => 'Не удалось подключиться к SSH-серверу.',
            TimeoutException() => 'SSH-сервер не ответил вовремя.',
            _ => 'Не удалось установить SSH-туннель.',
          };
      await _release();
      if (client == null) await transport?.close();
      _onChange(TunnelStatus.error, message);
      throw TunnelException(message);
    }
  }

  Future<void> _forward(Socket socket, SSHClient client, int port) async {
    _sockets.add(socket);
    SSHForwardChannel? channel;
    try {
      channel = await client.forwardLocal('127.0.0.1', port);
      if (!_sockets.contains(socket)) return;
      await Future.any<Object?>([
        channel.stream.cast<List<int>>().pipe(socket),
        socket.cast<List<int>>().pipe(channel.sink),
      ]);
    } on Object {
      // Closing the local socket propagates the connection failure to HTTP.
    } finally {
      _sockets.remove(socket);
      socket.destroy();
      await channel?.close();
    }
  }

  void _connectionEnded(int epoch) {
    if (epoch != _epoch || _server == null) return;
    unawaited(_release());
    _onChange(TunnelStatus.error, 'SSH-соединение прервано.');
  }

  Future<void> _release() async {
    final listener = _listener;
    final server = _server;
    final client = _client;
    _listener = null;
    _server = null;
    _client = null;
    for (final socket in _sockets) {
      socket.destroy();
    }
    _sockets.clear();
    client?.close();
    await listener?.cancel();
    await server?.close();
  }

  Future<void> close() async {
    _epoch++;
    await _release();
    try {
      await _opening;
    } on TunnelException {
      // The failed attempt already reported its status.
    }
    _onChange(TunnelStatus.disconnected, null);
  }
}
