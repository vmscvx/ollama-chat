import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:uuid/uuid.dart';

import '../../core/database/chat_database.dart';
import '../../core/agent_models.dart';
import '../../core/generation_background.dart';
import '../../core/models.dart';
import '../../core/security/secret_store.dart';
import '../agent/agent_service.dart';
import '../agent/agent_web.dart';
import '../llm_providers/ollama_service.dart';
import '../ssh_tunnel/ssh_tunnel.dart';

final chatProvider = ChangeNotifierProvider<ChatController>(
  (ref) => ChatController(),
);

class ChatController extends ChangeNotifier {
  ChatController() {
    _http = IOClient(
      HttpClient()..connectionTimeout = const Duration(seconds: 12),
    );
    _ollama = OllamaService(_http);
    _agent = AgentService(_ollama, AgentWeb(_http));
    _tunnel = SshTunnel(secrets, _onTunnelChange);
  }

  final database = ChatDatabase();
  final secrets = const SecretStore();
  final _uuid = const Uuid();
  final _background = GenerationBackground();
  late final http.Client _http;
  late final OllamaService _ollama;
  late final AgentService _agent;
  late final SshTunnel _tunnel;
  late final HostTrustPrompt _confirmHost;
  final _capabilities = <String, Set<String>>{};
  Future<void>? _refresh;
  Completer<void>? _abort;
  Timer? _reconnect;
  bool _disposed = false;
  bool _foreground = true;
  bool _verifyAfterReply = false;
  int _catalogRevision = 0;
  int _reconnectAttempts = 0;

  bool loading = true;
  bool loadingModels = false;
  bool switching = false;
  String? startupError;
  String? connectionError;
  String? replyError;
  String? tunnelError;
  AgentTool? agentProgress;
  TunnelStatus tunnelStatus = TunnelStatus.disconnected;
  ThemeMode theme = ThemeMode.dark;
  GenerationSettings defaults = const GenerationSettings();
  List<OllamaProfile> profiles = const [];
  List<PromptPreset> presets = const [];
  List<String> models = const [];
  List<ChatMessage> messages = const [];
  ChatSummary? chat;
  OllamaProfile? profile;
  String _newChatModel = '';
  String get model =>
      (chat?.model.isNotEmpty ?? false) ? chat!.model : _newChatModel;
  bool get supportsPhotos => _capabilities[model]?.contains('vision') ?? false;
  bool get agentAvailable => Platform.isAndroid;
  ChatMode get mode => chat?.mode ?? ChatMode.standard;
  bool get supportsTools => _capabilities[model]?.contains('tools') ?? false;
  bool get generating => _abort != null;
  bool get busy => generating || switching;

  Future<void> initialise(HostTrustPrompt confirmHost) async {
    _confirmHost = confirmHost;
    try {
      profiles = await database.profiles();
      presets = await database.presets();
      final savedProfile = await database.preference('profile');
      profile =
          profiles.where((item) => item.id == savedProfile).firstOrNull ??
          profiles.firstOrNull;
      final savedTheme = await database.preference('theme');
      theme =
          ThemeMode.values
              .where((value) => value.name == savedTheme)
              .firstOrNull ??
          ThemeMode.dark;
      final savedSettings = await database.preference('generation');
      if (savedSettings != null) {
        defaults = GenerationSettings.fromJson(
          decodeObject(jsonDecode(savedSettings)),
        );
      }
      _newChatModel = await database.preference('model') ?? '';
      final lastChat = await database.preference('chat');
      if (lastChat != null && lastChat.isNotEmpty) {
        chat = await database.chat(lastChat);
        if (chat != null) messages = await database.messages(lastChat);
      }
    } on Object {
      startupError = 'Не удалось прочитать локальные данные приложения.';
    } finally {
      loading = false;
      _notify();
    }
    if (startupError == null) await refreshModels();
  }

  void setForeground(bool foreground) {
    if (_foreground == foreground) return;
    _foreground = foreground;
    if (!foreground) {
      _reconnect?.cancel();
      return;
    }
    if (!loading && startupError == null && !switching) {
      _reconnectAttempts = 0;
      if (generating) {
        _verifyAfterReply = true;
      } else {
        unawaited(refreshModels(verifyTunnel: true));
      }
    }
  }

  Future<void> refreshModels({bool verifyTunnel = false}) {
    final selected = profile;
    if (selected == null || _disposed) return Future.value();
    return _refresh ??=
        _fetchModels(
          selected,
          _catalogRevision,
          verifyTunnel: verifyTunnel,
        ).whenComplete(() {
          _refresh = null;
        });
  }

  Future<void> _fetchModels(
    OllamaProfile selected,
    int revision, {
    required bool verifyTunnel,
  }) async {
    loadingModels = true;
    connectionError = null;
    _notify();
    try {
      await _ensureConnection(selected, verifyTunnel: verifyTunnel);
      final fetched = await _ollama.models(selected.endpoint);
      if (revision != _catalogRevision || _disposed) return;
      models = fetched;
      if (model.isEmpty || (chat == null && !models.contains(model))) {
        _newChatModel = models.firstOrNull ?? '';
      }
      if (models.contains(model)) {
        await _readCapabilities(selected, model, revision);
      }
      _reconnectAttempts = 0;
    } on Object catch (error) {
      if (revision == _catalogRevision) connectionError = errorMessage(error);
    } finally {
      if (revision == _catalogRevision) {
        loadingModels = false;
        _notify();
      }
    }
  }

  Future<void> _ensureConnection(
    OllamaProfile selected, {
    bool verifyTunnel = false,
  }) async {
    if (selected.mode == ConnectionMode.ssh) {
      await _tunnel.open(selected, _confirmHost, verifyAlive: verifyTunnel);
    }
  }

  Future<Set<String>> _readCapabilities(
    OllamaProfile selected,
    String model,
    int revision,
  ) async {
    final cached = _capabilities[model];
    if (cached != null) return cached;
    try {
      final found = await _ollama.capabilities(selected.endpoint, model);
      if (revision == _catalogRevision) {
        _capabilities[model] = found;
        _notify();
      }
      return found;
    } on Object {
      // Older versions can still be used for text chat if model capabilities are absent.
      return const {};
    }
  }

  void _onTunnelChange(TunnelStatus state, String? message) {
    tunnelStatus = state;
    tunnelError = message;
    if (state == TunnelStatus.error && message == 'SSH-соединение прервано.') {
      _scheduleReconnect();
    }
    _notify();
  }

  void _scheduleReconnect() {
    if (!_foreground || _disposed || _reconnectAttempts >= 3) return;
    if (generating) {
      _verifyAfterReply = true;
      return;
    }
    _reconnect?.cancel();
    _reconnect = Timer(Duration(seconds: 2 << _reconnectAttempts++), () async {
      await refreshModels(verifyTunnel: true);
      if (tunnelStatus == TunnelStatus.error) _scheduleReconnect();
    });
  }

  Future<void> activateProfile(OllamaProfile? selected) async {
    if (busy) return;
    switching = true;
    _notify();
    try {
      ++_catalogRevision;
      _reconnect?.cancel();
      _reconnectAttempts = 0;
      await _tunnel.close();
      await _refresh;
      await database.setPreference('profile', selected?.id ?? '');
      profile = selected;
      models = const [];
      _capabilities.clear();
      loadingModels = false;
      connectionError = null;
      _newChatModel = '';
    } finally {
      switching = false;
      _notify();
    }
    await refreshModels();
  }

  Future<void> saveProfile(
    OllamaProfile updated,
    SshCredentials credentials,
  ) async {
    if (updated.mode == ConnectionMode.ssh) {
      await secrets.saveCredentials(updated.id, credentials);
    }
    await database.saveProfile(updated);
    profiles = await database.profiles();
    _notify();
    if (profile == null || profile?.id == updated.id) {
      await activateProfile(updated);
    }
  }

  Future<void> deleteProfile(String id) async {
    await database.deleteProfile(id);
    await secrets.removeCredentials(id);
    profiles = await database.profiles();
    if (profile?.id == id) await activateProfile(profiles.firstOrNull);
    _notify();
  }

  Future<void> selectModel(String selected) async {
    if (busy || selected == model) return;
    final current = chat;
    if (current != null) {
      final updated = current.copyWith(model: selected);
      if (messages.isNotEmpty) await database.saveChat(updated);
      chat = updated;
    }
    _newChatModel = selected;
    await database.setPreference('model', selected);
    _notify();
    final server = profile;
    if (server != null) {
      await _readCapabilities(server, selected, _catalogRevision);
    }
  }

  Future<void> setMode(ChatMode mode) async {
    if (!agentAvailable ||
        busy ||
        (mode != ChatMode.standard && !supportsTools)) {
      return;
    }
    final updated = (chat ?? _newChat()).copyWith(mode: mode);
    if (messages.isNotEmpty) await database.saveChat(updated);
    chat = updated;
    replyError = null;
    _notify();
  }

  Future<void> setTheme(ThemeMode mode) async {
    await database.setPreference('theme', mode.name);
    theme = mode;
    _notify();
  }

  Future<void> saveDefaults(GenerationSettings updated) async {
    await database.setPreference('generation', jsonEncode(updated.toJson()));
    defaults = updated;
    _notify();
  }

  Future<void> saveChatSettings(GenerationSettings updated) async {
    final current = chat ?? _newChat();
    final revised = current.copyWith(settings: updated);
    // Keep an empty chat in memory until its first message.
    if (messages.isNotEmpty) {
      await database.saveChat(revised);
    }
    chat = revised;
    _notify();
  }

  Future<void> savePreset(PromptPreset preset) async {
    await database.savePreset(preset);
    presets = await database.presets();
    _notify();
  }

  Future<void> deletePreset(String id) async {
    await database.deletePreset(id);
    presets = await database.presets();
    _notify();
  }

  Future<int> importBackup(String payload) async {
    final added = await database.importBackup(payload);
    presets = await database.presets();
    _notify();
    return added;
  }

  String newId() => _uuid.v4();

  Future<void> startNewChat() async {
    if (busy) return;
    chat = null;
    messages = const [];
    replyError = null;
    _notify();
    await database.setPreference('chat', '');
  }

  Future<void> openChat(ChatSummary selected) async {
    if (busy) return;
    switching = true;
    _notify();
    try {
      final latest = await database.chat(selected.id);
      if (latest == null) return;
      final saved = await database.messages(selected.id);
      await database.setPreference('chat', selected.id);
      chat = latest;
      messages = saved;
      replyError = null;
    } finally {
      switching = false;
      _notify();
    }
    final server = profile;
    if (server != null && models.contains(model)) {
      await _readCapabilities(server, model, _catalogRevision);
    }
  }

  Future<void> renameChat(ChatSummary selected, String title) async {
    await database.renameChat(selected.id, title);
    if (chat?.id == selected.id) chat = chat!.copyWith(title: title);
    _notify();
  }

  Future<void> deleteChat(String id) async {
    await database.deleteChat(id);
    if (chat?.id == id) await startNewChat();
    _notify();
  }

  ChatSummary _newChat() => ChatSummary(
    id: newId(),
    title: '',
    updatedAt: DateTime.now(),
    model: model,
  );

  Future<void> send(String text, PhotoAttachment? photo) => _generate(
    prefixLength: messages.length,
    user: ChatMessage(
      id: newId(),
      role: MessageRole.user,
      text: text,
      photo: photo,
    ),
  );

  Future<void> edit(int at, String text) => _generate(
    prefixLength: at,
    user: ChatMessage(
      id: messages[at].id,
      role: MessageRole.user,
      text: text,
      photo: messages[at].photo,
    ),
  );

  Future<void> regenerate() async {
    final lastUser = messages.lastIndexWhere(
      (message) => message.role == MessageRole.user,
    );
    if (lastUser >= 0) {
      await _generate(prefixLength: lastUser, user: messages[lastUser]);
    }
  }

  Future<void> _generate({
    required int prefixLength,
    required ChatMessage user,
  }) async {
    final selected = profile;
    final chosenModel = model;
    if (busy ||
        selected == null ||
        chosenModel.isEmpty ||
        !models.contains(chosenModel)) {
      return;
    }
    final abort = Completer<void>();
    _abort = abort;
    replyError = null;

    final current = chat ?? _newChat();
    final useAgent = agentAvailable && current.mode != ChatMode.standard;
    if (useAgent && !supportsTools) {
      replyError =
          'Выбранная модель не поддерживает инструменты режима агента.';
      _abort = null;
      abort.complete();
      _notify();
      return;
    }
    final updated = current.copyWith(
      model: chosenModel,
      updatedAt: DateTime.now(),
      title: current.title.isEmpty ? _title(user.text) : current.title,
    );
    final history = [...messages.take(prefixLength), user];
    final responseId = newId();
    final settings = updated.settings.withDefaults(defaults);
    final answer = StringBuffer();
    final thinking = StringBuffer();
    final steps = <AgentStep>[];
    ContextUsage? usage;
    Future<int?>? runningWindow;

    void recordContext(OllamaTurnStats stats) {
      final prompt = stats.promptTokens;
      final output = stats.outputTokens;
      if (prompt == null || output == null) return;
      if (prompt + output <= (usage?.totalTokens ?? -1)) return;
      usage = ContextUsage(
        promptTokens: prompt,
        outputTokens: output,
        window: settings.context,
      );
      runningWindow ??= _ollama.runningContext(selected.endpoint, chosenModel);
    }

    ChatMessage response({required bool interrupted}) => ChatMessage(
      id: responseId,
      role: MessageRole.assistant,
      text: answer.toString(),
      thinking: thinking.toString(),
      model: chosenModel,
      interrupted: interrupted,
      agentSteps: List.unmodifiable(steps),
      contextUsage: usage,
    );

    var persisted = false;
    var complete = false;
    _notify();
    try {
      await _background.start(
        responseId,
        onInterrupted: (reason) {
          if (abort.isCompleted) return;
          if (reason != null) replyError = reason;
          abort.complete();
          _notify();
        },
      );
      await database.replaceMessages(updated, prefixLength, [
        user,
        response(interrupted: true),
      ]);
      persisted = true;
      chat = updated;
      messages = [...history, response(interrupted: false)];
      _notify();
      await database.setPreference('chat', updated.id);
      if (abort.isCompleted) return;
      await _ensureConnection(selected);
      final capabilities = await _readCapabilities(
        selected,
        chosenModel,
        _catalogRevision,
      );
      if (abort.isCompleted) return;
      final includePhotos = capabilities.contains('vision');
      final clock = Stopwatch()..start();
      var paintedAt = 0;
      var savedAt = 0;
      var receivedCharacters = 0;
      final stream = useAgent
          ? _agent.respond(
              base: selected.endpoint,
              model: chosenModel,
              settings: settings,
              messages: history,
              includePhotos: includePhotos,
              session: responseId,
              searchKey: await secrets.langSearchKey(),
              requireWeb: current.mode == ChatMode.webSearch,
              stop: abort,
              onProgress: (tool) {
                agentProgress = tool;
                _notify();
              },
              onStep: (step) async {
                steps.add(step);
                if (step.stats case final stats?) recordContext(stats);
                messages = [...history, response(interrupted: false)];
                _notify();
                await database.updateResponse(
                  updated.id,
                  history.length,
                  response(interrupted: true),
                );
              },
            )
          : _ollama.chat(
              base: selected.endpoint,
              model: chosenModel,
              settings: settings,
              messages: history,
              includePhotos: includePhotos,
              abort: abort.future,
              onDone: recordContext,
            );
      await for (final delta in stream) {
        if (delta.resetText) answer.clear();
        answer.write(delta.text);
        thinking.write(delta.thinking);
        receivedCharacters += delta.text.length + delta.thinking.length;
        final now = clock.elapsedMilliseconds;
        if (delta.resetText || now - paintedAt >= 33) {
          paintedAt = now;
          messages = [...history, response(interrupted: false)];
          _notify();
        }
        if (now - savedAt >= 1000) {
          savedAt = now;
          unawaited(_background.report(responseId, receivedCharacters));
          await database.updateResponse(
            updated.id,
            history.length,
            response(interrupted: true),
          );
        }
      }
      complete = !abort.isCompleted;
    } on http.RequestAbortedException {
      if (!abort.isCompleted) replyError = 'Запрос прерван.';
    } on Object catch (error) {
      if (!abort.isCompleted) replyError = errorMessage(error);
    } finally {
      if (persisted) {
        if (await runningWindow case final window?) {
          usage = usage?.withReportedWindow(window);
        }
        final finalResponse = response(interrupted: !complete);
        messages = [...history, finalResponse];
        try {
          await database.updateResponse(
            updated.id,
            history.length,
            finalResponse,
          );
        } on Object {
          replyError = 'Не удалось сохранить ответ.';
        }
      }
      if (!abort.isCompleted) abort.complete();
      await _background.finish(responseId, success: complete);
      _abort = null;
      agentProgress = null;
      _notify();
      if (_verifyAfterReply) {
        _verifyAfterReply = false;
        if (_foreground && !_disposed) {
          unawaited(refreshModels(verifyTunnel: true));
        }
      }
    }
  }

  String _title(String text) {
    final words = text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (words.isEmpty) return 'Диалог с фото';
    if (words.runes.length <= 56) return words;
    return '${String.fromCharCodes(words.runes.take(55))}…';
  }

  void stop() {
    final abort = _abort;
    if (abort != null && !abort.isCompleted) abort.complete();
  }

  static String errorMessage(Object error) => switch (error) {
    OllamaException(:final message) => message,
    TunnelException(:final message) => message,
    FormatException(:final message) => message,
    TimeoutException() => 'Сервер не ответил вовремя.',
    SocketException() || http.ClientException() =>
      'Нет связи с Ollama. Проверьте адрес и подключение.',
    _ => 'Не удалось выполнить операцию.',
  };

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _reconnect?.cancel();
    stop();
    unawaited(_tunnel.close());
    _http.close();
    super.dispose();
  }
}
