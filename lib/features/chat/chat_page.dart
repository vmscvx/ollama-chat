import 'dart:async';
import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart' as ios;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/agent_models.dart';
import '../../core/models.dart';
import '../../core/theme/platform_button.dart';
import '../../core/theme/platform_widgets.dart';
import '../settings/generation_page.dart';
import '../settings/settings_page.dart';
import '../ssh_tunnel/ssh_tunnel.dart';
import 'chat_controller.dart';
import 'chat_drawer.dart';
import 'chat_message_view.dart';
import 'ios_chat_navigation.dart';

class ChatPage extends ConsumerStatefulWidget {
  const ChatPage({super.key});

  @override
  ConsumerState<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends ConsumerState<ChatPage>
    with WidgetsBindingObserver {
  final _composer = TextEditingController();
  final _scroll = ScrollController();
  final _imagePicker = ImagePicker();
  PhotoAttachment? _photo;
  bool _follow = true;
  bool _scrollScheduled = false;
  bool _picking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeMetrics() {
    if (usesCupertino) _scheduleScroll();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _composer.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _report(Object error) => _toast(ChatController.errorMessage(error));

  void _toast(String message) {
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  void _scheduleScroll() {
    if (!_follow || _scrollScheduled) return;
    _scrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollScheduled = false;
      if (mounted && _follow && _scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  void _jumpToLatest() {
    setState(() => _follow = true);
    _scheduleScroll();
  }

  bool _onUserScroll(UserScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification.direction == ScrollDirection.forward && _follow) {
      setState(() => _follow = false);
    } else if (notification.direction == ScrollDirection.idle &&
        !_follow &&
        notification.metrics.extentAfter < 40) {
      setState(() => _follow = true);
    }
    return false;
  }

  Future<void> _settings() => Navigator.of(
    context,
  ).push<void>(platformRoute((_) => const SettingsPage()));

  Future<void> _newChat() async {
    _clearComposer();
    try {
      await ref.read(chatProvider).startNewChat();
    } on Object catch (error) {
      _report(error);
    }
  }

  Future<void> _openChat(ChatSummary chat) async {
    _clearComposer();
    try {
      await ref.read(chatProvider).openChat(chat);
    } on Object catch (error) {
      _report(error);
    }
  }

  void _clearComposer() {
    _composer.clear();
    setState(() {
      _photo = null;
      _follow = true;
    });
  }

  Future<void> _chooseModel(ChatController state) async {
    FocusScope.of(context).unfocus();
    final selected = usesCupertino
        ? await Navigator.of(context).push<String>(
            platformRoute((_) => _ModelPicker(state.models, state.model)),
          )
        : await showPlatformSheet<String>(
            context: context,
            isScrollControlled: true,
            builder: (context) => _ModelPicker(state.models, state.model),
          );
    if (!mounted || selected == null) return;
    try {
      await state.selectModel(selected);
      if (!state.supportsPhotos &&
          (state.messages.any((item) => item.photo != null) ||
              _photo != null)) {
        _toast(
          'Эта модель принимает только текст. Фото из истории не попадут в запрос.',
        );
      }
    } on Object catch (error) {
      _report(error);
    }
  }

  Future<void> _choosePhoto(ChatController state) async {
    final source = usesCupertino
        ? await showIosChoices(context, const {
            ImageSource.camera: 'Снять фото',
            ImageSource.gallery: 'Выбрать из галереи',
          })
        : await showPlatformSheet<ImageSource>(
            context: context,
            builder: (context) => SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    leading: const Icon(Icons.photo_camera_outlined),
                    title: const Text('Снять фото'),
                    onTap: () => Navigator.pop(context, ImageSource.camera),
                  ),
                  ListTile(
                    leading: const Icon(Icons.photo_library_outlined),
                    title: const Text('Выбрать из галереи'),
                    onTap: () => Navigator.pop(context, ImageSource.gallery),
                  ),
                ],
              ),
            ),
          );
    if (!mounted || source == null || _picking) return;
    setState(() => _picking = true);
    try {
      final target = state.chat?.id ?? '';
      await state.database.setPreference('photo_draft_chat', target);
      await state.database.setPreference('photo_draft_text', _composer.text);
      final image = await _imagePicker.pickImage(
        source: source,
        maxWidth: 1400,
        maxHeight: 1400,
        imageQuality: 80,
        requestFullMetadata: false,
      );
      if (image != null && target == (state.chat?.id ?? '')) {
        await _setPhoto(image);
      }
    } on Object catch (error) {
      _report(error);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _recoverPhoto(ChatController state) async {
    if (!Platform.isAndroid) return;
    try {
      final lost = await _imagePicker.retrieveLostData();
      if (!mounted || lost.isEmpty) return;
      final target = await state.database.preference('photo_draft_chat');
      if (!mounted || target != (state.chat?.id ?? '')) return;
      final restored = lost.files?.firstOrNull;
      if (restored != null) {
        final draft = await state.database.preference('photo_draft_text');
        if (!mounted) return;
        if (_composer.text.isEmpty && draft != null) _composer.text = draft;
        await _setPhoto(restored);
      } else {
        _toast('Не удалось восстановить фото.');
      }
    } on Object catch (error) {
      _report(error);
    }
  }

  Future<void> _setPhoto(XFile file) async {
    if (await file.length() > maximumPhotoBytes) {
      throw const FormatException(
        'Фото больше 1 МБ после уменьшения. Выберите снимок меньшего размера.',
      );
    }
    final photo = PhotoAttachment(await file.readAsBytes());
    if (mounted) setState(() => _photo = photo);
  }

  Future<void> _send(ChatController state) async {
    final text = _composer.text.trim();
    final photo = _photo;
    if (state.busy || (text.isEmpty && photo == null)) return;
    if (photo != null && !state.supportsPhotos) {
      _toast('Выберите модель с поддержкой фото или уберите вложение.');
      return;
    }
    if (!usesCupertino) FocusScope.of(context).unfocus();
    _clearComposer();
    final previous = state.messages;
    await state.send(text, photo);
    if (mounted &&
        identical(previous, state.messages) &&
        _composer.text.isEmpty &&
        _photo == null) {
      _composer.text = text;
      setState(() => _photo = photo);
    }
  }

  Future<void> _edit(ChatController state, int index) async {
    final selected = state.messages[index];
    final edited = await showPlatformDialog<String>(
      context: context,
      builder: (context) =>
          _EditMessageDialog(selected.text, selected.photo != null),
    );
    if (edited == null || !mounted) return;
    _jumpToLatest();
    await state.edit(index, edited);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(chatProvider);
    ref.listen(chatProvider.select((state) => state.loading), (_, loading) {
      if (!loading) unawaited(_recoverPhoto(ref.read(chatProvider)));
    });
    ref.listen(
      chatProvider.select(
        (state) => (state.messages, state.connectionError, state.replyError),
      ),
      (_, _) => _scheduleScroll(),
    );

    final ready =
        !state.busy &&
        state.models.contains(state.model) &&
        state.profile != null;
    final tunnel = state.profile?.mode == ConnectionMode.ssh;
    final modelTitle = state.model.isEmpty
        ? 'Ollama Chat'
        : displayModelName(state.model);
    final contextUsage = state.messages.reversed
        .where((message) => message.model == state.model)
        .map((message) => message.contextUsage)
        .nonNulls
        .firstOrNull;
    final configuredWindow =
        state.chat?.settings.context ?? state.defaults.context;
    final contextRing = state.model.isEmpty
        ? null
        : _ContextRing(usage: contextUsage, configuredWindow: configuredWindow);
    final VoidCallback? chooseModel = !state.busy && state.models.isNotEmpty
        ? () => _chooseModel(state)
        : null;
    void openHistory() {
      FocusScope.of(context).unfocus();
      Navigator.of(context).push<void>(
        platformRoute(
          (_) => ChatDrawer(
            onNew: _newChat,
            onOpen: _openChat,
            onSettings: () => unawaited(_settings()),
          ),
        ),
      );
    }

    final VoidCallback? configure =
        state.loading || state.busy || state.startupError != null
        ? null
        : () => Navigator.of(context).push<void>(
            platformRoute((_) => const GenerationPage(forChat: true)),
          );
    final settings = PlatformIconButton(
      tooltip: 'Настройки чата',
      onPressed: configure,
      icon: const Icon(Icons.tune),
    );
    final newChat = PlatformIconButton(
      tooltip: 'Новый чат',
      onPressed: state.loading || state.busy ? null : _newChat,
      icon: const Icon(Icons.edit_square),
    );

    final notices = [
      if (state.connectionError case final error?)
        _StatusBar(
          message: error,
          action: 'Повторить',
          onPressed: state.busy ? null : state.refreshModels,
        ),
      if (state.replyError case final error?) _StatusBar(message: error),
    ];
    final body = SafeArea(
      top: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxHeight < 300;
          final lines = constraints.maxHeight < 180
              ? 1
              : compact
              ? 2
              : usesCupertino
              ? 4
              : 5;
          final showComposer =
              !state.loading &&
              state.startupError == null &&
              (state.model.isNotEmpty || state.messages.isNotEmpty);
          return Column(
            children: [
              if (state.loadingModels)
                usesCupertino
                    ? const PlatformSpinner(small: true)
                    : const LinearProgressIndicator(minHeight: 2),
              Expanded(
                child: state.loading
                    ? const Center(child: PlatformSpinner())
                    : _timeline(state, ready, notices),
              ),
              if (showComposer &&
                  state.agentAvailable &&
                  (state.supportsTools || state.mode != ChatMode.standard))
                _AgentControls(state: state, compact: compact),
              if (showComposer)
                usesCupertino
                    ? _buildIosComposer(state, ready, contextRing, lines)
                    : _buildComposer(state, ready, contextRing, lines),
            ],
          );
        },
      ),
    );

    if (usesCupertino) {
      return Scaffold(
        resizeToAvoidBottomInset: false,
        body: ios.CupertinoPageScaffold(
          navigationBar: IosChatNavigation(
            title: modelTitle,
            fullTitle: state.model.isEmpty ? null : state.model,
            status: tunnel ? _tunnelLabel(state.tunnelStatus) : null,
            actions: {
              'history': openHistory,
              'model': chooseModel,
              'compose': newChat.onPressed,
              'generation': configure,
              'settings': _settings,
              'reconnect': !tunnel || state.loadingModels || state.busy
                  ? null
                  : state.refreshModels,
            },
          ),
          child: body,
        ),
      );
    }
    return Scaffold(
      drawer: ChatDrawer(
        onNew: _newChat,
        onOpen: _openChat,
        onSettings: () => unawaited(_settings()),
      ),
      appBar: AppBar(
        title: TextButton(
          key: const ValueKey('model-picker'),
          onPressed: chooseModel,
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 6),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  modelTitle,
                  semanticsLabel: state.model.isEmpty ? null : state.model,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (state.models.isNotEmpty)
                const Icon(Icons.expand_more, size: 19),
            ],
          ),
        ),
        actions: [
          if (tunnel) _TunnelButton(state: state),
          settings,
          newChat,
          const SizedBox(width: 4),
        ],
      ),
      body: body,
    );
  }

  Widget _timeline(ChatController state, bool ready, List<Widget> notices) {
    final messages = state.messages;
    final noticeSlivers = [
      for (final notice in notices) SliverToBoxAdapter(child: notice),
    ];
    return Stack(
      children: [
        NotificationListener<UserScrollNotification>(
          onNotification: _onUserScroll,
          child: CustomScrollView(
            controller: _scroll,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              if (messages.isEmpty) ...[
                ...noticeSlivers,
                SliverFillRemaining(hasScrollBody: false, child: _empty(state)),
              ] else ...[
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(18, 12, 18, 4),
                  sliver: SliverList.builder(
                    itemCount: messages.length,
                    itemBuilder: (context, index) {
                      final message = messages[index];
                      final last = index == messages.length - 1;
                      return Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 760),
                          child: ChatMessageView(
                            key: ValueKey(message.id),
                            message: message,
                            streaming: state.generating && last,
                            onEdit: ready && message.role == MessageRole.user
                                ? () => _edit(state, index)
                                : null,
                            onRegenerate:
                                ready &&
                                    last &&
                                    message.role == MessageRole.assistant
                                ? () {
                                    _jumpToLatest();
                                    unawaited(state.regenerate());
                                  }
                                : null,
                          ),
                        ),
                      );
                    },
                  ),
                ),
                ...noticeSlivers,
                const SliverToBoxAdapter(child: SizedBox(height: 8)),
              ],
            ],
          ),
        ),
        if (!_follow && messages.isNotEmpty)
          PositionedDirectional(
            bottom: 4,
            end: 12,
            child: PlatformIconButton(
              tonal: true,
              iosIcon: ios.CupertinoIcons.arrow_down_circle_fill,
              tooltip: 'К последнему сообщению',
              icon: const Icon(Icons.arrow_downward),
              onPressed: _jumpToLatest,
            ),
          ),
      ],
    );
  }

  Widget _empty(ChatController state) {
    final hasProfile = state.profile != null;
    final hasModels = state.models.isNotEmpty;
    final title =
        state.startupError ??
        (hasModels
            ? 'О чём поговорим?'
            : hasProfile
            ? 'Выберите модель Ollama'
            : 'Подключите Ollama');
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              usesCupertino
                  ? ios.CupertinoIcons.chat_bubble
                  : Icons.chat_bubble_outline,
              color: Theme.of(context).colorScheme.primary,
              size: 36,
            ),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            if (state.startupError == null && !hasModels) ...[
              const SizedBox(height: 10),
              Text(
                hasProfile
                    ? state.loadingModels
                          ? 'Загружаем список моделей с сервера.'
                          : 'Обновите список после установки моделей на сервере.'
                    : 'Подключитесь по адресу сервера или через SSH.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              if (!state.loadingModels)
                PlatformButton(
                  primary: true,
                  onPressed: state.busy
                      ? null
                      : (hasProfile ? state.refreshModels : _settings),
                  icon: Icon(
                    hasProfile ? Icons.refresh : Icons.settings_outlined,
                  ),
                  child: Text(
                    hasProfile ? 'Обновить модели' : 'Настроить подключение',
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildIosComposer(
    ChatController state,
    bool ready,
    Widget? contextRing,
    int lines,
  ) {
    final photo = _photo;
    final previewSize = lines < 3 ? 36.0 : 52.0;
    final color = ios.CupertinoColors.secondarySystemBackground.resolveFrom(
      context,
    );
    final separator = ios.CupertinoColors.separator.resolveFrom(context);
    final secondary = ios.CupertinoColors.secondaryLabel.resolveFrom(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (state.supportsPhotos) ...[
                PlatformIconButton(
                  icon: const Icon(ios.CupertinoIcons.plus),
                  iosIcon: ios.CupertinoIcons.plus,
                  tooltip: photo == null ? 'Прикрепить фото' : 'Заменить фото',
                  onPressed: ready && !_picking
                      ? () => _choosePhoto(state)
                      : null,
                ),
                const SizedBox(width: 4),
              ],
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: separator, width: .5),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (photo != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 10, 4, 0),
                          child: Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: Image.memory(
                                  photo.bytes,
                                  width: previewSize,
                                  height: previewSize,
                                  fit: BoxFit.cover,
                                  semanticLabel: 'Прикреплённое фото',
                                  errorBuilder: (_, _, _) =>
                                      const Icon(ios.CupertinoIcons.photo),
                                ),
                              ),
                              const Spacer(),
                              PlatformIconButton(
                                iosIcon: ios.CupertinoIcons.xmark_circle_fill,
                                iosColor: secondary,
                                tooltip: 'Убрать фото',
                                icon: const Icon(ios.CupertinoIcons.xmark),
                                onPressed: () => setState(() => _photo = null),
                              ),
                            ],
                          ),
                        ),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(
                            child: ios.CupertinoTextField(
                              controller: _composer,
                              enabled: state.profile != null,
                              placeholder: 'Сообщение',
                              decoration: null,
                              padding: const EdgeInsets.fromLTRB(14, 11, 0, 11),
                              textCapitalization: TextCapitalization.sentences,
                              keyboardType: TextInputType.multiline,
                              minLines: 1,
                              maxLines: lines,
                            ),
                          ),
                          ?contextRing,
                          ValueListenableBuilder<TextEditingValue>(
                            valueListenable: _composer,
                            builder: (_, input, _) {
                              final generating = state.generating;
                              final enabled =
                                  generating ||
                                  (ready &&
                                      !_picking &&
                                      (photo != null ||
                                          input.text.trim().isNotEmpty));
                              return ios.CupertinoButton(
                                padding: EdgeInsets.zero,
                                onPressed: !enabled
                                    ? null
                                    : generating
                                    ? state.stop
                                    : () => _send(state),
                                child: SizedBox.square(
                                  dimension: 44,
                                  child: Center(
                                    child: Semantics(
                                      label: generating
                                          ? 'Остановить генерацию'
                                          : 'Отправить',
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: enabled
                                              ? ios.CupertinoTheme.of(
                                                  context,
                                                ).primaryColor
                                              : ios.CupertinoColors.systemFill
                                                    .resolveFrom(context),
                                          shape: BoxShape.circle,
                                        ),
                                        child: SizedBox.square(
                                          dimension: 30,
                                          child: Icon(
                                            generating
                                                ? ios.CupertinoIcons.stop_fill
                                                : ios.CupertinoIcons.arrow_up,
                                            size: 17,
                                            color: enabled
                                                ? ios.CupertinoTheme.of(
                                                    context,
                                                  ).primaryContrastingColor
                                                : secondary,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildComposer(
    ChatController state,
    bool ready,
    Widget? contextRing,
    int lines,
  ) {
    final theme = Theme.of(context);
    final photo = _photo;
    final previewSize = lines < 3 ? 36.0 : 52.0;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 800),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 5, 12, 9),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (photo != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 8, 0),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.memory(
                            photo.bytes,
                            width: previewSize,
                            height: previewSize,
                            errorBuilder: (context, error, stack) =>
                                const Icon(Icons.broken_image_outlined),
                            fit: BoxFit.cover,
                          ),
                        ),
                        PlatformIconButton(
                          iosIcon: ios.CupertinoIcons.xmark,
                          tooltip: 'Убрать фото',
                          icon: const Icon(Icons.close),
                          onPressed: () => setState(() => _photo = null),
                        ),
                      ],
                    ),
                  ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (state.supportsPhotos)
                      Padding(
                        padding: const EdgeInsets.only(left: 4, bottom: 2),
                        child: PlatformIconButton(
                          iosIcon: ios.CupertinoIcons.plus,
                          tooltip: photo != null
                              ? 'Заменить фото'
                              : 'Прикрепить фото',
                          onPressed: ready && !_picking
                              ? () => _choosePhoto(state)
                              : null,
                          icon: const Icon(Icons.add_photo_alternate_outlined),
                        ),
                      ),
                    Expanded(
                      child: PlatformField(
                        controller: _composer,
                        minLines: 1,
                        maxLines: lines,
                        enabled: state.profile != null,
                        textCapitalization: TextCapitalization.sentences,
                        keyboardType: TextInputType.multiline,
                        decoration: const InputDecoration(
                          hintText: 'Сообщение',
                          filled: false,
                          border: InputBorder.none,
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 15,
                          ),
                        ),
                      ),
                    ),
                    if (contextRing != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: contextRing,
                      ),
                    Padding(
                      padding: const EdgeInsets.only(right: 6, bottom: 4),
                      child: ValueListenableBuilder<TextEditingValue>(
                        valueListenable: _composer,
                        builder: (context, input, _) => PlatformIconButton(
                          iosIcon: state.generating
                              ? ios.CupertinoIcons.stop_fill
                              : ios.CupertinoIcons.arrow_up,
                          prominent: true,
                          tooltip: state.generating
                              ? 'Остановить генерацию'
                              : 'Отправить',
                          onPressed: state.generating
                              ? state.stop
                              : ready &&
                                    !_picking &&
                                    (photo != null ||
                                        input.text.trim().isNotEmpty)
                              ? () => _send(state)
                              : null,
                          icon: Icon(
                            state.generating
                                ? Icons.stop_rounded
                                : Icons.arrow_upward_rounded,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ContextRing extends StatelessWidget {
  const _ContextRing({required this.usage, required this.configuredWindow});

  final ContextUsage? usage;
  final int? configuredWindow;

  @override
  Widget build(BuildContext context) {
    final last = usage;
    final window = last == null ? configuredWindow : last.window;
    final used = last?.totalTokens;
    final fraction = window != null && window > 0 && used != null
        ? (used / window).clamp(0.0, 1.0)
        : 0.0;
    final colors = Theme.of(context).colorScheme;
    final accent = usesCupertino
        ? ios.CupertinoTheme.of(context).primaryColor
        : colors.primary;
    final track = usesCupertino
        ? ios.CupertinoColors.systemFill.resolveFrom(context)
        : colors.onSurfaceVariant.withValues(alpha: .28);
    return PlatformIconButton(
      tooltip: 'Контекст',
      onPressed: () async {
        await showPlatformDialog<void>(
          context: context,
          builder: (context) => PlatformDialog(
            title: const Text('Контекст'),
            content: Text(
              [
                if (last != null) ...[
                  '${_tokens(last.totalTokens)} / ${_tokens(window)} токенов',
                  'Вход: ${_tokens(last.promptTokens)} · Выход: ${_tokens(last.outputTokens)}',
                  'Пик за ответ',
                ] else if (window != null)
                  'Окно: ${_tokens(window)} токенов'
                else
                  'Данные появятся после ответа Ollama.',
                if (window == null && last != null)
                  'Размер окна неизвестен'
                else if (window != null && last?.windowReported != true)
                  'Размер окна из настроек',
              ].join('\n'),
              textAlign: TextAlign.center,
            ),
            actions: [
              PlatformDialogAction(
                onPressed: () => Navigator.pop(context),
                primary: true,
                child: const Text('Готово'),
              ),
            ],
          ),
        );
      },
      icon: ExcludeSemantics(
        child: SizedBox.square(
          dimension: 19,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: fraction),
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            builder: (context, amount, _) => CircularProgressIndicator(
              value: amount,
              color: accent,
              backgroundColor: track,
              strokeWidth: 2,
              strokeAlign: 0,
              strokeCap: StrokeCap.round,
              trackGap: 0,
            ),
          ),
        ),
      ),
    );
  }

  static final _group = RegExp(r'\B(?=(\d{3})+(?!\d))');
  String _tokens(int? value) =>
      value?.toString().replaceAll(_group, '\u202f') ?? '—';
}

class _AgentControls extends StatelessWidget {
  const _AgentControls({required this.state, required this.compact});

  final ChatController state;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final controls = <Widget>[
      Tooltip(
        message: state.supportsTools
            ? 'Локальный Python и поиск в интернете'
            : 'Для агента нужна модель с поддержкой инструментов',
        child: FilterChip(
          avatar: const Icon(Icons.bolt_outlined, size: 18),
          label: const Text('Агент'),
          selected: state.mode == ChatMode.agent,
          onSelected: _select(context, ChatMode.agent),
        ),
      ),
      Tooltip(
        message: 'Использовать веб-источники для ответа',
        child: FilterChip(
          avatar: const Icon(Icons.language, size: 18),
          label: const Text('Искать в сети'),
          selected: state.mode == ChatMode.webSearch,
          onSelected: _select(context, ChatMode.webSearch),
        ),
      ),
      if (state.agentProgress case final tool?)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox.square(
              dimension: 14,
              child: PlatformSpinner(small: true),
            ),
            const SizedBox(width: 8),
            Semantics(
              liveRegion: true,
              child: Text(
                tool.progressLabel,
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ),
          ],
        ),
    ];
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 800),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: compact
              ? SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(spacing: 8, children: controls),
                )
              : Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: controls,
                ),
        ),
      ),
    );
  }

  ValueChanged<bool>? _select(BuildContext context, ChatMode mode) {
    if (state.busy || (!state.supportsTools && state.mode != mode)) return null;
    return (enabled) async {
      try {
        await state.setMode(enabled ? mode : ChatMode.standard);
      } on Object catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(ChatController.errorMessage(error))),
          );
        }
      }
    };
  }
}

String _tunnelLabel(TunnelStatus status) => switch (status) {
  TunnelStatus.disconnected => 'SSH отключён',
  TunnelStatus.connecting => 'Подключение по SSH',
  TunnelStatus.connected => 'SSH подключён',
  TunnelStatus.error => 'Ошибка SSH',
};

class _TunnelButton extends StatelessWidget {
  const _TunnelButton({required this.state});

  final ChatController state;

  @override
  Widget build(BuildContext context) {
    final label = state.tunnelStatus == TunnelStatus.error
        ? state.tunnelError ?? _tunnelLabel(state.tunnelStatus)
        : _tunnelLabel(state.tunnelStatus);
    final colors = Theme.of(context).colorScheme;
    return PlatformIconButton(
      tooltip: label,
      onPressed: state.loadingModels || state.busy ? null : state.refreshModels,
      icon: Badge(
        backgroundColor: switch (state.tunnelStatus) {
          TunnelStatus.connected => colors.primary,
          TunnelStatus.error => colors.error,
          _ => colors.outline,
        },
        child: const Icon(Icons.vpn_key_outlined, size: 20),
      ),
    );
  }
}

class _StatusBar extends StatelessWidget {
  const _StatusBar({required this.message, this.action, this.onPressed});

  final String message;
  final String? action;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 4),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: usesCupertino
                  ? ios.CupertinoColors.secondarySystemBackground.resolveFrom(
                      context,
                    )
                  : colors.errorContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 9, 8, 9),
              child: Row(
                children: [
                  Icon(
                    usesCupertino
                        ? ios.CupertinoIcons.exclamationmark_circle
                        : Icons.error_outline,
                    size: 19,
                    color: usesCupertino
                        ? ios.CupertinoColors.systemRed.resolveFrom(context)
                        : colors.onErrorContainer,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        message,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: usesCupertino ? null : colors.onErrorContainer,
                        ),
                      ),
                    ),
                  ),
                  if (action case final label?)
                    PlatformIconButton(
                      icon: const Icon(Icons.refresh),
                      iosIcon: ios.CupertinoIcons.arrow_clockwise,
                      tooltip: label,
                      onPressed: onPressed,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ModelPicker extends StatefulWidget {
  const _ModelPicker(this.models, this.selected);

  final List<String> models;
  final String selected;

  @override
  State<_ModelPicker> createState() => _ModelPickerState();
}

class _ModelPickerState extends State<_ModelPicker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final filtered = widget.models
        .where((entry) => entry.toLowerCase().contains(_query.toLowerCase()))
        .toList();
    final search = Padding(
      padding: const EdgeInsets.all(16),
      child: PlatformSearchField(
        onChanged: (value) => setState(() => _query = value),
        placeholder: 'Найти модель',
      ),
    );
    if (usesCupertino) {
      return ios.CupertinoPageScaffold(
        backgroundColor: ios.CupertinoColors.systemGroupedBackground,
        navigationBar: ios.CupertinoNavigationBar(
          automaticallyImplyLeading: false,
          transitionBetweenRoutes: false,
          backgroundColor: ios.CupertinoColors.systemGroupedBackground,
          middle: const Text('Модели Ollama'),
          trailing: PlatformIconButton(
            icon: const Icon(ios.CupertinoIcons.xmark),
            tooltip: 'Закрыть выбор модели',
            onPressed: () => Navigator.pop(context),
          ),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              search,
              Expanded(
                child: filtered.isEmpty
                    ? const Center(child: Text('Модели не найдены'))
                    : ListView.separated(
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        itemCount: filtered.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (_, index) => _modelRow(filtered[index]),
                      ),
              ),
            ],
          ),
        ),
      );
    }
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: FractionallySizedBox(
        heightFactor: keyboard > 0 ? 1 : .68,
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              search,
              Expanded(
                child: filtered.isEmpty
                    ? const Center(child: Text('Модели не найдены'))
                    : ListView.builder(
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        itemCount: filtered.length,
                        itemBuilder: (_, index) => _modelRow(filtered[index]),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _modelRow(String model) {
    final namespaceEnd = model.lastIndexOf('/');
    final selected = model == widget.selected;
    return PlatformRow(
      title: Text(
        displayModelName(model),
        maxLines: usesCupertino ? 1 : 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: namespaceEnd < 0
          ? null
          : Text(
              model.substring(0, namespaceEnd),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
      selected: selected,
      trailing: selected
          ? Icon(usesCupertino ? ios.CupertinoIcons.check_mark : Icons.check)
          : usesCupertino
          ? const SizedBox.shrink()
          : null,
      onTap: () => Navigator.pop(context, model),
    );
  }
}

class _EditMessageDialog extends StatefulWidget {
  const _EditMessageDialog(this.text, this.hasPhoto);

  final String text;
  final bool hasPhoto;

  @override
  State<_EditMessageDialog> createState() => _EditMessageDialogState();
}

class _EditMessageDialogState extends State<_EditMessageDialog> {
  late final _input = TextEditingController(text: widget.text);

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PlatformDialog(
    title: const Text('Редактировать сообщение'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        PlatformField(
          controller: _input,
          autofocus: true,
          minLines: 2,
          maxLines: 6,
        ),
        const SizedBox(height: 12),
        const Text('Последующие сообщения будут заменены новым ответом.'),
      ],
    ),
    actions: [
      PlatformDialogAction(
        onPressed: () => Navigator.pop(context),
        child: const Text('Отмена'),
      ),
      PlatformDialogAction(
        primary: true,
        onPressed: () {
          final text = _input.text.trim();
          if (text.isNotEmpty || widget.hasPhoto) Navigator.pop(context, text);
        },
        child: const Text('Продолжить'),
      ),
    ],
  );
}
