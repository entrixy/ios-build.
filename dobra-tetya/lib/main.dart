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
  bool _loading = true;
  bool _error = false;
  bool _canGoBack = false;

  void _created(int id) {
    final channel = MethodChannel('ru.tyotya.ios/webview/$id');
    _channel = channel;
    channel.setMethodCallHandler((call) async {
      if (!mounted) return;
      if (call.method == 'state') {
        final state = Map<String, dynamic>.from(call.arguments as Map);
        setState(() {
          _loading = state['loading'] == true;
          _error = state['error'] == true;
          _canGoBack = state['canGoBack'] == true;
        });
      }
    });
    // Native view waits until the event listener exists (no initial-event race).
    channel.invokeMethod<void>('start');
  }

  @override
  void dispose() {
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
            if (_loading || _error)
              Positioned.fill(
                child: ColoredBox(
                  color: backgroundColor,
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
