import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models.dart';

class SshCredentials {
  const SshCredentials({
    this.password = '',
    this.privateKey = '',
    this.passphrase = '',
  });

  final String password;
  final String privateKey;
  final String passphrase;
}

class SecretStore {
  const SecretStore([
    this._storage = const FlutterSecureStorage(
      iOptions: IOSOptions(
        accessibility: KeychainAccessibility.unlocked_this_device,
      ),
    ),
  ]);

  final FlutterSecureStorage _storage;

  Future<String?> langSearchKey() => _storage.read(key: 'agent:langsearch');

  Future<void> saveLangSearchKey(String value) => value.isEmpty
      ? _storage.delete(key: 'agent:langsearch')
      : _storage.write(key: 'agent:langsearch', value: value);

  Future<SshCredentials> credentials(String id) async {
    final value = await _storage.read(key: 'ssh:credentials:$id');
    if (value == null) return const SshCredentials();
    final json = decodeObject(jsonDecode(value));
    return SshCredentials(
      password: json['password'] as String,
      privateKey: json['privateKey'] as String,
      passphrase: json['passphrase'] as String,
    );
  }

  Future<void> saveCredentials(String id, SshCredentials credentials) =>
      _storage.write(
        key: 'ssh:credentials:$id',
        value: jsonEncode({
          'password': credentials.password,
          'privateKey': credentials.privateKey,
          'passphrase': credentials.passphrase,
        }),
      );

  Future<void> removeCredentials(String id) =>
      _storage.delete(key: 'ssh:credentials:$id');

  Future<String?> hostKey(String host, int port) =>
      _storage.read(key: _hostKey(host, port));

  Future<void> trustHost(String host, int port, String fingerprint) =>
      _storage.write(key: _hostKey(host, port), value: fingerprint);

  Future<void> forgetHost(String host, int port) =>
      _storage.delete(key: _hostKey(host, port));

  String _hostKey(String host, int port) =>
      'ssh:host:${host.toLowerCase()}:$port';
}
