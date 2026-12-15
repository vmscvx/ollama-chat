import 'package:cupertino_ui/cupertino_ui.dart' as ios;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_highlight/flutter_highlight.dart';
import 'package:flutter_highlight/themes/github.dart';
import 'package:flutter_highlight/themes/atom-one-dark.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import '../../core/models.dart';
import '../../core/theme/platform_button.dart';
import '../../core/theme/platform_widgets.dart';
import 'agent_details.dart';

Future<void> copyText(BuildContext context, String text) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Скопировано')));
  }
}

class ChatMessageView extends StatelessWidget {
  const ChatMessageView({
    super.key,
    required this.message,
    required this.streaming,
    this.onEdit,
    this.onRegenerate,
  });

  final ChatMessage message;
  final bool streaming;
  final VoidCallback? onEdit;
  final VoidCallback? onRegenerate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final user = message.role == MessageRole.user;
    final photo = message.photo;
    final metadataColor = usesCupertino
        ? ios.CupertinoColors.secondaryLabel.resolveFrom(context)
        : colors.primary;

    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: LayoutBuilder(
        builder: (context, constraints) => Align(
          alignment: user ? Alignment.centerRight : Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: user
                  ? constraints.maxWidth * 0.88
                  : constraints.maxWidth,
            ),
            child: Column(
              crossAxisAlignment: user
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
              children: [
                if (!user && message.model.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      displayModelName(message.model),
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: metadataColor,
                      ),
                    ),
                  ),
                if (user)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 15,
                        vertical: 12,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (photo != null) ...[
                            ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: Image.memory(
                                photo.bytes,
                                semanticLabel: usesCupertino
                                    ? 'Фото в сообщении'
                                    : null,
                                fit: BoxFit.contain,
                                height: 200,
                                errorBuilder: (context, error, stack) =>
                                    const Text('Фото недоступно'),
                              ),
                            ),
                            if (message.text.isNotEmpty)
                              const SizedBox(height: 10),
                          ],
                          if (message.text.isNotEmpty)
                            SelectableText(
                              message.text,
                              style: theme.textTheme.bodyLarge?.copyWith(
                                height: 1.4,
                              ),
                            ),
                        ],
                      ),
                    ),
                  )
                else ...[
                  if (message.thinking.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: usesCupertino
                            ? ios.CupertinoExpansionTile(
                                title: const Text('Ход мыслей'),
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    0,
                                    16,
                                    14,
                                  ),
                                  child: SelectableText(message.thinking),
                                ),
                              )
                            : ExpansionTile(
                                shape: const Border(),
                                collapsedShape: const Border(),
                                dense: true,
                                leading: const Icon(
                                  Icons.psychology_outlined,
                                  size: 20,
                                ),
                                title: const Text('Ход мыслей'),
                                expandedAlignment: Alignment.centerLeft,
                                childrenPadding: const EdgeInsets.fromLTRB(
                                  16,
                                  0,
                                  16,
                                  14,
                                ),
                                children: [SelectableText(message.thinking)],
                              ),
                      ),
                    ),
                  if (message.text.isNotEmpty)
                    _ResponseMarkdown(
                      text: message.text,
                      sourceUrls: {
                        for (final step in message.agentSteps)
                          for (final source in step.sources)
                            source.url.removeFragment(),
                      },
                    ),
                  if (message.agentSteps.isNotEmpty)
                    AgentDetails(message.agentSteps),
                  if (streaming &&
                      message.text.isEmpty &&
                      message.thinking.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: SizedBox.square(
                        dimension: 18,
                        child: PlatformSpinner(small: true),
                      ),
                    ),
                  if (message.interrupted)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        'Генерация прервана',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
                if (!streaming &&
                    (message.text.isNotEmpty ||
                        onRegenerate != null ||
                        onEdit != null))
                  Wrap(
                    children: [
                      if (message.text.isNotEmpty)
                        PlatformIconButton(
                          iosIcon: ios.CupertinoIcons.doc_on_doc,
                          iosColor: metadataColor,
                          tooltip: 'Копировать сообщение',
                          icon: const Icon(Icons.content_copy, size: 17),
                          onPressed: () => copyText(context, message.text),
                        ),
                      if (onEdit != null)
                        PlatformIconButton(
                          iosIcon: ios.CupertinoIcons.pencil,
                          iosColor: metadataColor,
                          tooltip: 'Редактировать',
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          onPressed: onEdit,
                        ),
                      if (onRegenerate != null)
                        PlatformIconButton(
                          iosIcon: ios.CupertinoIcons.arrow_clockwise,
                          iosColor: metadataColor,
                          tooltip: 'Повторить генерацию',
                          icon: const Icon(Icons.refresh, size: 20),
                          onPressed: onRegenerate,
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

class _ResponseMarkdown extends StatelessWidget {
  const _ResponseMarkdown({required this.text, required this.sourceUrls});

  final String text;
  final Set<Uri> sourceUrls;

  @override
  Widget build(BuildContext context) =>
      // flutter_markdown_plus still consumes the SDK Material theme and localizations.
      // ignore: deprecated_member_use
      MaterialUiCompatibilityBridge(
        child: MarkdownBody(
          data: text,
          selectable: true,
          extensionSet: md.ExtensionSet.gitHubFlavored,
          onTapLink: (text, href, title) {
            final url = Uri.tryParse(href ?? '');
            if (url != null && sourceUrls.contains(url.removeFragment())) {
              openAgentSource(context, url);
            }
          },
          builders: {'pre': _CodeBlockBuilder()},
          // Render alt text locally without loading arbitrary URLs from Ollama output.
          imageBuilder: (uri, title, alt) => Text(alt ?? 'Изображение'),
          styleSheet: MarkdownStyleSheet(
            p: Theme.of(context).textTheme.bodyLarge?.copyWith(height: 1.5),
            blockSpacing: 12,
          ),
        ),
      );
}

class _CodeBlockBuilder extends MarkdownElementBuilder {
  @override
  bool isBlockElement() => true;

  @override
  Widget visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final code = element.textContent.trimRight();
    final child = element.children?.whereType<md.Element>().firstOrNull;
    final className = child?.attributes['class'] ?? '';
    final language = className.startsWith('language-')
        ? className.substring(9)
        : '';
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  language.isEmpty ? 'Код' : language,
                  style: theme.textTheme.labelMedium,
                ),
              ),
              PlatformIconButton(
                iosIcon: ios.CupertinoIcons.doc_on_doc,
                tooltip: 'Копировать код',
                onPressed: () => copyText(context, code),
                icon: const Icon(Icons.content_copy, size: 17),
              ),
            ],
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
            child: HighlightView(
              code,
              language: language.isEmpty ? 'plaintext' : language,
              theme: theme.brightness == Brightness.dark
                  ? atomOneDarkTheme
                  : githubTheme,
              textStyle: const TextStyle(fontFamily: 'monospace', fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}
