import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/agent_models.dart';
import '../agent/agent_service.dart';

class AgentDetails extends StatefulWidget {
  const AgentDetails(this.steps, {super.key});

  final List<AgentStep> steps;

  @override
  State<AgentDetails> createState() => _AgentDetailsState();
}

class _AgentDetailsState extends State<AgentDetails> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final steps = widget.steps;
    final hasPython = steps.any((step) => step.tool == AgentTool.python);
    final sources = <Uri, AgentSource>{
      for (final step in steps)
        for (final source in step.sources) source.url: source,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final step in steps)
          for (final artifact in step.artifacts)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: _Artifact(artifact),
            ),
        if (sources.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('Источники', style: theme.textTheme.labelLarge),
          Wrap(
            spacing: 6,
            children: [
              for (final source in sources.values)
                TextButton.icon(
                  onPressed: () => openAgentSource(context, source.url),
                  icon: const Icon(Icons.open_in_new, size: 15),
                  label: Text(source.url.host),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
            ],
          ),
        ],
        ExpansionTile(
          shape: const Border(),
          collapsedShape: const Border(),
          tilePadding: EdgeInsets.zero,
          leading: Icon(hasPython ? Icons.code : Icons.manage_search),
          title: Text(
            hasPython
                ? (_expanded ? 'Скрыть код' : 'Показать код')
                : 'Шаги агента',
          ),
          onExpansionChanged: (expanded) =>
              setState(() => _expanded = expanded),
          children: [
            for (final (index, step) in steps.indexed)
              _StepDetail(number: index + 1, step: step),
          ],
        ),
      ],
    );
  }
}

Future<void> openAgentSource(BuildContext context, Uri url) async {
  var opened = false;
  try {
    opened =
        await AgentService.channel.invokeMethod<bool>('openSource', {
          'url': url.toString(),
        }) ??
        false;
  } on PlatformException {
    // Copy the URL if the platform could not open it.
  } on MissingPluginException {
    // Backups can also be opened on platforms without the agent.
  }
  if (opened || !context.mounted) return;
  await _copy(context, url.toString(), 'Ссылка скопирована');
}

class _StepDetail extends StatelessWidget {
  const _StepDetail({required this.number, required this.step});

  final int number;
  final AgentStep step;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = switch (step.tool) {
      AgentTool.python => 'Python',
      AgentTool.search => 'Поиск в интернете',
      AgentTool.read => 'Чтение источника',
      AgentTool.model => 'Ответ модели',
    };
    final usage = [
      if (step.elapsedMs case final elapsed?)
        '${(elapsed / 1000).toStringAsFixed(1).replaceAll('.', ',')} с',
      if (step.stats?.promptTokens case final tokens?) 'вход: $tokens токенов',
      if (step.stats?.outputTokens case final tokens?) 'выход: $tokens токенов',
      if (step.stats?.doneReason case final reason?)
        switch (reason) {
          'stop' => 'поток завершён',
          'length' => 'достигнут лимит генерации',
          _ => reason,
        },
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '$number. $label',
                      style: theme.textTheme.labelLarge,
                    ),
                  ),
                  if (step.tool == AgentTool.python)
                    IconButton(
                      tooltip: 'Копировать код',
                      onPressed: () =>
                          _copy(context, step.input, 'Код скопирован'),
                      icon: const Icon(Icons.content_copy, size: 18),
                    ),
                ],
              ),
              SelectableText(
                step.input,
                style: step.tool == AgentTool.python
                    ? const TextStyle(fontFamily: 'monospace')
                    : null,
              ),
              if (usage.isNotEmpty)
                Text(usage.join(' · '), style: theme.textTheme.labelMedium),
              for (final source in step.sources) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => openAgentSource(context, source.url),
                    child: Text([?source.id, source.title].join(' · ')),
                  ),
                ),
                if (source.publishedAt case final published?)
                  Text('Дата публикации: $published'),
                if (step.finishedAt case final received?)
                  Text(
                    'Получено: ${received.toLocal().toIso8601String().substring(0, 16).replaceFirst('T', ' ')}',
                  ),
                if (source.excerpt.isNotEmpty) SelectableText(source.excerpt),
              ],
              if (step.output.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text('Вывод', style: theme.textTheme.labelMedium),
                SelectableText(step.output),
              ],
              if (step.error case final error?) ...[
                const SizedBox(height: 8),
                SelectableText(
                  error,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> _copy(
  BuildContext context,
  String text,
  String confirmation,
) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(confirmation)));
  }
}

class _Artifact extends StatelessWidget {
  const _Artifact(this.artifact);

  final AgentArtifact artifact;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (artifact.title.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  artifact.title,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
            switch (artifact) {
              AgentTable(:final columns, :final rows) => SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  columns: [
                    for (final title in columns) DataColumn(label: Text(title)),
                  ],
                  rows: [
                    for (final row in rows)
                      DataRow(
                        cells: [for (final cell in row) DataCell(Text(cell))],
                      ),
                  ],
                ),
              ),
              final AgentChart chart => _Chart(chart),
            },
          ],
        ),
      ),
    );
  }
}

class _Chart extends StatelessWidget {
  const _Chart(this.chart);

  final AgentChart chart;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final minimum = chart.values.reduce(math.min);
    final maximum = chart.values.reduce(math.max);
    return Semantics(
      label:
          'График. Точек: ${chart.values.length}, минимум: $minimum, максимум: $maximum',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('${_number(minimum)} – ${_number(maximum)}'),
          SizedBox(
            height: 126,
            child: CustomPaint(
              painter: _ChartPainter(
                chart.values,
                colors.primary,
                colors.outlineVariant,
              ),
            ),
          ),
          if (chart.labels.isNotEmpty)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    chart.labels.first,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (chart.labels.length > 1)
                  Flexible(
                    child: Text(
                      chart.labels.last,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  String _number(double value) => value.toStringAsPrecision(5);
}

class _ChartPainter extends CustomPainter {
  const _ChartPainter(this.values, this.line, this.grid);

  final List<double> values;
  final Color line;
  final Color grid;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty || size.width <= 8) return;
    const inset = 4.0;
    final scale = values.map((value) => value.abs()).reduce(math.max);
    final scaled = values
        .map((value) => scale == 0 ? 0.0 : value / scale)
        .toList();
    final low = scaled.reduce(math.min);
    final high = scaled.reduce(math.max);
    final gridPaint = Paint()..color = grid;
    for (var index = 0; index < 3; index++) {
      final y = inset + (size.height - 2 * inset) * index / 2;
      canvas.drawLine(
        Offset(inset, y),
        Offset(size.width - inset, y),
        gridPaint,
      );
    }
    final linePaint = Paint()
      ..color = line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (values.length == 1) {
      canvas.drawCircle(
        size.center(Offset.zero),
        3,
        linePaint..style = PaintingStyle.fill,
      );
      return;
    }
    final path = Path();
    for (final (index, value) in scaled.indexed) {
      final x = inset + (size.width - 2 * inset) * index / (values.length - 1);
      final normalized = high == low ? 0.5 : (high - value) / (high - low);
      final y = inset + (size.height - 2 * inset) * normalized;
      if (index == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, linePaint);
  }

  @override
  bool shouldRepaint(_ChartPainter old) =>
      values != old.values || line != old.line || grid != old.grid;
}
