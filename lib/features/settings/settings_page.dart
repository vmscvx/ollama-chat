import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
import '../../core/security/secret_store.dart';
import '../chat/chat_controller.dart';
import '../ssh_tunnel/ssh_tunnel.dart';
import 'generation_page.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  bool _backupBusy = false;

  void _report(Object error) => _toast(ChatController.errorMessage(error));

  void _toast(String message) {
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _export(ChatController state) async {
    setState(() => _backupBusy = true);
    try {
      final data = await state.database.exportBackup();
      final today = DateTime.now().toIso8601String().substring(0, 10);
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Экспорт истории и пресетов',
        fileName: 'ollama-chat-$today.json',
        type: FileType.custom,
        allowedExtensions: ['json'],
        bytes: utf8.encode(data),
      );
      if (path != null) _toast('Резервная копия сохранена.');
    } on Object catch (error) {
      _report(error);
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  Future<void> _import(ChatController state) async {
    setState(() => _backupBusy = true);
    try {
      final file = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      final path = file?.files.single.path;
      if (path == null) return;
      final count = await state.importBackup(await File(path).readAsString());
      _toast('Импортировано чатов: $count. Библиотека промптов обновлена.');
    } on Object catch (error) {
      _report(error);
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  Future<void> _editProfile(
    ChatController state, [
    OllamaProfile? profile,
  ]) async {
    try {
      final credentials = profile == null
          ? const SshCredentials()
          : await state.secrets.credentials(profile.id);
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => _ProfilePage(
            state: state,
            profile: profile,
            credentials: credentials,
          ),
        ),
      );
    } on Object catch (error) {
      _report(error);
    }
  }

  Future<void> _removeProfile(
    ChatController state,
    OllamaProfile profile,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Удалить подключение?'),
        content: Text(profile.name),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (confirmed == true) await state.deleteProfile(profile.id);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(chatProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Настройки')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
            _section('Подключения Ollama'),
            for (final profile in state.profiles)
              ListTile(
                leading: Icon(
                  profile.mode == ConnectionMode.ssh
                      ? Icons.vpn_key_outlined
                      : Icons.dns_outlined,
                ),
                selected: state.profile?.id == profile.id,
                title: Text(profile.name),
                subtitle: Text(
                  profile.mode == ConnectionMode.ssh
                      ? 'SSH · ${profile.username}@${profile.host}:${profile.port}'
                      : profile.url,
                ),
                onTap: state.busy || state.profile?.id == profile.id
                    ? null
                    : () async {
                        try {
                          await state.activateProfile(profile);
                        } on Object catch (error) {
                          _report(error);
                        }
                      },
                trailing: PopupMenuButton<String>(
                  enabled: !state.busy,
                  tooltip: 'Действия с подключением',
                  onSelected: (action) async {
                    try {
                      if (action == 'edit') {
                        await _editProfile(state, profile);
                      } else {
                        await _removeProfile(state, profile);
                      }
                    } on Object catch (error) {
                      _report(error);
                    }
                  },
                  itemBuilder: (context) => const [
                    PopupMenuItem(value: 'edit', child: Text('Изменить')),
                    PopupMenuItem(value: 'delete', child: Text('Удалить')),
                  ],
                ),
              ),
            ListTile(
              leading: const Icon(Icons.add),
              title: const Text('Добавить подключение'),
              onTap: state.busy ? null : () => _editProfile(state),
            ),
            if (state.profile != null)
              ListTile(
                leading: const Icon(Icons.sync),
                title: const Text('Проверить подключение'),
                subtitle: Text(
                  state.connectionError ??
                      (state.loadingModels
                          ? 'Подключение…'
                          : 'Моделей: ${state.models.length}'),
                ),
                onTap: state.busy || state.loadingModels
                    ? null
                    : state.refreshModels,
              ),
            const Divider(),
            _section('Чат'),
            ListTile(
              leading: const Icon(Icons.tune),
              title: const Text('Параметры генерации'),
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => const GenerationPage(forChat: false),
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.bookmarks_outlined),
              title: const Text('Библиотека промптов'),
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute(builder: (_) => const PresetsPage()),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.palette_outlined),
              title: const Text('Тема'),
              trailing: DropdownButton<ThemeMode>(
                value: state.theme,
                onChanged: (value) async {
                  if (value == null) return;
                  try {
                    await state.setTheme(value);
                  } on Object catch (error) {
                    _report(error);
                  }
                },
                items: const [
                  DropdownMenuItem(
                    value: ThemeMode.dark,
                    child: Text('Тёмная'),
                  ),
                  DropdownMenuItem(
                    value: ThemeMode.light,
                    child: Text('Светлая'),
                  ),
                  DropdownMenuItem(
                    value: ThemeMode.system,
                    child: Text('Системная'),
                  ),
                ],
              ),
            ),
            const Divider(),
            _section('Локальные данные'),
            ListTile(
              leading: const Icon(Icons.file_upload_outlined),
              title: const Text('Экспорт истории и пресетов'),
              onTap: _backupBusy ? null : () => _export(state),
            ),
            ListTile(
              leading: const Icon(Icons.file_download_outlined),
              title: const Text('Импорт из JSON'),
              onTap: _backupBusy ? null : () => _import(state),
            ),
            if (_backupBusy) const LinearProgressIndicator(),
          ],
        ),
      ),
    );
  }

  Widget _section(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
    child: Text(
      text,
      style: Theme.of(context).textTheme.labelLarge?.copyWith(
        color: Theme.of(context).colorScheme.primary,
      ),
    ),
  );
}

class _ProfilePage extends StatefulWidget {
  const _ProfilePage({
    required this.state,
    required this.profile,
    required this.credentials,
  });

  final ChatController state;
  final OllamaProfile? profile;
  final SshCredentials credentials;

  @override
  State<_ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<_ProfilePage> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(
    text: widget.profile?.name ?? 'Ollama',
  );
  late final _url = TextEditingController(
    text: widget.profile?.url ?? 'http://127.0.0.1:11434',
  );
  late final _host = TextEditingController(text: widget.profile?.host);
  late final _port = TextEditingController(
    text: '${widget.profile?.port ?? 22}',
  );
  late final _username = TextEditingController(text: widget.profile?.username);
  late final _key = TextEditingController(text: widget.credentials.privateKey);
  late final _password = TextEditingController(
    text: widget.credentials.password,
  );
  late final _passphrase = TextEditingController(
    text: widget.credentials.passphrase,
  );
  late final _localPort = TextEditingController(
    text: '${widget.profile?.localPort ?? 11434}',
  );
  late final _remotePort = TextEditingController(
    text: '${widget.profile?.remotePort ?? 11434}',
  );
  late ConnectionMode _mode = widget.profile?.mode ?? ConnectionMode.direct;
  late SshAuth _auth = widget.profile?.auth ?? SshAuth.key;
  bool _revealKey = false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    for (final field in [
      _name,
      _url,
      _host,
      _port,
      _username,
      _key,
      _password,
      _passphrase,
      _localPort,
      _remotePort,
    ]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _importKey() async {
    try {
      final selection = await FilePicker.platform.pickFiles();
      final picked = selection?.files.single;
      if (picked == null || picked.path == null) return;
      if (picked.size > 128 * 1024) {
        throw const FormatException('Файл SSH-ключа слишком большой.');
      }
      final key = await File(picked.path!).readAsString();
      if (!mounted) return;
      setState(() {
        _key.text = key;
        _error = null;
      });
    } on Object catch (error) {
      if (mounted) setState(() => _error = ChatController.errorMessage(error));
    }
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final ssh = _mode == ConnectionMode.ssh;
      final credentials = SshCredentials(
        password: _password.text,
        privateKey: _key.text,
        passphrase: _passphrase.text,
      );
      if (ssh && _auth == SshAuth.key) SshTunnel.parseIdentities(credentials);
      final profile = OllamaProfile(
        id: widget.profile?.id ?? widget.state.newId(),
        name: _name.text.trim(),
        url: _url.text.trim(),
        mode: _mode,
        host: _host.text.trim(),
        port: ssh ? int.parse(_port.text.trim()) : widget.profile?.port ?? 22,
        username: _username.text.trim(),
        auth: _auth,
        localPort: ssh
            ? int.parse(_localPort.text.trim())
            : widget.profile?.localPort ?? 11434,
        remotePort: ssh
            ? int.parse(_remotePort.text.trim())
            : widget.profile?.remotePort ?? 11434,
      );
      await widget.state.saveProfile(profile, credentials);
      if (mounted) Navigator.pop(context);
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = ChatController.errorMessage(error);
        });
      }
    }
  }

  Future<void> _forgetHost() async {
    final profile = widget.profile;
    if (profile == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Забыть отпечаток SSH-сервера?'),
        content: const Text(
          'При следующем подключении нужно будет сверить отпечаток заново.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Забыть'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      try {
        await widget.state.secrets.forgetHost(profile.host, profile.port);
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('Отпечаток удалён')));
        }
      } on Object catch (error) {
        if (mounted) {
          setState(() => _error = ChatController.errorMessage(error));
        }
      }
    }
  }

  String? _required(String? value) =>
      (value ?? '').trim().isEmpty ? 'Заполните поле' : null;

  String? _validateUrl(String? value) {
    final uri = Uri.tryParse(value?.trim() ?? '');
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.port < 1 ||
        uri.port > 65535) {
      return 'Введите адрес вида http://192.168.1.10:11434';
    }
    return null;
  }

  String? _validatePort(String? value) {
    final port = int.tryParse(value?.trim() ?? '');
    return port == null || port < 1 || port > 65535
        ? 'Допустимы порты от 1 до 65535'
        : null;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.profile == null ? 'Новое подключение' : 'Подключение Ollama',
      ),
    ),
    body: SafeArea(
      child: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _field(_name, 'Название', validator: _required),
            SegmentedButton<ConnectionMode>(
              segments: const [
                ButtonSegment(
                  value: ConnectionMode.direct,
                  label: Text('Напрямую'),
                  icon: Icon(Icons.dns_outlined),
                ),
                ButtonSegment(
                  value: ConnectionMode.ssh,
                  label: Text('Через SSH'),
                  icon: Icon(Icons.vpn_key_outlined),
                ),
              ],
              selected: {_mode},
              onSelectionChanged: _saving
                  ? null
                  : (selection) => setState(() => _mode = selection.single),
            ),
            const SizedBox(height: 16),
            if (_mode == ConnectionMode.direct)
              _field(
                _url,
                'URL Ollama',
                validator: _validateUrl,
                keyboard: TextInputType.url,
              )
            else ...[
              _field(
                _host,
                'SSH-сервер',
                validator: _required,
                keyboard: TextInputType.url,
              ),
              _field(
                _port,
                'Порт SSH',
                validator: _validatePort,
                keyboard: TextInputType.number,
              ),
              _field(_username, 'Имя пользователя', validator: _required),
              DropdownButtonFormField<SshAuth>(
                initialValue: _auth,
                decoration: const InputDecoration(labelText: 'Вход по SSH'),
                items: const [
                  DropdownMenuItem(
                    value: SshAuth.key,
                    child: Text('Приватный ключ'),
                  ),
                  DropdownMenuItem(
                    value: SshAuth.password,
                    child: Text('Пароль'),
                  ),
                ],
                onChanged: _saving
                    ? null
                    : (value) {
                        if (value != null) setState(() => _auth = value);
                      },
              ),
              const SizedBox(height: 12),
              if (_auth == SshAuth.key) ...[
                _field(
                  _key,
                  'Приватный ключ Ed25519 / RSA',
                  validator: _required,
                  secret: !_revealKey,
                  lines: _revealKey ? 5 : 1,
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _saving ? null : _importKey,
                      icon: const Icon(Icons.file_open_outlined),
                      label: const Text('Выбрать файл'),
                    ),
                    TextButton(
                      onPressed: _saving
                          ? null
                          : () => setState(() => _revealKey = !_revealKey),
                      child: Text(_revealKey ? 'Скрыть ключ' : 'Показать ключ'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _field(
                  _passphrase,
                  'Парольная фраза (если есть)',
                  secret: true,
                ),
              ] else
                _field(
                  _password,
                  'Пароль SSH',
                  validator: _required,
                  secret: true,
                ),
              _field(
                _localPort,
                'Локальный порт',
                validator: _validatePort,
                keyboard: TextInputType.number,
              ),
              _field(
                _remotePort,
                'Порт Ollama на SSH-сервере',
                validator: _validatePort,
                keyboard: TextInputType.number,
              ),
              if (widget.profile?.mode == ConnectionMode.ssh)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: _saving ? null : _forgetHost,
                    child: const Text('Забыть отпечаток SSH-сервера'),
                  ),
                ),
            ],
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'Сохраняем…' : 'Сохранить'),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _field(
    TextEditingController controller,
    String label, {
    String? Function(String?)? validator,
    TextInputType? keyboard,
    bool secret = false,
    int lines = 1,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: controller,
      enabled: !_saving,
      validator: validator,
      keyboardType: keyboard,
      minLines: lines,
      maxLines: lines,
      autocorrect: false,
      enableSuggestions: false,
      obscureText: secret,
      decoration: InputDecoration(
        labelText: label,
        alignLabelWithHint: lines > 1,
      ),
    ),
  );
}
