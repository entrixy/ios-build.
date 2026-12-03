import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

final childAccountRequested = ValueNotifier<bool>(false);
const _vault = MethodChannel('ru.tyotya/child-vault');

class ChildAccountShell extends StatefulWidget {
  final Widget adult;
  const ChildAccountShell({super.key, required this.adult});
  @override
  State<ChildAccountShell> createState() => _ChildAccountShellState();
}

class _ChildAccountShellState extends State<ChildAccountShell>
    with WidgetsBindingObserver {
  final _code = TextEditingController();
  String? _token;
  Map<String, dynamic>? _child;
  String _error = '';
  bool _ready = false, _busy = false, _mode = false;
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    childAccountRequested.addListener(_requested);
    _restore();
  }

  void _requested() {
    if (childAccountRequested.value && mounted) {
      setState(() {
        _mode = true;
        _error = '';
      });
    }
  }

  Future<void> _restore() async {
    try {
      _token = await _vault.invokeMethod<String>('read');
      if (_token != null) {
        _mode = true;
        await _refresh();
      }
    } catch (_) {
      _error = 'Не удалось прочитать подключение. Повторите запуск приложения.';
      _mode = true;
    }
    if (mounted) setState(() => _ready = true);
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_mode &&
          _token != null &&
          !_busy &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        _refresh();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _mode &&
        _token != null &&
        !_busy) {
      _refresh();
    }
  }

  Future<Map<String, dynamic>> _api(String action) async {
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
        'code': _code.text,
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
        _child = null;
      }
      if (data['success'] != true) {
        throw Exception(data['error'] ?? 'Нет связи с сервером');
      }
      return data;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _refresh() async {
    if (_busy) return;
    _busy = true;
    try {
      final data = await _api('status');
      if (mounted) {
        setState(() {
          _child = Map<String, dynamic>.from(data['child'] as Map);
          _error = '';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      } else {
        _busy = false;
      }
    }
  }

  Future<void> _connect() async {
    if (_busy || !RegExp(r'^\d{8}$').hasMatch(_code.text)) return;
    setState(() => _busy = true);
    try {
      // Persist before sending: the same secret recovers an uncertain success.
      _token ??= List.generate(
          32,
          (_) => Random.secure()
              .nextInt(256)
              .toRadixString(16)
              .padLeft(2, '0')).join();
      await _vault.invokeMethod<void>('write', _token);
      final data = await _api('connect');
      _code.clear();
      if (mounted) {
        setState(() {
          _child = Map<String, dynamic>.from(data['child'] as Map);
          _error = '';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _leave() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (_child != null) await _api('disconnect');
      await _vault.invokeMethod<void>('delete');
      _token = null;
      _child = null;
      _code.clear();
      childAccountRequested.value = false;
      if (mounted) {
        setState(() {
          _mode = false;
          _error = '';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    childAccountRequested.removeListener(_requested);
    _timer?.cancel();
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (!_mode) return widget.adult;
    return Scaffold(
        appBar: AppBar(title: const Text('Детский аккаунт')),
        body: SafeArea(
            child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Center(
                    child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 440),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Image.asset('assets/logo.png', height: 72),
                              const SizedBox(height: 32),
                              if (_child != null) ...[
                                Text('Привет, ${_child!['name']}!',
                                    style: Theme.of(context)
                                        .textTheme
                                        .headlineSmall),
                                const SizedBox(height: 16),
                                const Text(
                                    'Телефон подключён к твоему профилю. Подключением управляет родитель.'),
                              ] else ...[
                                const Text(
                                    'Попроси родителя открыть раздел «Дети» и получить код подключения.'),
                                const SizedBox(height: 20),
                                TextField(
                                    controller: _code,
                                    enabled: !_busy,
                                    keyboardType: TextInputType.number,
                                    maxLength: 8,
                                    inputFormatters: [
                                      FilteringTextInputFormatter.digitsOnly
                                    ],
                                    decoration: const InputDecoration(
                                        labelText: 'Код из 8 цифр'),
                                    onChanged: (_) => setState(() {}),
                                    onSubmitted: (_) => _connect()),
                                FilledButton(
                                    onPressed: !_busy && _code.text.length == 8
                                        ? _connect
                                        : null,
                                    child: const Text('Подключить')),
                              ],
                              if (_busy)
                                const Padding(
                                    padding: EdgeInsets.all(16),
                                    child: Center(
                                        child: CircularProgressIndicator())),
                              if (_error.isNotEmpty)
                                Padding(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 16),
                                    child: Text(_error,
                                        style: TextStyle(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .error))),
                              if (_token != null)
                                TextButton(
                                    onPressed: _busy ? null : _refresh,
                                    child: const Text('Проверить подключение')),
                              TextButton(
                                  onPressed: _busy ? null : _leave,
                                  child: Text(_child == null
                                      ? 'Вернуться ко входу'
                                      : 'Отключить этот телефон')),
                            ]))))));
  }
}
