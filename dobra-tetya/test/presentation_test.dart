import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:dobra_tetya/app_presentation.dart';

void main() {
  test(
    'Remote art is HTTPS, exact own host and dedicated public image path',
    () {
      expect(
        presentationUrlAllowed(
          Uri.parse(
            'https://app.xn--80abi4blna6hcs.xn--p1ai/uploads/app-splash/winter.png',
          ),
        ),
        true,
      );
      for (final value in [
        'https://evil.test/uploads/app-splash/a.png',
        'http://app.xn--80abi4blna6hcs.xn--p1ai/uploads/app-splash/a.png',
        'https://user@app.xn--80abi4blna6hcs.xn--p1ai/uploads/app-splash/a.png',
        'https://app.xn--80abi4blna6hcs.xn--p1ai:444/uploads/app-splash/a.png',
        'https://app.xn--80abi4blna6hcs.xn--p1ai/docs/checks/photo.png',
      ]) {
        expect(presentationUrlAllowed(Uri.parse(value)), false, reason: value);
      }
    },
  );
  test(
    'Expired or malformed cached art falls back to bundled wordmark',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'dt-presentation-test-',
      );
      final store = PresentationStore(directory);
      try {
        final file = File('${directory.path}/presentation.json');
        expect(await store.cached(), isNull);
        await file.writeAsString('broken');
        expect(await store.cached(), isNull);
        await file.writeAsString(
          jsonEncode({'schema': 1, 'valid_until': '2000-01-01T00:00:00Z'}),
        );
        expect(await store.cached(), isNull);
        await file.writeAsString(
          jsonEncode({
            'schema': 1,
            'launch': {'background': '#1ba08c'},
            'cached_images': {},
          }),
        );
        final theme = await store.cached();
        expect(theme, isNotNull);
        expect(theme!.color(true), 0xff1ba08c);
        expect(theme.image(true, false), isNull);
        expect(theme.color(false), 0xfffbe6e3);
      } finally {
        store.close();
        await directory.delete(recursive: true);
      }
    },
  );
}
