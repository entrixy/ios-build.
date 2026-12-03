import 'child_account.dart';
import 'dart:async';
import 'dart:io';

import 'app_presentation.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const appVersion = '1.1.44';
const backgroundColor = Color(0xFFFBE6E3);
const accentColor = Color(0xFFF18E90);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const DobraTetya());
}

class DobraTetya extends StatelessWidget {
  const DobraTetya({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Добрая Тётя',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: accentColor),
      scaffoldBackgroundColor: backgroundColor,
      useMaterial3: true,
    ),
    home: const NannyWorkspace(),
  );
}

class NannyWorkspace extends StatefulWidget {
  const NannyWorkspace({super.key});

  @override
  State<NannyWorkspace> createState() => _NannyWorkspaceState();
}

class _NannyWorkspaceState extends State<NannyWorkspace> {
  MethodChannel? _channel;
  final _childClient=ChildAccountClient();
  bool _loading = true;
  bool _error = false;
  bool _canGoBack = false;
  bool _initial = true;
  bool _showLoading = true;
  Timer? _loadingTimer;
  AppPresentation? _presentation;
  PresentationStore? _presentationStore;

  void _created(int id) {
    final channel = MethodChannel('ru.tyotya.ios/webview/$id');
    _channel = channel;
    channel.setMethodCallHandler((call) async {
      if (!mounted) return null;
      if (call.method == 'childRequest') { return _childClient.request(Map<String,dynamic>.from(call.arguments as Map)); }
      if (call.method == 'state') {
        final state = Map<String, dynamic>.from(call.arguments as Map);
        _loadingTimer?.cancel();
        setState(() {
          _loading = state['loading'] == true;
          if (!_loading && state['error'] != true) _initial = false;
          _error = state['error'] == true;
          _canGoBack = state['canGoBack'] == true;
          _showLoading = _loading && _initial;
        });
        if (_loading && !_initial) {
          _loadingTimer = Timer(const Duration(milliseconds: 200), () {
            if (mounted && _loading) setState(() => _showLoading = true);
          });
        }
      }
    });
    // Native view waits until the event listener exists (no initial-event race).
    _startWorkspace(channel);
    unawaited(_loadPresentation(channel));
  }

  Future<void> _startWorkspace(MethodChannel channel) async {
    bool child=true;
    try { child=await _childClient.hasCredential(); } catch (_) {}
    if(mounted)await channel.invokeMethod<void>('start',{'child':child});
  }

  Future<void> _loadPresentation(MethodChannel channel) async {
    try {
      final path = await channel.invokeMethod<String>('presentationCachePath');
      if (path == null || !mounted) return;
      final store = PresentationStore(Directory(path));
      _presentationStore = store;
      final cached = await store.cached();
      if (mounted && cached != null) setState(() => _presentation = cached);
      final remote = await store.refresh();
      if (mounted && remote != null) setState(() => _presentation = remote);
    } catch (_) {
      /* The bundled wordmark is always available. */
    }
  }

  @override
  void dispose() {
    _loadingTimer?.cancel();
    _presentationStore?.close();
    _channel?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_canGoBack,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _channel?.invokeMethod<void>('back');
    },
    child: Scaffold(
      body: SafeArea(
        child: Stack(
          children: [
            UiKitView(
              viewType: 'ru.tyotya.ios/workspace',
              onPlatformViewCreated: _created,
              creationParams: const {'version': appVersion},
              creationParamsCodec: const StandardMessageCodec(),
            ),
            if (_showLoading || _error)
              Positioned.fill(
                child: ColoredBox(
                  color: _error
                      ? backgroundColor
                      : Color(
                          _presentation?.color(_initial) ??
                              backgroundColor.toARGB32(),
                        ),
                  child: LayoutBuilder(
                    builder: (context, constraints) => SingleChildScrollView(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: constraints.maxHeight,
                        ),
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.all(32),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (!_error &&
                                    _presentation?.validAt(DateTime.now()) ==
                                        true &&
                                    _presentation?.image(
                                          _initial,
                                          MediaQuery.orientationOf(context) ==
                                              Orientation.landscape,
                                        ) !=
                                        null)
                                  Image.memory(
                                    _presentation!.image(
                                      _initial,
                                      MediaQuery.orientationOf(context) ==
                                          Orientation.landscape,
                                    )!,
                                    fit: BoxFit.contain,
                                    height: constraints.maxHeight * 0.55,
                                    cacheWidth: 1440,
                                    errorBuilder: (_, _, _) => Image.asset(
                                      'assets/logo.png',
                                      height: 72,
                                    ),
                                  )
                                else
                                  Image.asset('assets/logo.png', height: 72),
                                const SizedBox(height: 32),
                                if (_loading)
                                  const CircularProgressIndicator(
                                    color: accentColor,
                                  )
                                else ...[
                                  const Icon(
                                    Icons.wifi_off,
                                    size: 48,
                                    color: accentColor,
                                  ),
                                  const SizedBox(height: 16),
                                  const Text(
                                    'Не удалось загрузить страницу',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  const Text(
                                    'Проверьте подключение и попробуйте снова',
                                    textAlign: TextAlign.center,
                                  ),
                                  const SizedBox(height: 24),
                                  FilledButton(
                                    onPressed: () =>
                                        _channel?.invokeMethod<void>('retry'),
                                    child: const Text('Повторить'),
                                  ),
                                ],
                                const SizedBox(height: 24),
                                const Text(
                                  'v$appVersion',
                                  style: TextStyle(color: Colors.grey),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
