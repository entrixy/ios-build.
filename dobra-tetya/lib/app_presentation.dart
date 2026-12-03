import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

const presentationHosts = {
  'app.xn--80abi4blna6hcs.xn--p1ai',
  'xn--80abi4blna6hcs.xn--p1ai',
};

bool presentationUrlAllowed(Uri uri) =>
    uri.scheme == 'https' &&
    presentationHosts.contains(uri.host) &&
    uri.userInfo.isEmpty &&
    (!uri.hasPort || uri.port == 443) &&
    uri.path.startsWith('/uploads/app-splash/') &&
    !uri.pathSegments.contains('..') &&
    uri.query.isEmpty &&
    uri.fragment.isEmpty;

class AppPresentation {
  final Map<String, dynamic> manifest;
  final Map<String, Uint8List> images;
  AppPresentation(this.manifest, this.images);
  bool validAt(DateTime now) {
    final until = manifest['valid_until'];
    return until == null ||
        (until is String && DateTime.tryParse(until)?.isAfter(now) == true);
  }

  Map<String, dynamic> screen(bool initial) {
    final value = manifest[initial ? 'launch' : 'transition'];
    return value is Map ? Map<String, dynamic>.from(value) : {};
  }

  Uint8List? image(bool initial, bool landscape) {
    final config = screen(initial);
    final key = landscape
        ? config['landscape_url'] ?? config['image_url']
        : config['image_url'];
    return images[key];
  }

  int color(bool initial) {
    final value = screen(initial)['background'];
    return value is String && RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(value)
        ? int.parse('ff${value.substring(1)}', radix: 16)
        : 0xFFFBE6E3;
  }
}

class PresentationStore {
  final Directory directory;
  PresentationStore(this.directory);
  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 4);
  void close() => _client.close(force: true);
  static const maxBytes = 2 * 1024 * 1024;
  Future<Uint8List> _get(Uri uri, int maximum) async {
    final request = await _client
        .getUrl(uri)
        .timeout(const Duration(seconds: 4));
    request.followRedirects = false;
    final response = await request.close().timeout(const Duration(seconds: 4));
    if (response.statusCode != 200 || response.contentLength > maximum) {
      await response.listen((_) {}).cancel();
      throw const FormatException('presentation response');
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(const Duration(seconds: 4))) {
      if (builder.length + chunk.length > maximum) {
        throw const FormatException('presentation size');
      }
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  AppPresentation _decode(String data) {
    final value = jsonDecode(data) as Map<String, dynamic>;
    if (value['schema'] != 1) {
      throw const FormatException('presentation schema');
    }
    final images = <String, Uint8List>{};
    for (final item in (value.remove('cached_images') as Map? ?? {}).entries) {
      if (item.key is! String ||
          item.value is! String ||
          !presentationUrlAllowed(Uri.parse(item.key))) {
        continue;
      }
      final bytes = base64Decode(item.value);
      if (bytes.length > maxBytes) throw const FormatException('cached size');
      images[item.key] = bytes;
    }
    return AppPresentation(value, images);
  }

  Future<AppPresentation?> cached() async {
    try {
      final file = File('${directory.path}/presentation.json');
      if (await file.length() > 12 * 1024 * 1024) return null;
      final value = _decode(await file.readAsString());
      return value.validAt(DateTime.now()) ? value : null;
    } catch (_) {
      return null;
    }
  }

  Future<AppPresentation?> refresh() async {
    for (final host in presentationHosts) {
      try {
        final manifest = jsonDecode(
          utf8.decode(
            await _get(Uri.https(host, '/ajax/app_presentation.php'), 16384),
          ),
        ) as Map<String, dynamic>;
        if (manifest['schema'] != 1 || manifest.containsKey('cached_images')) {
          throw const FormatException('schema');
        }
        final previous = await cached();
        final revision = manifest['revision'];
        if (revision is String &&
            revision.isNotEmpty &&
            previous?.manifest['revision'] == revision) {
          return previous;
        }
        final images = <String, Uint8List>{};
        for (final name in ['launch', 'transition']) {
          final screen = manifest[name];
          if (screen == null) continue;
          if (screen is! Map) throw const FormatException('screen');
          for (final field in ['image_url', 'landscape_url']) {
            final url = screen[field];
            if (url == null) continue;
            if (url is! String || !presentationUrlAllowed(Uri.parse(url))) {
              throw const FormatException('image url');
            }
            if (!images.containsKey(url)) {
              images[url] = await _get(Uri.parse(url), maxBytes);
            }
          }
        }
        final result = AppPresentation(manifest, images);
        if (!result.validAt(DateTime.now())) {
          throw const FormatException('expired');
        }
        await directory.create(recursive: true);
        final cache = {
          ...manifest,
          'cached_images': images.map(
            (key, value) => MapEntry(key, base64Encode(value)),
          ),
        };
        final temp = File('${directory.path}/presentation.tmp');
        await temp.writeAsString(jsonEncode(cache), flush: true);
        await temp.rename('${directory.path}/presentation.json');
        return result;
      } catch (_) {
        /* A bad response must not replace the last usable cached theme. */
      }
    }
    return null;
  }
}
