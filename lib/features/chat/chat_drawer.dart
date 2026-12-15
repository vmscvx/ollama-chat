import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' as ios;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
import '../../core/theme/platform_button.dart';
import '../../core/theme/platform_widgets.dart';
import 'chat_controller.dart';

class ChatDrawer extends ConsumerStatefulWidget {
  const ChatDrawer({
    super.key,
    required this.onNew,
    required this.onOpen,
    required this.onSettings,
  });

  final Future<void> Function() onNew;
  final Future<void> Function(ChatSummary) onOpen;
  final VoidCallback onSettings;

  @override
  ConsumerState<ChatDrawer> createState() => _ChatDrawerState();
}

class _ChatDrawerState extends ConsumerState<ChatDrawer> {
  final _query = TextEditingController();
  Timer? _debounce;
  late Future<List<ChatSummary>> _history;

  @override
  void initState() {
    super.initState();
    _history = ref.read(chatProvider).database.chats();
  }

  void _reload() => setState(() {
    _history = ref.read(chatProvider).database.chats(_query.text);
  });

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  String _group(DateTime time) {
    final today = DateTime.now();
    final days = DateTime.utc(
      today.year,
      today.month,
      today.day,
    ).difference(DateTime.utc(time.year, time.month, time.day)).inDays;
    if (days <= 0) return 'Сегодня';
    if (days == 1) return 'Вчера';
    if (days < 7) return 'За 7 дней';
    return 'Ранее';
  }

  Future<void> _rename(ChatSummary chat) async {
    final title = await showPlatformDialog<String>(
      context: context,
      builder: (context) => _RenameDialog(chat.title),
    );
    if (!mounted || title == null) return;
    await ref.read(chatProvider).renameChat(chat, title);
    if (mounted) _reload();
  }

  Future<void> _delete(ChatSummary chat) async {
    final confirmed = await showPlatformDialog<bool>(
      context: context,
      builder: (context) => PlatformDialog(
        title: const Text('Удалить чат?'),
        content: Text(chat.title),
        actions: [
          PlatformDialogAction(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          PlatformDialogAction(
            primary: true,
            destructive: true,
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await ref.read(chatProvider).deleteChat(chat.id);
    if (mounted) _reload();
  }

  void _newChat() {
    Navigator.pop(context);
    unawaited(widget.onNew());
  }

  void _settings() {
    if (!usesCupertino) Navigator.pop(context);
    widget.onSettings();
  }

  Widget _search() => PlatformSearchField(
    controller: _query,
    onChanged: (_) {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 220), _reload);
    },
    placeholder: 'Поиск по истории',
  );

  Widget _entry(
    List<ChatSummary> chats,
    int index,
    bool busy,
    String? selectedId,
    String? title,
  ) {
    final chat = chats[index];
    final group = _group(chat.updatedAt);
    final newGroup = index == 0 || _group(chats[index - 1].updatedAt) != group;
    final selected = chat.id == selectedId;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (newGroup)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
            child: Semantics(
              header: usesCupertino,
              child: Text(
                group,
                style: usesCupertino
                    ? ios.CupertinoTheme.of(
                        context,
                      ).textTheme.textStyle.copyWith(
                        fontSize: 13,
                        color: ios.CupertinoColors.secondaryLabel.resolveFrom(
                          context,
                        ),
                      )
                    : Theme.of(context).textTheme.labelMedium,
              ),
            ),
          )
        else if (usesCupertino)
          const Divider(height: 1, indent: 16, endIndent: 16),
        PlatformRow(
          selected: selected,
          dense: true,
          title: Text(
            selected ? title ?? chat.title : chat.title,
            maxLines: usesCupertino ? 2 : 1,
            overflow: TextOverflow.ellipsis,
            style: usesCupertino && selected
                ? const TextStyle(fontWeight: FontWeight.w600)
                : null,
          ),
          onTap: busy
              ? null
              : () {
                  Navigator.pop(context);
                  unawaited(widget.onOpen(chat));
                },
          trailing: PlatformActionMenu(
            enabled: !busy,
            tooltip: 'Действия с чатом',
            onSelected: (action) async {
              try {
                if (action == 'rename') {
                  await _rename(chat);
                } else {
                  await _delete(chat);
                }
              } on Object catch (error) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(ChatController.errorMessage(error))),
                  );
                }
              }
            },
            options: const {'rename': 'Переименовать', 'delete': 'Удалить'},
          ),
        ),
      ],
    );
  }

  Widget? _historyState(AsyncSnapshot<List<ChatSummary>> snapshot) {
    final String text;
    if (snapshot.hasError) {
      text = 'Не удалось загрузить историю.';
    } else if (snapshot.data == null) {
      return const Center(child: PlatformSpinner());
    } else if (snapshot.data!.isEmpty) {
      text = _query.text.trim().isEmpty
          ? 'Чатов пока нет'
          : 'Ничего не найдено';
    } else {
      return null;
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: usesCupertino
              ? TextStyle(
                  color: ios.CupertinoColors.secondaryLabel.resolveFrom(
                    context,
                  ),
                )
              : null,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final (busy, selectedId, title) = ref.watch(
      chatProvider.select(
        (state) => (state.busy, state.chat?.id, state.chat?.title),
      ),
    );
    ref.listen(
      chatProvider.select((state) => (state.busy, state.chat?.title)),
      (_, next) {
        if (!next.$1) _reload();
      },
    );

    if (usesCupertino) {
      return FutureBuilder<List<ChatSummary>>(
        future: _history,
        builder: (context, snapshot) {
          final status = _historyState(snapshot);
          final chats = snapshot.data ?? const <ChatSummary>[];
          return IosListPage(
            title: 'История',
            grouped: false,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PlatformIconButton(
                  icon: const Icon(ios.CupertinoIcons.settings),
                  tooltip: 'Настройки',
                  onPressed: busy ? null : _settings,
                ),
                PlatformIconButton(
                  icon: const Icon(ios.CupertinoIcons.square_pencil),
                  tooltip: 'Новый чат',
                  onPressed: busy ? null : _newChat,
                ),
              ],
            ),
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: _search(),
                ),
              ),
              if (status != null)
                SliverFillRemaining(hasScrollBody: false, child: status)
              else
                SliverList.builder(
                  itemCount: chats.length,
                  itemBuilder: (_, index) =>
                      _entry(chats, index, busy, selectedId, title),
                ),
            ],
          );
        },
      );
    }

    return Drawer(
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  PlatformButton(
                    primary: true,
                    onPressed: busy ? null : _newChat,
                    icon: const Icon(Icons.add),
                    child: const Text('Новый чат'),
                  ),
                  const SizedBox(height: 12),
                  _search(),
                ],
              ),
            ),
            Expanded(
              child: FutureBuilder<List<ChatSummary>>(
                future: _history,
                builder: (context, snapshot) {
                  final status = _historyState(snapshot);
                  if (status != null) return status;
                  final chats = snapshot.data!;
                  return ListView.builder(
                    itemCount: chats.length,
                    itemBuilder: (_, index) =>
                        _entry(chats, index, busy, selectedId, title),
                  );
                },
              ),
            ),
            const Divider(height: 1),
            PlatformRow(
              enabled: !busy,
              leading: const Icon(Icons.settings_outlined),
              title: const Text('Настройки'),
              onTap: busy ? null : _settings,
            ),
          ],
        ),
      ),
    );
  }
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog(this.title);

  final String title;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _input = TextEditingController(text: widget.title);

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _input.text.trim();
    if (text.isNotEmpty) Navigator.pop(context, text);
  }

  @override
  Widget build(BuildContext context) => PlatformDialog(
    title: const Text('Переименовать чат'),
    content: PlatformField(
      controller: _input,
      autofocus: true,
      maxLength: 100,
      onSubmitted: (_) => _submit(),
    ),
    actions: [
      PlatformDialogAction(
        onPressed: () => Navigator.pop(context),
        child: const Text('Отмена'),
      ),
      PlatformDialogAction(
        primary: true,
        onPressed: _submit,
        child: const Text('Сохранить'),
      ),
    ],
  );
}
