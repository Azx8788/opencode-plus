/// The manager's model interface and the legacy Chat Completions transport.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// One tool call the model asked for.
class ManagerToolCall {
  const ManagerToolCall({
    required this.id,
    required this.name,
    required this.arguments,
  });

  final String id;
  final String name;
  final Map<String, Object?> arguments;
}

/// One assistant turn: what it said, and what it wants run.
class ManagerModelReply {
  const ManagerModelReply({this.content, this.toolCalls = const []});

  final String? content;
  final List<ManagerToolCall> toolCalls;

  bool get hasToolCalls => toolCalls.isNotEmpty;
}

/// A call that did not produce a reply, with a message a person can read.
class ManagerModelError implements Exception {
  const ManagerModelError(this.message);

  final String message;

  @override
  String toString() => message;
}

abstract interface class ManagerModel {
  Future<ManagerModelReply> complete({
    required List<Map<String, Object?>> messages,
    required List<Map<String, Object?>> tools,
  });

  void close();
}

/// Direct transport for previously saved independent manager settings only.
class ManagerModelClient implements ManagerModel {
  ManagerModelClient({
    required this.baseUrl,
    required this.apiKey,
    required this.model,
    this.timeout = const Duration(seconds: 60),
    this.maxTokens,
    this.temperature,
    HttpClient? httpClient,
  }) : _client = httpClient ?? HttpClient();

  /// Either `https://host/v1` or the full `…/chat/completions` URL.
  final String baseUrl;
  final String apiKey;
  final String model;
  final Duration timeout;
  final int? maxTokens;
  final double? temperature;

  final HttpClient _client;

  Uri get endpoint {
    final trimmed = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed.endsWith('/chat/completions')) return Uri.parse(trimmed);
    return Uri.parse('$trimmed/chat/completions');
  }

  @override
  Future<ManagerModelReply> complete({
    required List<Map<String, Object?>> messages,
    required List<Map<String, Object?>> tools,
  }) async {
    if (apiKey.trim().isEmpty) {
      throw const ManagerModelError('管理模型还没有配置 API Key。');
    }
    final body = jsonEncode({
      'model': model,
      'messages': messages,
      if (tools.isNotEmpty) 'tools': tools,
      if (tools.isNotEmpty) 'tool_choice': 'auto',
      if (maxTokens != null) 'max_tokens': maxTokens,
      if (temperature != null) 'temperature': temperature,
    });

    final HttpClientResponse response;
    try {
      final request = await _client.postUrl(endpoint).timeout(timeout);
      request.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $apiKey')
        ..contentType = ContentType.json;
      request.write(body);
      response = await request.close().timeout(timeout);
    } on TimeoutException {
      throw const ManagerModelError('管理模型响应超时。');
    } on SocketException {
      throw const ManagerModelError('无法连接管理模型。');
    } on Object {
      throw const ManagerModelError('管理模型请求失败。');
    }

    final String text;
    try {
      text = await response.transform(utf8.decoder).join().timeout(timeout);
    } on TimeoutException {
      throw const ManagerModelError('管理模型响应超时。');
    } on Object {
      throw const ManagerModelError('无法读取管理模型的回复。');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ManagerModelError('管理模型请求失败（HTTP ${response.statusCode}）。');
    }
    return _parse(text);
  }

  ManagerModelReply _parse(String text) {
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      throw const ManagerModelError('管理模型返回的不是 JSON。');
    }
    if (decoded is! Map) {
      throw const ManagerModelError('管理模型返回的结构无法识别。');
    }
    final choices = decoded['choices'];
    if (choices is! List || choices.isEmpty) {
      throw const ManagerModelError('管理模型没有返回任何候选结果。');
    }
    final first = choices.first;
    final message = first is Map ? first['message'] : null;
    if (message is! Map) {
      throw const ManagerModelError('管理模型返回里没有 message。');
    }
    final content = message['content']?.toString();
    final calls = <ManagerToolCall>[];
    final rawCalls = message['tool_calls'];
    if (rawCalls is List) {
      for (final raw in rawCalls) {
        if (raw is! Map) continue;
        final function = raw['function'];
        if (function is! Map) continue;
        final name = function['name']?.toString() ?? '';
        if (name.isEmpty) continue;
        final arguments = function['arguments'];
        Map<String, Object?> parsed = const {};
        if (arguments is String && arguments.trim().isNotEmpty) {
          try {
            final value = jsonDecode(arguments);
            if (value is Map) parsed = Map<String, Object?>.from(value);
          } on FormatException {
            parsed = const {};
          }
        } else if (arguments is Map) {
          parsed = Map<String, Object?>.from(arguments);
        }
        calls.add(
          ManagerToolCall(
            id: raw['id']?.toString() ?? 'call-${calls.length}',
            name: name,
            arguments: parsed,
          ),
        );
      }
    }
    if ((content == null || content.trim().isEmpty) && calls.isEmpty) {
      throw const ManagerModelError('管理模型返回了空回复。');
    }
    return ManagerModelReply(content: content?.trim(), toolCalls: calls);
  }

  @override
  void close() => _client.close(force: true);
}
