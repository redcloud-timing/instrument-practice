import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

class DeepSeekException implements Exception {
  const DeepSeekException(this.message);
  final String message;

  @override
  String toString() => message;
}

class DeepSeekService {
  static const _timeout = Duration(seconds: 90);
  Future<Map<String, dynamic>> json({
    required String key,
    required String model,
    required Uri endpoint,
    required String instructions,
    required Object input,
  }) async {
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      final deepSeek = endpoint.host == 'api.deepseek.com';
      final miMo = endpoint.host.endsWith('.xiaomimimo.com');
      final response = await _send(client, endpoint, key, {
        'model': model,
        if (deepSeek || miMo) 'thinking': {'type': 'disabled'},
        if (deepSeek || miMo) 'response_format': {'type': 'json_object'},
        if (deepSeek) 'max_tokens': 12000,
        if (miMo) 'max_completion_tokens': 12000,
        'messages': [
          {'role': 'system', 'content': instructions},
          {'role': 'user', 'content': jsonEncode(input)},
        ],
      });
      final body = await utf8.decoder.bind(response).join().timeout(_timeout);
      final choice = _choice(jsonDecode(body));
      if (choice['finish_reason'] != 'stop') throw const FormatException();
      final content = (choice['message'] as Map)['content'] as String;
      final clean = content.trim();
      final fence = RegExp(
        r'^```(?:json)?\s*([\s\S]*?)\s*```$',
        caseSensitive: false,
      ).firstMatch(clean);
      return jsonDecode(fence?.group(1) ?? clean) as Map<String, dynamic>;
    } on FormatException {
      throw const DeepSeekException('AI 返回的内容不完整，请重试。');
    } on TypeError {
      throw const DeepSeekException('AI 返回的内容格式不正确，请重试。');
    } on TimeoutException {
      throw const DeepSeekException('连接 AI 服务 超时，请重试。');
    } on IOException {
      throw const DeepSeekException('无法连接 AI 服务，请检查网络。');
    } finally {
      client.close(force: true);
    }
  }

  Stream<String> chat({
    required String key,
    required String model,
    required Uri endpoint,
    required List<Map<String, String>> messages,
  }) async* {
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      final response = await _send(client, endpoint, key, {
        'model': model,
        if (endpoint.host == 'api.deepseek.com' ||
            endpoint.host.endsWith('.xiaomimimo.com'))
          'thinking': {'type': 'disabled'},
        'stream': true,
        'messages': messages,
      });
      var finished = false;
      var hasText = false;
      await for (final line
          in response
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .timeout(_timeout)) {
        if (!line.startsWith('data:')) continue;
        final data = line.substring(5).trim();
        if (data == '[DONE]') {
          finished = true;
          break;
        }
        final envelope = jsonDecode(data);
        if (envelope is Map &&
            (envelope['choices'] as List?)?.isEmpty == true) {
          continue;
        }
        final choice = _choice(envelope);
        final text = (choice['delta'] as Map?)?['content'];
        if (text is String && text.isNotEmpty) {
          hasText = true;
          yield text;
        }
        final reason = choice['finish_reason'];
        if (reason != null) {
          finished = reason == 'stop';
          break;
        }
      }
      if (!finished || !hasText) throw const FormatException();
    } on FormatException {
      throw const DeepSeekException('回复未完整接收，可以重新发送。');
    } on TypeError {
      throw const DeepSeekException('AI 返回的回复格式不正确。');
    } on TimeoutException {
      throw const DeepSeekException('连接 AI 服务 超时，请重试。');
    } on IOException {
      throw const DeepSeekException('无法连接 AI 服务，请检查网络。');
    } finally {
      client.close(force: true);
    }
  }

  static Map _choice(Object? envelope) {
    final choices = (envelope as Map)['choices'] as List;
    if (choices.isEmpty) throw const FormatException();
    return choices.first as Map;
  }

  Future<HttpClientResponse> _send(
    HttpClient client,
    Uri endpoint,
    String key,
    Map<String, Object?> payload,
  ) async {
    final request = await client.postUrl(endpoint).timeout(_timeout);
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
    request.add(utf8.encode(jsonEncode(payload)));
    final response = await request.close().timeout(_timeout);
    if (response.statusCode == HttpStatus.ok) return response;
    throw DeepSeekException(switch (response.statusCode) {
      401 => 'AI 服务无法验证 API Key，请在 AI 设置中检查。',
      402 => 'AI 服务账户余额不足。',
      429 => 'AI 请求较多，请稍后重试。',
      _ => 'AI 请求失败（${response.statusCode}）。',
    });
  }
}

class DeepSeekCredentials {
  static const _channel = MethodChannel('flute_practice/ai_credentials');

  Future<String?> read() => _channel.invokeMethod<String>('read');

  Future<void> write(String key) => _channel.invokeMethod<void>('write', key);

  Future<void> clear() => _channel.invokeMethod<void>('clear');
}
