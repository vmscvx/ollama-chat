import 'package:cupertino_ui/cupertino_ui.dart' as ios;
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

bool get usesCupertino => defaultTargetPlatform == TargetPlatform.iOS;

Route<T> platformRoute<T>(WidgetBuilder builder) => usesCupertino
    ? ios.CupertinoPageRoute<T>(builder: builder)
    : MaterialPageRoute<T>(builder: builder);

class PlatformPage extends StatelessWidget {
  const PlatformPage({
    super.key,
    required this.title,
    required this.body,
    this.actions = const [],
    this.grouped = false,
  });

  final Widget title;
  final Widget body;
  final List<Widget> actions;
  final bool grouped;

  @override
  Widget build(BuildContext context) {
    if (!usesCupertino) {
      return Scaffold(
        appBar: AppBar(title: title, actions: actions),
        body: body,
      );
    }
    final background = grouped
        ? ios.CupertinoColors.systemGroupedBackground.resolveFrom(context)
        : ios.CupertinoColors.systemBackground.resolveFrom(context);
    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: ios.CupertinoPageScaffold(
        backgroundColor: background,
        navigationBar: ios.CupertinoNavigationBar(
          backgroundColor: background,
          middle: title,
          trailing: actions.isEmpty
              ? null
              : Row(mainAxisSize: MainAxisSize.min, children: actions),
        ),
        child: body,
      ),
    );
  }
}

class IosListPage extends StatelessWidget {
  const IosListPage({
    super.key,
    required this.title,
    required this.slivers,
    this.trailing,
    this.grouped = true,
  });

  final String title;
  final List<Widget> slivers;
  final Widget? trailing;
  final bool grouped;

  @override
  Widget build(BuildContext context) {
    final background =
        (grouped
                ? ios.CupertinoColors.systemGroupedBackground
                : ios.CupertinoColors.systemBackground)
            .resolveFrom(context);
    return Scaffold(
      backgroundColor: background,
      body: SafeArea(
        top: false,
        child: CustomScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            ios.CupertinoSliverNavigationBar(
              largeTitle: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              backgroundColor: background,
              border: null,
              trailing: trailing,
            ),
            ...slivers,
          ],
        ),
      ),
    );
  }
}

Future<T?> showPlatformDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) => usesCupertino
    ? ios.showCupertinoDialog<T>(context: context, builder: builder)
    : showDialog<T>(context: context, builder: builder);

class PlatformDialog extends StatelessWidget {
  const PlatformDialog({
    super.key,
    required this.title,
    required this.content,
    required this.actions,
  });

  final Widget title;
  final Widget content;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => usesCupertino
      ? ios.CupertinoAlertDialog(
          title: title,
          content: content,
          actions: actions,
        )
      : AlertDialog(title: title, content: content, actions: actions);
}

class PlatformDialogAction extends StatelessWidget {
  const PlatformDialogAction({
    super.key,
    required this.onPressed,
    required this.child,
    this.primary = false,
    this.destructive = false,
  });

  final VoidCallback onPressed;
  final Widget child;
  final bool primary;
  final bool destructive;

  @override
  Widget build(BuildContext context) => usesCupertino
      ? ios.CupertinoDialogAction(
          onPressed: onPressed,
          isDefaultAction: primary,
          isDestructiveAction: destructive,
          child: child,
        )
      : primary || destructive
      ? FilledButton(onPressed: onPressed, child: child)
      : TextButton(onPressed: onPressed, child: child);
}

Future<T?> showPlatformSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
}) {
  if (!usesCupertino) {
    return showModalBottomSheet<T>(
      context: context,
      useSafeArea: true,
      isScrollControlled: isScrollControlled,
      builder: builder,
    );
  }
  return ios.showCupertinoModalPopup<T>(
    context: context,
    semanticsDismissible: true,
    builder: (context) => ios.CupertinoPopupSurface(
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .85,
          ),
          child: builder(context),
        ),
      ),
    ),
  );
}

Future<T?> showIosChoices<T>(
  BuildContext context,
  Map<T, String> options, {
  Set<T> destructive = const {},
}) => ios.showCupertinoModalPopup<T>(
  context: context,
  semanticsDismissible: true,
  builder: (context) => ios.CupertinoActionSheet(
    actions: [
      for (final entry in options.entries)
        ios.CupertinoActionSheetAction(
          isDestructiveAction: destructive.contains(entry.key),
          onPressed: () => Navigator.pop(context, entry.key),
          child: Text(entry.value),
        ),
    ],
    cancelButton: ios.CupertinoActionSheetAction(
      onPressed: () => Navigator.pop(context),
      child: const Text('Отмена'),
    ),
  ),
);

class PlatformActionMenu extends StatelessWidget {
  const PlatformActionMenu({
    super.key,
    required this.tooltip,
    required this.enabled,
    required this.options,
    required this.onSelected,
  });

  final String tooltip;
  final bool enabled;
  final Map<String, String> options;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    if (!usesCupertino) {
      return PopupMenuButton<String>(
        enabled: enabled,
        tooltip: tooltip,
        onSelected: onSelected,
        itemBuilder: (_) => [
          for (final item in options.entries)
            PopupMenuItem(value: item.key, child: Text(item.value)),
        ],
      );
    }
    return ios.CupertinoButton(
      padding: EdgeInsets.zero,
      onPressed: enabled
          ? () async {
              final value = await showIosChoices(
                context,
                options,
                destructive: const {'delete'},
              );
              if (context.mounted && value != null) onSelected(value);
            }
          : null,
      child: Semantics(
        label: tooltip,
        child: const Icon(ios.CupertinoIcons.ellipsis),
      ),
    );
  }
}

class PlatformRow extends StatelessWidget {
  const PlatformRow({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.selected = false,
    this.enabled = true,
    this.dense = false,
  });

  final Widget title;
  final Widget? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool selected;
  final bool enabled;
  final bool dense;

  @override
  Widget build(BuildContext context) => usesCupertino
      ? ios.CupertinoListTile(
          title: title,
          subtitle: subtitle,
          leading: leading,
          leadingSize: 24,
          trailing:
              trailing ??
              (selected
                  ? const Icon(ios.CupertinoIcons.check_mark, size: 18)
                  : onTap != null
                  ? const ios.CupertinoListTileChevron()
                  : null),
          onTap: enabled ? onTap : null,
        )
      : ListTile(
          title: title,
          subtitle: subtitle,
          leading: leading,
          trailing: trailing,
          onTap: onTap,
          selected: selected,
          enabled: enabled,
          dense: dense,
        );
}

class PlatformField extends StatelessWidget {
  const PlatformField({
    super.key,
    this.controller,
    this.decoration = const InputDecoration(),
    this.validator,
    this.enabled = true,
    this.autofocus = false,
    this.minLines,
    this.maxLines = 1,
    this.maxLength,
    this.keyboardType,
    this.obscureText = false,
    this.autocorrect = true,
    this.enableSuggestions = true,
    this.textCapitalization = TextCapitalization.none,
    this.onChanged,
    this.onSubmitted,
  });

  final TextEditingController? controller;
  final InputDecoration decoration;
  final FormFieldValidator<String>? validator;
  final bool enabled, autofocus, obscureText, autocorrect, enableSuggestions;
  final int? minLines, maxLines, maxLength;
  final TextInputType? keyboardType;
  final TextCapitalization textCapitalization;
  final ValueChanged<String>? onChanged, onSubmitted;

  @override
  Widget build(BuildContext context) {
    if (!usesCupertino && validator != null) {
      return TextFormField(
        controller: controller,
        decoration: decoration,
        validator: validator,
        enabled: enabled,
        minLines: minLines,
        maxLines: maxLines,
        keyboardType: keyboardType,
        obscureText: obscureText,
        autocorrect: autocorrect,
        enableSuggestions: enableSuggestions,
      );
    }
    if (!usesCupertino) {
      return TextField(
        controller: controller,
        decoration: decoration,
        enabled: enabled,
        autofocus: autofocus,
        minLines: minLines,
        maxLines: maxLines,
        maxLength: maxLength,
        keyboardType: keyboardType,
        obscureText: obscureText,
        autocorrect: autocorrect,
        enableSuggestions: enableSuggestions,
        textCapitalization: textCapitalization,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
      );
    }
    Widget field(String? errorText) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (decoration.labelText case final String label)
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 5),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                color: ios.CupertinoColors.secondaryLabel.resolveFrom(context),
              ),
            ),
          ),
        ios.CupertinoTextField(
          controller: controller,
          enabled: enabled,
          autofocus: autofocus,
          minLines: minLines,
          maxLines: maxLines,
          maxLength: maxLength,
          keyboardType: keyboardType,
          obscureText: obscureText,
          autocorrect: autocorrect,
          enableSuggestions: enableSuggestions,
          textCapitalization: textCapitalization,
          onChanged: onChanged,
          onSubmitted: onSubmitted,
          placeholder: decoration.hintText,
          padding: decoration.contentPadding ?? const EdgeInsets.all(12),
          decoration: decoration.filled == false
              ? null
              : BoxDecoration(
                  color: ios.CupertinoColors.secondarySystemGroupedBackground
                      .resolveFrom(context),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: ios.CupertinoColors.separator.resolveFrom(context),
                    width: .5,
                  ),
                ),
        ),
        if (errorText != null)
          Text(
            errorText,
            style: TextStyle(
              color: ios.CupertinoColors.systemRed.resolveFrom(context),
              fontSize: 13,
            ),
          ),
      ],
    );
    if (validator == null) return field(null);
    return FormField<String>(
      validator: (_) => validator!(controller?.text),
      builder: (state) => field(state.errorText),
    );
  }
}

class PlatformButton extends StatelessWidget {
  const PlatformButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.primary = false,
    this.icon,
    this.outlined = false,
  });

  final VoidCallback? onPressed;
  final Widget child;
  final Widget? icon;
  final bool primary;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    if (usesCupertino) {
      return primary
          ? ios.CupertinoButton.filled(onPressed: onPressed, child: child)
          : ios.CupertinoButton(onPressed: onPressed, child: child);
    }
    if (icon case final Widget icon) {
      if (outlined) {
        return OutlinedButton.icon(
          onPressed: onPressed,
          icon: icon,
          label: child,
        );
      }
      return primary
          ? FilledButton.tonalIcon(
              onPressed: onPressed,
              icon: icon,
              label: child,
            )
          : TextButton.icon(onPressed: onPressed, icon: icon, label: child);
    }
    return primary
        ? FilledButton(onPressed: onPressed, child: child)
        : TextButton(onPressed: onPressed, child: child);
  }
}

class PlatformSearchField extends StatelessWidget {
  const PlatformSearchField({
    super.key,
    this.controller,
    required this.placeholder,
    required this.onChanged,
  });

  final TextEditingController? controller;
  final String placeholder;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => usesCupertino
      ? ios.CupertinoSearchTextField(
          controller: controller,
          placeholder: placeholder,
          onChanged: onChanged,
        )
      : TextField(
          controller: controller,
          onChanged: onChanged,
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: placeholder,
          ),
        );
}

class PlatformSpinner extends StatelessWidget {
  const PlatformSpinner({super.key, this.small = false});

  final bool small;

  @override
  Widget build(BuildContext context) => usesCupertino
      ? ios.CupertinoActivityIndicator(radius: small ? 8 : 10)
      : CircularProgressIndicator(strokeWidth: small ? 2 : 4);
}
