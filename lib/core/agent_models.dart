enum AgentTool {
  python('Выполняю Python'),
  search('Ищу в интернете'),
  read('Читаю источник');

  const AgentTool(this.progressLabel);

  final String progressLabel;
}

class AgentSource {
  const AgentSource(this.title, this.url);

  final String title;
  final Uri url;

  static AgentSource? fromJson(Object? value) {
    if (value is! Map<String, Object?>) return null;
    final link = value['url'];
    if (link is! String || link.length > 2048) return null;
    final uri = Uri.tryParse(link);
    if (uri == null ||
        !{'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    final title = value['title'];
    return AgentSource(
      title is String && title.trim().isNotEmpty
          ? limitAgentText(title.trim(), 180)
          : uri.host,
      uri,
    );
  }

  Map<String, Object?> toJson() => {'title': title, 'url': url.toString()};
}

sealed class AgentArtifact {
  const AgentArtifact(this.title);

  final String title;

  static AgentArtifact? fromJson(Object? value) {
    if (value is! Map<String, Object?>) return null;
    final title = limitAgentText(value['title']?.toString() ?? '', 100);
    if (value['columns'] case final List<Object?> columns
        when value['type'] == 'table') {
      final headers = columns.take(8).map(_cell).toList();
      final data = value['rows'];
      if (headers.isEmpty || data is! List<Object?>) return null;
      return AgentTable(title, headers, [
        for (final row in data.whereType<List<Object?>>().take(40))
          [
            for (var index = 0; index < headers.length; index++)
              _cell(index < row.length ? row[index] : null),
          ],
      ]);
    }
    if (value['values'] case final List<Object?> entries
        when value['type'] == 'chart') {
      final values = entries.take(120).whereType<num>().toList();
      if (values.isEmpty ||
          values.length != entries.take(120).length ||
          values.any((number) => !number.isFinite)) {
        return null;
      }
      final labels = value['labels'];
      return AgentChart(
        title,
        values.map((value) => value.toDouble()).toList(),
        labels is List<Object?>
            ? labels.take(values.length).map(_cell).toList()
            : const [],
      );
    }
    return null;
  }

  static String _cell(Object? value) =>
      limitAgentText(value?.toString() ?? '', 150);

  Map<String, Object?> toJson();
}

class AgentTable extends AgentArtifact {
  const AgentTable(super.title, this.columns, this.rows);

  final List<String> columns;
  final List<List<String>> rows;

  @override
  Map<String, Object?> toJson() => {
    'type': 'table',
    'title': title,
    'columns': columns,
    'rows': rows,
  };
}

class AgentChart extends AgentArtifact {
  const AgentChart(super.title, this.values, this.labels);

  final List<double> values;
  final List<String> labels;

  @override
  Map<String, Object?> toJson() => {
    'type': 'chart',
    'title': title,
    'values': values,
    'labels': labels,
  };
}

class AgentStep {
  const AgentStep({
    required this.tool,
    required this.input,
    this.output = '',
    this.error,
    this.sources = const [],
    this.artifacts = const [],
  });

  final AgentTool tool;
  final String input;
  final String output;
  final String? error;
  final List<AgentSource> sources;
  final List<AgentArtifact> artifacts;

  static List<AgentStep> readList(Object? value) {
    if (value is! List<Object?>) return const [];
    return [
      for (final item in value.whereType<Map<String, Object?>>().take(12))
        if (AgentTool.values
                .where((tool) => tool.name == item['tool'])
                .firstOrNull
            case final tool?)
          AgentStep(
            tool: tool,
            input: limitAgentText(item['input']?.toString() ?? '', 24000),
            output: limitAgentText(item['output']?.toString() ?? '', 12000),
            error: item['error'] is String
                ? limitAgentText(item['error']! as String, 4000)
                : null,
            sources: _read(item['sources'], AgentSource.fromJson, 5),
            artifacts: readArtifacts(item['artifacts']),
          ),
    ];
  }

  static List<AgentArtifact> readArtifacts(Object? value) =>
      _read(value, AgentArtifact.fromJson, 4);

  static List<T> _read<T extends Object>(
    Object? value,
    T? Function(Object?) decode,
    int maximum,
  ) => value is List<Object?>
      ? value.take(maximum).map(decode).whereType<T>().toList()
      : const [];

  Map<String, Object?> toJson() => {
    'tool': tool.name,
    'input': input,
    'output': output,
    'error': ?error,
    'sources': [for (final source in sources) source.toJson()],
    'artifacts': [for (final artifact in artifacts) artifact.toJson()],
  };
}

String limitAgentText(String text, int limit) =>
    text.length <= limit ? text : String.fromCharCodes(text.runes.take(limit));
