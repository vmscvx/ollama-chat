import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' as ios;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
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
    final body = SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PlatformButton(
                  primary: true,
                  onPressed: busy
                      ? null
                      : () {
                          Navigator.pop(context);
                          unawaited(widget.onNew());
                        },
                  icon: const Icon(Icons.add),
                  child: const Text('Новый чат'),
                ),
                const SizedBox(height: 12),
                PlatformSearchField(
                  controller: _query,
                  onChanged: (_) {
                    _debounce?.cancel();
                    _debounce = Timer(
                      const Duration(milliseconds: 220),
                      _reload,
                    );
                  },
                  placeholder: 'Поиск по истории',
                ),
              ],
            ),
          ),
          Expanded(
            child: FutureBuilder<List<ChatSummary>>(
              future: _history,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const Center(
                    child: Text('Не удалось загрузить историю.'),
                  );
                }
                final chats = snapshot.data;
                if (chats == null) {
                  return const Center(child: PlatformSpinner());
                }
                if (chats.isEmpty) {
                  return Center(
                    child: Text(
                      _query.text.trim().isEmpty
                          ? 'Чатов пока нет'
                          : 'Ничего не найдено',
                    ),
                  );
                }
                return ListView.builder(
                  itemCount: chats.length,
                  itemBuilder: (context, index) {
                    final chat = chats[index];
                    final group = _group(chat.updatedAt);
                    final newGroup =
                        index == 0 ||
                        _group(chats[index - 1].updatedAt) != group;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (newGroup)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                            child: Text(
                              group,
                              style: Theme.of(context).textTheme.labelMedium,
                            ),
                          ),
                        PlatformRow(
                          selected: selectedId == chat.id,
                          dense: true,
                          title: Text(
                            selectedId == chat.id
                                ? title ?? chat.title
                                : chat.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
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
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        ChatController.errorMessage(error),
                                      ),
                                    ),
                                  );
                                }
                              }
                            },
                            options: const {
                              'rename': 'Переименовать',
                              'delete': 'Удалить',
                            },
                          ),
                        ),
                      ],
                    );
                  },
                );
              },
            ),
          ),
          const Divider(height: 1),
          PlatformRow(
            enabled: !busy,
            leading: Icon(
              usesCupertino
                  ? ios.CupertinoIcons.settings
                  : Icons.settings_outlined,
            ),
            title: const Text('Настройки'),
            onTap: busy
                ? null
                : () {
                    Navigator.pop(context);
                    widget.onSettings();
                  },
          ),
        ],
      ),
    );
    return usesCupertino
        ? PlatformPage(title: const Text('История'), body: body)
        : Drawer(child: body);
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
