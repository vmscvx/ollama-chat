import 'package:markdown/markdown.dart' as markdown;

import '../../core/agent_models.dart';

final _citation = RegExp(r'\[(S\d+)\](?!\()');
final _number = RegExp(
  r'(?<![\p{L}\d_])[-+−]?(?:\d{1,3}(?:[ \u00a0\u202f]\d{3})+|\d+)(?:[.,]\d+)?(?![\p{L}\d_])',
  unicode: true,
);
final _groupSeparator = RegExp(r'[ \u00a0\u202f]');

/// Checks that citations resolve to retrieved text, and that numbers in each
/// cited paragraph, list item or table row appear in its cited evidence.
String? verifyWebAnswer(
  String answer,
  Iterable<AgentSource> evidence, {
  Iterable<String> calculations = const [],
}) {
  final sources = [
    for (final item in evidence)
      if (item.excerpt.isNotEmpty) item,
  ];
  if (sources.isEmpty) return null;
  final byId = {for (final item in sources) item.id: item};
  final withCitationLinks = answer.replaceAllMapped(
    _citation,
    (match) => '[${match[1]}](ollama-source:${match[1]})',
  );
  final document = markdown.Document(
    encodeHtml: false,
    extensionSet: markdown.ExtensionSet.gitHubFlavored,
  );
  var cited = false;
  final calculatedNumbers = _numbers(calculations.join('\n'));
  for (final block in _blocks(document.parse(withCitationLinks))) {
    final references = <AgentSource>{};
    for (final href in _links(block)) {
      final url = Uri.tryParse(href);
      if (url == null) return null;
      final matching = url.scheme == 'ollama-source'
          ? [?byId[url.path]]
          : sources.where(
              (source) => source.url.removeFragment() == url.removeFragment(),
            );
      if (matching.isEmpty) return null;
      references.addAll(matching);
    }
    if (references.isNotEmpty) cited = true;
    final numbers = _numbers(block.textContent);
    final supported = references.isEmpty
        ? calculatedNumbers
        : {
            for (final reference in references)
              ..._numbers(
                '${reference.title}\n${reference.publishedAt ?? ''}\n${reference.excerpt}',
              ),
          };
    if (!supported.containsAll(numbers)) return null;
  }
  if (!cited) return null;
  return answer.replaceAllMapped(
    _citation,
    (match) => switch (byId[match[1]]) {
      final source? => '[${match[1]}](<${source.url}>)',
      null => match[0]!,
    },
  );
}

Iterable<markdown.Element> _blocks(List<markdown.Node> nodes) sync* {
  for (final node in nodes.whereType<markdown.Element>()) {
    if ({
      'p',
      'li',
      'tr',
      'h1',
      'h2',
      'h3',
      'h4',
      'h5',
      'h6',
    }.contains(node.tag)) {
      yield node;
    } else {
      yield* _blocks(node.children ?? const []);
    }
  }
}

Iterable<String> _links(markdown.Element node) sync* {
  if (node.attributes['href'] case final href? when node.tag == 'a') {
    yield href;
  }
  for (final child
      in (node.children ?? const <markdown.Node>[])
          .whereType<markdown.Element>()) {
    yield* _links(child);
  }
}

Set<num> _numbers(String value) => {
  for (final match in _number.allMatches(value))
    ?num.tryParse(
      match[0]!
          .replaceAll(_groupSeparator, '')
          .replaceAll('−', '-')
          .replaceAll(',', '.'),
    ),
};
