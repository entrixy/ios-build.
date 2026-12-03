import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/services.dart';

/// Private credential transport only. All screens are served by the website.
class ChildAccountClient {
  static const _vault = MethodChannel('ru.tyotya/child-vault');
  static String nonce() => List.generate(32,
          (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'))
      .join();
  String? _token;
  bool _busy = false;
  Future<bool> hasCredential() async {
    _token = await _vault.invokeMethod<String>('read');
    return _token != null;
  }

  Future<Map<String, dynamic>> request(Map<String, dynamic> input) async {
    if (_busy) {
      return {
        'success': false,
        'error': 'Дождитесь завершения предыдущего действия'
      };
    }
    _busy = true;
    try {
      final action = input['action'];
      if (!['boot', 'status', 'connect', 'disconnect'].contains(action)) {
        return {'success': false, 'error': 'Неизвестное действие'};
      }
      await hasCredential();
      if (action == 'connect') {
        final code = input['code'];
        if (code is! String || !RegExp(r'^\d{8}$').hasMatch(code)) {
          return {'success': false, 'error': 'Введите 8 цифр'};
        }
        _token ??= List.generate(
            32,
            (_) => Random.secure()
                .nextInt(256)
                .toRadixString(16)
                .padLeft(2, '0')).join();
        await _vault.invokeMethod<void>('write', _token);
      }
      if (action == 'disconnect' && _token == null) {
        return {'success': true, 'disconnected': true};
      }
      if (_token == null) return {'success': true, 'child': null};
      final data = await _api(
          action == 'boot' ? 'status' : action, input['code'] as String? ?? '');
      if (action == 'disconnect' &&
          (data['success'] == true || _token == null)) {
        await _vault.invokeMethod<void>('delete');
        _token = null;
        return {'success': true, 'disconnected': true};
      }
      return data;
    } catch (_) {
      return {
        'success': false,
        'error':
            'Не удалось получить результат. Проверьте подключение перед повтором'
      };
    } finally {
      _busy = false;
    }
  }

  Future<Map<String, dynamic>> _api(String action, String code) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client
          .postUrl(Uri.https(
              'app.xn--80abi4blna6hcs.xn--p1ai', '/ajax/child_native.php'))
          .timeout(const Duration(seconds: 10));
      req.followRedirects = false;
      req.headers.set('Content-Type', 'application/json');
      req.headers.set('X-Tyotya-Native', 'child-v1');
      req.write(jsonEncode({
        'action': action,
        'token': _token,
        'code': code,
        'platform': Platform.isIOS ? 'ios' : 'android'
      }));
      final response = await req.close().timeout(const Duration(seconds: 12));
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 8));
      if (body.length > 16384) throw const FormatException('response');
      final data = jsonDecode(body) as Map<String, dynamic>;
      if (response.statusCode == 401) {
        await _vault.invokeMethod<void>('delete');
        _token = null;
      }
      if (response.statusCode == 401) data['revoked'] = true;
      if (data['success'] != true) {
        return data;
      }
      return data;
    } finally {
      client.close(force: true);
    }
  }
}
