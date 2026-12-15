import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../../core/agent_models.dart';
import '../../core/models.dart';

class AgentWeb {
  AgentWeb(this._http);

  final http.Client _http;
  static final _searchUrl = Uri.https('api.langsearch.com', '/v1/web-search');
  static const _timeout = Duration(seconds: 18);

  Future<AgentStep> search(
    String query,
    String? freshness,
    String? key,
    Future<void> stop, {
    String? domain,
  }) async {
    if (key == null || key.isEmpty) {
      throw const AgentToolException('Добавьте ключ LangSearch в настройках.');
    }
    final timeout = Completer<void>();
    final timer = Timer(_timeout, timeout.complete);
    try {
      final request =
          http.AbortableRequest(
              'POST',
              _searchUrl,
              abortTrigger: Future.any([stop, timeout.future]),
            )
            ..followRedirects = false
            ..headers.addAll({
              'Authorization': 'Bearer $key',
              'Content-Type': 'application/json',
            })
            ..body = jsonEncode({
              'query': query,
              'count': 5,
              'freshness': freshness ?? 'noLimit',
              'contents': {
                'text': {'max_characters': 720},
              },
              if (domain != null) 'includeDomains': [domain],
            });
      final response = await _http.send(request);
      if (response.statusCode != 200) {
        await response.stream.listen(null).cancel();
        throw _searchFailure(response.statusCode);
      }
      final bytes = await _limitedBytes(response.stream, 131072);
      final payload = decodeObject(jsonDecode(utf8.decode(bytes)));
      final code = int.tryParse('${payload['code']}');
      if (code != 200) {
        throw _searchFailure(code ?? 500);
      }
      final data = decodeObject(payload['data']);
      final results = decodeObject(data['webPages'])['value'] as List<Object?>;
      final sources = <AgentSource>[];
      for (final item in results.take(5)) {
        final row = decodeObject(item);
        final pageText = row['text'];
        final excerpt = pageText is String && pageText.trim().isNotEmpty
            ? pageText
            : row['snippet'];
        final source = AgentSource.fromJson({
          'title': row['name'],
          'url': row['url'],
          'publishedAt': _publishedAt(row['datePublished']),
          if (excerpt is String) 'excerpt': limitAgentText(excerpt, 720),
        });
        if (source != null) sources.add(source);
      }
      return AgentStep(
        tool: AgentTool.search,
        input: query,
        output: sources.isEmpty ? 'По запросу нет результатов.' : '',
        sources: sources,
      );
    } on http.RequestAbortedException {
      if (timeout.isCompleted) {
        throw const AgentToolException('LangSearch не ответил вовремя.');
      }
      rethrow;
    } finally {
      timer.cancel();
    }
  }

  String? _publishedAt(Object? value) =>
      value is String && value.length <= 64 && DateTime.tryParse(value) != null
      ? value
      : null;

  AgentToolException _searchFailure(int code) =>
      AgentToolException(switch (code) {
        401 || 403 => 'LangSearch отклонил API-ключ.',
        402 || 429 => 'Достигнут лимит LangSearch. Попробуйте позже.',
        _ => 'LangSearch вернул ошибку HTTP $code.',
      });

  Future<AgentStep> read(Uri uri, Future<void> stop) async {
    final socketClient = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..findProxy = ((_) => 'DIRECT')
      ..connectionFactory = (uri, _, _) async {
        final address = await _publicAddress(uri);
        return Socket.startConnect(address, uri.port);
      };
    final client = IOClient(socketClient);
    var done = false;
    unawaited(
      stop.then((_) {
        if (!done) client.close();
      }),
    );
    try {
      return await _read(client, uri).timeout(_timeout);
    } finally {
      done = true;
      client.close();
    }
  }

  Future<AgentStep> _read(http.Client client, Uri requested) async {
    var uri = requested;
    var redirects = 0;
    while (true) {
      _validateUrl(uri);
      final request = http.Request('GET', uri)
        ..followRedirects = false
        ..headers['Accept'] = 'text/html, text/plain;q=0.9';
      final response = await client.send(request);
      if ({301, 302, 303, 307, 308}.contains(response.statusCode)) {
        await response.stream.listen(null).cancel();
        final location = response.headers['location'];
        if (location == null || redirects++ >= 3) {
          throw const AgentToolException('Слишком много переадресаций сайта.');
        }
        uri = uri.resolve(location);
        continue;
      }
      if (response.statusCode != 200) {
        await response.stream.listen(null).cancel();
        throw AgentToolException('Сайт вернул HTTP ${response.statusCode}.');
      }
      final contentType = response.headers['content-type']
          ?.split(';')
          .first
          .trim()
          .toLowerCase();
      if (contentType != 'text/html' &&
          contentType != 'text/plain' &&
          contentType != 'application/xhtml+xml') {
        await response.stream.listen(null).cancel();
        throw const AgentToolException(
          'Можно прочитать только HTML или обычный текст.',
        );
      }
      final bytes = await _limitedBytes(response.stream, 600000);
      final raw = utf8.decode(bytes, allowMalformed: true);
      var text = raw;
      var title = uri.host;
      String? publishedAt;
      if (contentType != 'text/plain') {
        final page = html.parse(raw);
        title = page.querySelector('title')?.text.trim() ?? uri.host;
        final date = page.querySelector(
          'meta[property="article:published_time"], [itemprop="datePublished"]',
        );
        publishedAt = _publishedAt(
          date?.attributes['content'] ?? date?.attributes['datetime'],
        );
        final description = page
            .querySelector('meta[name="description"]')
            ?.attributes['content'];
        for (final element in page.querySelectorAll(
          'script, style, noscript, template, svg, iframe, nav, footer, form',
        )) {
          element.remove();
        }
        final main =
            page.querySelector('main') ??
            page.querySelector('article') ??
            page.body;
        text = [
          if (description != null) limitAgentText(description, 700),
          main?.text ?? '',
        ].join('\n');
      }
      text = limitAgentText(text.replaceAll(RegExp(r'\s+'), ' ').trim(), 4500);
      if (text.isEmpty) {
        throw const AgentToolException('На странице нет доступного текста.');
      }
      return AgentStep(
        tool: AgentTool.read,
        input: requested.toString(),
        sources: [
          AgentSource(
            limitAgentText(title.isEmpty ? uri.host : title, 180),
            uri,
            publishedAt: publishedAt,
            excerpt: text,
          ),
        ],
      );
    }
  }

  static void _validateUrl(Uri uri) {
    if (!{'https', 'http'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.port != (uri.scheme == 'https' ? 443 : 80) ||
        uri.toString().length > 2048) {
      throw const AgentToolException(
        'Допустима только публичная ссылка HTTP или HTTPS.',
      );
    }
  }

  static Future<InternetAddress> _publicAddress(Uri uri) async {
    _validateUrl(uri);
    final addresses = await InternetAddress.lookup(
      uri.host,
      type: InternetAddressType.IPv4,
    );
    if (addresses.isEmpty ||
        addresses.any((address) => !_isPublicIPv4(address))) {
      throw const AgentToolException(
        'Доступ разрешён только к публичным сайтам.',
      );
    }
    return addresses.first;
  }

  static bool _isPublicIPv4(InternetAddress address) {
    final bytes = address.rawAddress;
    if (bytes.length != 4) return false;
    final a = bytes[0], b = bytes[1], c = bytes[2];
    return a != 0 &&
        a != 10 &&
        a != 127 &&
        a < 224 &&
        !(a == 100 && b >= 64 && b < 128) &&
        !(a == 169 && b == 254) &&
        !(a == 172 && b >= 16 && b < 32) &&
        !(a == 192 && (b == 0 || b == 168)) &&
        !(a == 192 && b == 88 && c == 99) &&
        !(a == 198 && (b == 18 || b == 19 || (b == 51 && c == 100))) &&
        !(a == 203 && b == 0 && c == 113);
  }

  Future<Uint8List> _limitedBytes(Stream<List<int>> stream, int maximum) async {
    final buffer = BytesBuilder(copy: false);
    await for (final part in stream) {
      final remaining = maximum - buffer.length;
      buffer.add(part.length <= remaining ? part : part.sublist(0, remaining));
      if (buffer.length >= maximum) break;
    }
    return buffer.takeBytes();
  }
}

class AgentToolException implements Exception {
  const AgentToolException(this.message);

  final String message;
}
