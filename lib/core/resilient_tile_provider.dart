import 'dart:async';
import 'dart:collection';
import 'dart:convert' show utf8;
import 'dart:io';
import 'dart:ui';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// Tile provider tuned for mobile networks that are fast on paper but slow or
/// flaky for one specific tile host.
///
/// Why this replaces flutter_map's default [NetworkTileProvider]:
///
/// * The default uses `RetryClient`, which retries a failed/rate-limited tile
///   several times with exponential backoff before ever trying the fallback.
///   On a phone that turns a 500 ms failure into a multi-second blank map.
/// * No timeout is applied to a request, so a black-holed connection (common
///   when IPv6 is advertised but not routed) can leave tiles loading for ages.
/// * `fallbackUrl` on the default image provider disables Flutter's image
///   cache, so every revisit re-downloads tiles.
///
/// This provider gives every tile:
///   1. a short memory + disk cache check (instant on revisits / app restart),
///   2. a hedged primary request with a strict timeout,
///   3. an automatic fallback URL (usually OSM) if the primary is slow/fails,
///   4. a circuit breaker that skips a dead primary for 60 s after 3 failures.
class ResilientTileProvider extends TileProvider {
  ResilientTileProvider({
    String? cacheDirectory,
    Duration primaryTimeout = const Duration(seconds: 4),
    Duration fallbackTimeout = const Duration(seconds: 6),
    Duration hedgeDelay = const Duration(milliseconds: 1800),
    Duration primaryCooldown = const Duration(seconds: 60),
    http.Client? client,
    super.headers,
  })  : _primaryTimeout = primaryTimeout,
        _fallbackTimeout = fallbackTimeout,
        _hedgeDelay = hedgeDelay,
        _primaryCooldown = primaryCooldown,
        _cache = _TileCache(cacheDirectory),
        _client = client ??
            IOClient(
              HttpClient()
                ..connectionTimeout = primaryTimeout
                ..idleTimeout = const Duration(seconds: 20)
                ..maxConnectionsPerHost = 16
                ..autoUncompress = true,
            );

  final Duration _primaryTimeout;
  final Duration _fallbackTimeout;
  final Duration _hedgeDelay;
  final Duration _primaryCooldown;
  final _TileCache _cache;
  final http.Client _client;
  final Map<String, Completer<void>> _inFlight = <String, Completer<void>>{};

  int _primaryFailures = 0;
  DateTime? _primaryDownUntil;

  bool get _primarySkipped {
    final until = _primaryDownUntil;
    return until != null && DateTime.now().isBefore(until);
  }

  void _recordPrimary(bool ok) {
    if (ok) {
      _primaryFailures = 0;
      _primaryDownUntil = null;
      return;
    }
    _primaryFailures++;
    if (_primaryFailures >= 3) {
      _primaryDownUntil = DateTime.now().add(_primaryCooldown);
    }
  }

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    final primary = getTileUrl(coordinates, options);
    final fallback = getTileFallbackUrl(coordinates, options);
    return _ResilientTileImageProvider(
      url: primary,
      load: () => _loadBytes(primary, fallback),
      startedLoading: () {
        _inFlight[primary] = Completer<void>();
      },
      finishedLoading: () {
        final pending = _inFlight.remove(primary);
        if (pending != null && !pending.isCompleted) pending.complete();
      },
    );
  }

  @visibleForTesting
  Future<Uint8List?> debugLoad(String primary, String? fallback) =>
      _loadBytes(primary, fallback);

  Future<Uint8List?> _loadBytes(String primary, String? fallback) async {
    final cachedPrimary = await _cache.get(primary);
    if (cachedPrimary != null) return cachedPrimary;

    Uint8List? bytes;
    if (fallback != null && _primarySkipped) {
      // The primary host is in timeout/rate-limit jail. Cache under the URL that
      // actually served the bytes: a later Google recovery can then prefer a
      // fresh Google tile, while a still-broken primary gets the fallback tile
      // instantly from the disk cache.
      final cachedFallback = await _cache.get(fallback);
      if (cachedFallback != null) return cachedFallback;
      bytes = await _fetchOne(fallback, _fallbackTimeout);
      if (bytes == null) {
        bytes = await _fetchOne(primary, _primaryTimeout);
        _recordPrimary(bytes != null);
      }
    } else if (fallback == null) {
      bytes = await _fetchOne(primary, _primaryTimeout);
      _recordPrimary(bytes != null);
    } else {
      bytes = await _fetchHedged(primary, fallback);
    }

    return bytes;
  }

  /// Races the primary against a delayed fallback.
  ///
  /// A quick primary wins without ever touching the fallback. If the primary
  /// is slower than [_hedgeDelay] the fallback starts in parallel, so the first
  /// tile appears in a couple of seconds instead of waiting for a full timeout.
  Future<Uint8List?> _fetchHedged(String primary, String fallback) {
    final completer = Completer<Uint8List?>();
    Timer? hedge;

    var primaryDone = false;
    var primaryFailed = false;
    var fallbackStarted = false;
    var fallbackDone = false;
    Uint8List? fallbackBytes;

    void finish(Uint8List? bytes) {
      if (!completer.isCompleted) completer.complete(bytes);
    }

    void startFallback() {
      if (fallbackStarted || completer.isCompleted) return;
      fallbackStarted = true;
      Future<Uint8List?>(() async {
        final cached = await _cache.get(fallback);
        if (cached != null) return cached;
        return _fetchOne(fallback, _fallbackTimeout);
      }).then((bytes) {
        fallbackDone = true;
        fallbackBytes = bytes;
        if (bytes != null) {
          finish(bytes);
        } else if (primaryDone && primaryFailed) {
          finish(null);
        }
      });
    }

    _fetchOne(primary, _primaryTimeout).then((bytes) {
      primaryDone = true;
      _recordPrimary(bytes != null);
      hedge?.cancel();
      if (bytes != null) {
        finish(bytes);
      } else {
        primaryFailed = true;
        if (fallbackDone) {
          finish(fallbackBytes);
        } else {
          startFallback();
        }
      }
    });

    hedge = Timer(_hedgeDelay, () {
      if (!completer.isCompleted) startFallback();
    });

    return completer.future;
  }

  Future<Uint8List?> _fetchOne(String url, Duration timeout) async {
    try {
      final response = await _client
          .get(Uri.parse(url), headers: headers)
          .timeout(timeout);
      if (response.statusCode == 200 && _looksLikeImage(response.bodyBytes)) {
        final bytes = response.bodyBytes;
        await _cache.put(url, bytes);
        return bytes;
      }
    } catch (_) {
      // Timeout, DNS, TLS, socket, or an unexpected response body. The caller
      // decides whether to try the fallback or surface a tile error.
    }
    return null;
  }

  /// Guards against a tile host that answers 200 with an HTML error page.
  bool _looksLikeImage(Uint8List b) {
    if (b.length < 12) return false;
    // PNG
    if (b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47) {
      return true;
    }
    // JPEG
    if (b[0] == 0xFF && b[1] == 0xD8) return true;
    // WebP: "RIFF" .... "WEBP"
    if (b[0] == 0x52 &&
        b[1] == 0x49 &&
        b[2] == 0x46 &&
        b[3] == 0x46 &&
        b[8] == 0x57 &&
        b[9] == 0x45 &&
        b[10] == 0x42 &&
        b[11] == 0x50) {
      return true;
    }
    return false;
  }

  @override
  void dispose() {
    _client.close();
    super.dispose();
  }
}

/// A tile image keyed only by its primary URL, so Flutter's image cache works
/// even though the bytes may have arrived through the fallback URL. The stock
/// `MapNetworkImageProvider` disables caching whenever a fallback is present.
class _ResilientTileImageProvider
    extends ImageProvider<_ResilientTileImageProvider> {
  const _ResilientTileImageProvider({
    required this.url,
    required this.load,
    required this.startedLoading,
    required this.finishedLoading,
  });

  final String url;
  final Future<Uint8List?> Function() load;
  final void Function() startedLoading;
  final void Function() finishedLoading;

  @override
  Future<_ResilientTileImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) =>
      SynchronousFuture<_ResilientTileImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    _ResilientTileImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _load(key, decode),
      scale: 1,
      debugLabel: url,
    );
  }

  Future<Codec> _load(
    _ResilientTileImageProvider key,
    ImageDecoderCallback decode,
  ) async {
    key.startedLoading();
    Uint8List? bytes;
    try {
      bytes = await key.load();
    } finally {
      key.finishedLoading();
    }
    if (bytes == null || bytes.isEmpty) {
      throw Exception('Tile unavailable: ${key.url}');
    }
    final buffer = await ImmutableBuffer.fromUint8List(bytes);
    return decode(buffer);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is _ResilientTileImageProvider && other.url == url);

  @override
  int get hashCode => url.hashCode;
}

/// Small LRU memory cache backed by an on-disk cache in the app's cache dir.
///
/// The disk layer is what makes reopening the app or panning back to a visited
/// area instant even when the mobile network is having a bad moment.
class _TileCache {
  _TileCache(String? cacheDirectory)
      : _root = cacheDirectory == null
            ? null
            : Directory('$cacheDirectory/map_tiles');

  final Directory? _root;
  final LinkedHashMap<String, Uint8List> _memory =
      LinkedHashMap<String, Uint8List>();

  static const int _maxMemoryTiles = 180;

  Future<Uint8List?> get(String url) async {
    final hit = _memory.remove(url);
    if (hit != null) {
      _memory[url] = hit;
      return hit;
    }

    final root = _root;
    if (root == null) return null;
    try {
      final file = _file(root, url);
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        if (bytes.isNotEmpty) {
          _putMemory(url, bytes);
          return bytes;
        }
      }
    } catch (_) {
      // Cache is an optimisation; a read failure must never break the map.
    }
    return null;
  }

  Future<void> put(String url, Uint8List bytes) async {
    _putMemory(url, bytes);

    final root = _root;
    if (root == null) return;
    try {
      await root.create(recursive: true);
      await _file(root, url).writeAsBytes(bytes, flush: false);
    } catch (_) {
      // Disk full / permission / race: memory cache still holds this tile.
    }
  }

  void _putMemory(String url, Uint8List bytes) {
    _memory.remove(url);
    _memory[url] = bytes;
    while (_memory.length > _maxMemoryTiles) {
      _memory.remove(_memory.keys.first);
    }
  }

  File _file(Directory root, String url) {
    final name = md5.convert(utf8.encode(url)).toString();
    return File('${root.path}/$name.tile');
  }
}
