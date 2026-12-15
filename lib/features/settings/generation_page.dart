import 'package:cupertino_ui/cupertino_ui.dart' as ios;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
import '../../core/theme/platform_button.dart';
import '../../core/theme/platform_widgets.dart';
import '../chat/chat_controller.dart';

class GenerationPage extends ConsumerStatefulWidget {
  const GenerationPage({super.key, required this.forChat});

  final bool forChat;

  @override
  ConsumerState<GenerationPage> createState() => _GenerationPageState();
}

class _GenerationPageState extends ConsumerState<GenerationPage> {
  late final TextEditingController _prompt;
  late final TextEditingController _temperature;
  late final TextEditingController _topP;
  late final TextEditingController _repeat;
  late final TextEditingController _context;
  late final TextEditingController _output;
  late bool _inheritPrompt;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final state = ref.read(chatProvider);
    final options = widget.forChat
        ? state.chat?.settings ?? const GenerationSettings()
        : state.defaults;
    _inheritPrompt = widget.forChat && options.prompt == null;
    _prompt = TextEditingController(text: options.prompt ?? '');
    _temperature = _controller(options.temperature);
    _topP = _controller(options.topP);
    _repeat = _controller(options.repeatPenalty);
    _context = _controller(options.context);
    _output = _controller(options.maxOutput);
  }

  TextEditingController _controller(num? value) =>
      TextEditingController(text: value?.toString() ?? '');

  @override
  void dispose() {
    for (final controller in [
      _prompt,
      _temperature,
      _topP,
      _repeat,
      _context,
      _output,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  double? _decimal(TextEditingController field, String label) {
    final text = field.text.trim();
    if (text.isEmpty) return null;
    return double.tryParse(text.replaceAll(',', '.')) ??
        (throw FormatException('$label: введите число.'));
  }

  int? _integer(TextEditingController field, String label) {
    final text = field.text.trim();
    if (text.isEmpty) return null;
    return int.tryParse(text) ??
        (throw FormatException('$label: введите целое число.'));
  }

  Future<void> _save({bool reset = false}) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final options = reset
          ? const GenerationSettings()
          : GenerationSettings(
              prompt: _inheritPrompt ? null : _prompt.text,
              temperature: _decimal(_temperature, 'Temperature'),
              topP: _decimal(_topP, 'Top P'),
              repeatPenalty: _decimal(_repeat, 'Штраф за повторы'),
              context: _integer(_context, 'Размер контекста'),
              maxOutput: _integer(_output, 'Длина ответа'),
            );
      options.validate();
      final state = ref.read(chatProvider);
      if (widget.forChat) {
        await state.saveChatSettings(options);
      } else {
        await state.saveDefaults(options);
      }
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

  Future<void> _choosePreset(List<PromptPreset> presets) async {
    final selected = await showPlatformSheet<PromptPreset>(
      context: context,
      builder: (context) => ListView(
        shrinkWrap: true,
        children: [
          for (final preset in presets)
            PlatformRow(
              title: Text(preset.name),
              subtitle: Text(
                preset.prompt,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () => Navigator.pop(context, preset),
            ),
        ],
      ),
    );
    if (selected == null || !mounted) return;
    setState(() {
      _inheritPrompt = false;
      _prompt.text = selected.prompt;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(chatProvider);
    final defaults = widget.forChat
        ? state.defaults
        : const GenerationSettings();
    return PlatformPage(
      grouped: true,
      title: Text(widget.forChat ? 'Настройки чата' : 'Параметры генерации'),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (widget.forChat && usesCupertino)
              PlatformRow(
                title: const Text('Глобальный системный промпт'),
                trailing: ios.CupertinoSwitch(
                  value: _inheritPrompt,
                  onChanged: _saving
                      ? null
                      : (value) => setState(() => _inheritPrompt = value),
                ),
              )
            else if (widget.forChat)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Глобальный системный промпт'),
                value: _inheritPrompt,
                onChanged: _saving
                    ? null
                    : (value) => setState(() => _inheritPrompt = value),
              ),
            PlatformField(
              controller: _prompt,
              enabled: !_saving && !_inheritPrompt,
              minLines: 4,
              maxLines: 12,
              decoration: InputDecoration(
                labelText: 'Системный промпт',
                hintText: _inheritPrompt ? defaults.prompt : null,
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                if (state.presets.isNotEmpty)
                  PlatformButton(
                    onPressed: _saving
                        ? null
                        : () => _choosePreset(state.presets),
                    icon: const Icon(Icons.bookmarks_outlined),
                    child: const Text('Выбрать пресет'),
                  ),
                PlatformButton(
                  onPressed: _saving
                      ? null
                      : () => Navigator.of(
                          context,
                        ).push<void>(platformRoute((_) => const PresetsPage())),
                  child: const Text('Библиотека промптов'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _number(_temperature, 'Temperature', defaults.temperature),
            _number(_topP, 'Top P', defaults.topP),
            _number(_repeat, 'Штраф за повторы', defaults.repeatPenalty),
            _number(
              _context,
              'Размер контекста (num_ctx)',
              defaults.context,
              integer: true,
            ),
            Wrap(
              spacing: 8,
              children: [
                for (final size in [8192, 16384, 32768])
                  usesCupertino
                      ? ios.CupertinoButton(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          onPressed: _saving
                              ? null
                              : () => _context.text = '$size',
                          child: Text('$size'),
                        )
                      : ActionChip(
                          label: Text('$size'),
                          onPressed: _saving
                              ? null
                              : () => _context.text = '$size',
                        ),
              ],
            ),
            const SizedBox(height: 8),
            _number(
              _output,
              'Длина ответа (токены)',
              defaults.maxOutput,
              integer: true,
            ),
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            PlatformButton(
              primary: true,
              onPressed: _saving ? null : _save,
              child: const Text('Сохранить'),
            ),
            if (widget.forChat)
              PlatformButton(
                onPressed: _saving ? null : () => _save(reset: true),
                child: const Text('Сбросить к глобальным'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _number(
    TextEditingController controller,
    String label,
    num? inherited, {
    bool integer = false,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: PlatformField(
      controller: controller,
      enabled: !_saving,
      keyboardType: TextInputType.numberWithOptions(decimal: !integer),
      decoration: InputDecoration(
        labelText: label,
        hintText: inherited?.toString() ?? 'По умолчанию',
      ),
    ),
  );
}

class PresetsPage extends ConsumerWidget {
  const PresetsPage({super.key});

  Future<void> _edit(
    BuildContext context,
    ChatController state, [
    PromptPreset? preset,
  ]) => Navigator.of(
    context,
  ).push<void>(platformRoute((_) => _PresetEditor(state, preset)));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(chatProvider);
    return PlatformPage(
      grouped: true,
      title: const Text('Библиотека промптов'),
      actions: [
        PlatformIconButton(
          iosIcon: ios.CupertinoIcons.plus,
          tooltip: 'Добавить пресет',
          onPressed: () => _edit(context, state),
          icon: const Icon(Icons.add),
        ),
      ],
      body: SafeArea(
        child: state.presets.isEmpty
            ? Center(
                child: PlatformButton(
                  primary: true,
                  onPressed: () => _edit(context, state),
                  icon: const Icon(Icons.add),
                  child: const Text('Создать пресет'),
                ),
              )
            : ListView(
                children: [
                  for (final preset in state.presets)
                    PlatformRow(
                      title: Text(preset.name),
                      subtitle: Text(
                        preset.prompt,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () => _edit(context, state, preset),
                      trailing: PlatformIconButton(
                        iosIcon: ios.CupertinoIcons.trash,
                        tooltip: 'Удалить пресет',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          final confirmed = await showPlatformDialog<bool>(
                            context: context,
                            builder: (context) => PlatformDialog(
                              title: const Text('Удалить пресет?'),
                              content: Text(preset.name),
                              actions: [
                                PlatformDialogAction(
                                  onPressed: () =>
                                      Navigator.pop(context, false),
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
                          if (confirmed == true) {
                            try {
                              await state.deletePreset(preset.id);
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
                          }
                        },
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

class _PresetEditor extends StatefulWidget {
  const _PresetEditor(this.controller, this.preset);

  final ChatController controller;
  final PromptPreset? preset;

  @override
  State<_PresetEditor> createState() => _PresetEditorState();
}

class _PresetEditorState extends State<_PresetEditor> {
  late final _name = TextEditingController(text: widget.preset?.name);
  late final _prompt = TextEditingController(text: widget.preset?.prompt);
  final _form = GlobalKey<FormState>();
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _prompt.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await widget.controller.savePreset(
        PromptPreset(
          widget.preset?.id ?? widget.controller.newId(),
          _name.text.trim(),
          _prompt.text,
        ),
      );
      if (mounted) Navigator.pop(context);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ChatController.errorMessage(error))),
      );
    }
  }

  @override
  Widget build(BuildContext context) => PlatformPage(
    grouped: true,
    title: Text(widget.preset == null ? 'Новый пресет' : 'Изменить пресет'),
    body: SafeArea(
      child: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            PlatformField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Название'),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Введите название'
                  : null,
            ),
            const SizedBox(height: 12),
            PlatformField(
              controller: _prompt,
              minLines: 5,
              maxLines: 14,
              decoration: const InputDecoration(
                labelText: 'Системный промпт',
                alignLabelWithHint: true,
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Введите промпт'
                  : null,
            ),
            const SizedBox(height: 20),
            PlatformButton(
              primary: true,
              onPressed: _saving ? null : _save,
              child: const Text('Сохранить'),
            ),
          ],
        ),
      ),
    ),
  );
}
