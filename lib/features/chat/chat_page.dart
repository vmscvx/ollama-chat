import 'dart:async';
import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart' as ios;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/models.dart';
import '../../core/theme/platform_button.dart';
import '../../core/theme/platform_widgets.dart';
import '../settings/generation_page.dart';
import '../settings/settings_page.dart';
import '../ssh_tunnel/ssh_tunnel.dart';
import 'chat_controller.dart';
import 'chat_drawer.dart';
import 'chat_message_view.dart';

class ChatPage extends ConsumerStatefulWidget {
  const ChatPage({super.key});

  @override
  ConsumerState<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends ConsumerState<ChatPage> {
  final _composer = TextEditingController();
  final _scroll = ScrollController();
  final _imagePicker = ImagePicker();
  PhotoAttachment? _photo;
  bool _follow = true;
  bool _scrollScheduled = false;
  bool _picking = false;

  @override
  void dispose() {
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
    final selected = await showPlatformSheet<String>(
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
    FocusScope.of(context).unfocus();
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
      chatProvider.select((state) => state.messages),
      (_, _) => _scheduleScroll(),
    );

    final ready =
        !state.busy &&
        state.models.contains(state.model) &&
        state.profile != null;
    final tunnel = state.profile?.mode == ConnectionMode.ssh;
    final modelTitle = state.model.isEmpty ? 'Ollama Chat' : state.model;
    final VoidCallback? chooseModel = !state.busy && state.models.isNotEmpty
        ? () => _chooseModel(state)
        : null;
    void openHistory() {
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

    final settings = PlatformIconButton(
      iosIcon: ios.CupertinoIcons.slider_horizontal_3,
      tooltip: 'Настройки чата',
      onPressed: state.loading || state.busy || state.startupError != null
          ? null
          : () => Navigator.of(context).push<void>(
              platformRoute((_) => const GenerationPage(forChat: true)),
            ),
      icon: const Icon(Icons.tune),
    );
    final newChat = PlatformIconButton(
      symbol: 'square.and.pencil',
      iosIcon: ios.CupertinoIcons.square_pencil,
      glass: true,
      tooltip: 'Новый чат',
      onPressed: state.loading || state.busy ? null : _newChat,
      icon: const Icon(Icons.edit_square),
    );

    final body = SafeArea(
      top: false,
      child: Column(
        children: [
          if (state.loadingModels)
            usesCupertino
                ? const PlatformSpinner(small: true)
                : const LinearProgressIndicator(minHeight: 2),
          if (state.connectionError case final error?)
            _StatusBar(
              message: error,
              action: 'Повторить',
              onPressed: state.busy ? null : state.refreshModels,
            ),
          if (state.replyError case final error?) _StatusBar(message: error),
          Expanded(
            child: state.loading
                ? const Center(child: PlatformSpinner())
                : state.messages.isEmpty
                ? _empty(state)
                : Stack(
                    children: [
                      NotificationListener<UserScrollNotification>(
                        onNotification: _onUserScroll,
                        child: ListView.builder(
                          controller: _scroll,
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
                          itemCount: state.messages.length,
                          itemBuilder: (context, index) {
                            final message = state.messages[index];
                            final last = index == state.messages.length - 1;
                            return Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 760,
                                ),
                                child: ChatMessageView(
                                  key: ValueKey(message.id),
                                  message: message,
                                  streaming: state.generating && last,
                                  onEdit:
                                      ready && message.role == MessageRole.user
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
                      if (!_follow)
                        Positioned(
                          bottom: 4,
                          right: 12,
                          child: PlatformIconButton(
                            tonal: true,
                            iosIcon: ios.CupertinoIcons.arrow_down_circle_fill,
                            tooltip: 'К последнему сообщению',
                            icon: const Icon(Icons.arrow_downward),
                            onPressed: _jumpToLatest,
                          ),
                        ),
                    ],
                  ),
          ),
          if (!state.loading && state.startupError == null)
            _buildComposer(state, ready),
        ],
      ),
    );

    if (usesCupertino) {
      return PlatformPage(
        leading: PlatformIconButton(
          symbol: 'sidebar.left',
          iosIcon: ios.CupertinoIcons.sidebar_left,
          glass: true,
          tooltip: 'История чатов',
          onPressed: openHistory,
          icon: const Icon(Icons.menu),
        ),
        title: state.models.isEmpty
            ? Text(modelTitle, maxLines: 1, overflow: TextOverflow.ellipsis)
            : ios.CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: chooseModel,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        modelTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Icon(ios.CupertinoIcons.chevron_down, size: 12),
                  ],
                ),
              ),
        actions: [
          if (tunnel) _TunnelButton(state: state),
          settings,
          newChat,
        ],
        body: body,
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
      child: SingleChildScrollView(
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
                    ? 'Список моделей загружается с вашего сервера.'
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

  Widget _buildComposer(ChatController state, bool ready) {
    final theme = Theme.of(context);
    final photo = _photo;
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
                            width: 52,
                            height: 52,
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
                        maxLines: 5,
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

class _TunnelButton extends StatelessWidget {
  const _TunnelButton({required this.state});

  final ChatController state;

  @override
  Widget build(BuildContext context) {
    final label = switch (state.tunnelStatus) {
      TunnelStatus.disconnected => 'SSH отключён',
      TunnelStatus.connecting => 'Подключение по SSH',
      TunnelStatus.connected => 'SSH подключён',
      TunnelStatus.error => state.tunnelError ?? 'Ошибка SSH',
    };
    final colors = Theme.of(context).colorScheme;
    return PlatformIconButton(
      iosIcon: switch (state.tunnelStatus) {
        TunnelStatus.connected => ios.CupertinoIcons.lock_shield_fill,
        TunnelStatus.error => ios.CupertinoIcons.exclamationmark_triangle,
        _ => ios.CupertinoIcons.lock_shield,
      },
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
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.errorContainer,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 5, 8, 5),
      child: Row(
        children: [
          Expanded(
            child: Text(
              message,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onErrorContainer,
              ),
            ),
          ),
          if (action case final label?)
            PlatformButton(onPressed: onPressed, child: Text(label)),
        ],
      ),
    ),
  );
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
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: FractionallySizedBox(
        heightFactor: 0.62,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: PlatformSearchField(
                onChanged: (value) => setState(() => _query = value),
                placeholder: 'Найти модель',
              ),
            ),
            Expanded(
              child: filtered.isEmpty
                  ? const Center(child: Text('Модели не найдены'))
                  : ListView.builder(
                      itemCount: filtered.length,
                      itemBuilder: (context, index) {
                        final model = filtered[index];
                        return PlatformRow(
                          title: Text(model),
                          selected: model == widget.selected,
                          trailing: !usesCupertino && model == widget.selected
                              ? const Icon(Icons.check)
                              : null,
                          onTap: () => Navigator.pop(context, model),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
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
