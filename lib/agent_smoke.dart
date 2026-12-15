import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const channel = MethodChannel('ollama_chat/agent');

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MaterialApp(home: Scaffold(body: Center(child: Text('Python smoke test')))));
  unawaited(_smoke());
}

Future<Map<String, Object?>> _run(String session, String code) async {
  final raw = await channel.invokeMethod<String>('runPython', {
    'session': session,
    'code': code,
  });
  return jsonDecode(raw!) as Map<String, Object?>;
}

void _require(bool passed, Object label) {
  if (!passed) throw StateError('$label');
}

Future<void> _smoke() async {
  try {
    final initial = await _run('first', '''
import numpy as np
import pandas as pd
df = pd.DataFrame({'group': ['A', 'B', 'A'], 'amount': np.array([3, 5, 7])})
totals = df.groupby('group', as_index=False).sum()
print(np.__version__, pd.__version__)
show_table(totals, 'Totals')
show_chart(totals.amount, totals.group)
''');
    final artifacts = initial['artifacts'] as List<Object?>?;
    _require(initial['error'] == null && artifacts?.length == 2, initial);
    final table = artifacts!.first as Map<String, Object?>;
    _require(jsonEncode(table['rows']) == '[["A","10"],["B","5"]]', table);
    final second = await _run('first', '''
import js
print(hasattr(js, 'fetch'))
print(int(totals['amount'].sum()))
''');
    _require(second['output'] == 'False\n15\n', second);

    final looping = _run('first', 'while True: pass');
    final terminated = looping.then((_) => false, onError: (Object error) =>
        error is PlatformException && error.code == 'PYTHON_STOPPED');
    await Future<void>.delayed(const Duration(milliseconds: 350));
    await channel.invokeMethod<void>('closePython', {'session': 'first'});
    _require(await terminated.timeout(const Duration(seconds: 5)), 'Stop failed.');
    final clean = await _run('clean', 'print("totals" in globals())');
    _require(clean['output'] == 'False\n', clean);
    await channel.invokeMethod<void>('closePython', {'session': 'clean'});
    debugPrint('OLLAMA_AGENT_SMOKE_PASS ${initial['output']}');
  } on Object catch (error, stack) {
    debugPrint('OLLAMA_AGENT_SMOKE_FAIL $error\n$stack');
  }
}
