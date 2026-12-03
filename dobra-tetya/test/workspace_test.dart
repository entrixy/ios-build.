import 'package:dobra_tetya/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const codec = StandardMethodCodec();
  String? nativeChannel;
  final methods = <String>[];

  setUp(() {
    methods.clear();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ru.tyotya/child-vault'), (call) async => null,
    );
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform_views,
      (call) async {
        if (call.method == 'create') {
          final args = call.arguments as Map;
          nativeChannel = 'ru.tyotya.ios/webview/${args['id']}';
          binding.defaultBinaryMessenger.setMockMethodCallHandler(
            MethodChannel(nativeChannel!),
            (call) async {
              if (call.method != 'presentationCachePath') methods.add(call.method);
              return null;
            },
          );
        }
        return null;
      },
    );
  });
  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform_views,
      null,
    );
    if (nativeChannel != null) {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(nativeChannel!),
        null,
      );
    }
  });

  Future<void> state(WidgetTester tester, Map<String, bool> data) async {
    binding.channelBuffers.push(
      nativeChannel!,
      codec.encodeMethodCall(MethodCall('state', data)),
      (_) {},
    );
    await tester.pump();
  }

  testWidgets('Starts native view after listener, keeps brand while loading', (
    tester,
  ) async {
    await tester.pumpWidget(const DobraTetya());
    await tester.pump();
    expect(methods, ['start']);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('v1.1.44'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets(
    'Failure offers retry, success removes overlay without recreating WK view',
    (tester) async {
      await tester.pumpWidget(const DobraTetya());
      await tester.pump();
      final originalChannel = nativeChannel;
      await state(tester, {
        'loading': false,
        'error': true,
        'canGoBack': false,
      });
      expect(find.text('Не удалось загрузить страницу'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.tap(find.text('Повторить'));
      expect(methods, ['start', 'retry']);
      await state(tester, {
        'loading': false,
        'error': false,
        'canGoBack': true,
      });
      expect(find.text('Повторить'), findsNothing);
      expect(nativeChannel, originalChannel);
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
  testWidgets('No native toolbar crowds website or misrepresents tracking', (
    tester,
  ) async {
    await tester.pumpWidget(const DobraTetya());
    await tester.pump();
    expect(find.byType(AppBar), findsNothing);
    expect(find.text('Геолокация выключена'), findsNothing);
    await state(tester, {
      'loading': false,
      'error': false,
      'canGoBack': false,
      'tracking': true,
    });
    expect(find.byType(AppBar), findsNothing);
    expect(find.byTooltip('Настройки приложения'), findsNothing);
    expect(find.byType(UiKitView), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  testWidgets('Retry remains reachable in landscape with large system text', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(844, 390);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(const DobraTetya());
    await tester.pump();
    await state(tester, {'loading': false, 'error': true, 'canGoBack': false});
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Повторить'));
    await tester.pump();
    await tester.tap(find.text('Повторить'));
    expect(methods.last, 'retry');
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
