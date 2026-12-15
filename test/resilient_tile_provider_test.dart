import 'package:fake_gps/core/resilient_tile_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

List<int> _png(int tag) => <int>[
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
      tag & 0xFF, 0, 0, 0,
    ];

void main() {
  test('primary is used without touching fallback when it is fast', () async {
    final primaryBytes = _png(1);
    final fallbackBytes = _png(2);
    final hosts = <String>[];

    final provider = ResilientTileProvider(
      primaryTimeout: const Duration(milliseconds: 500),
      fallbackTimeout: const Duration(milliseconds: 500),
      hedgeDelay: const Duration(milliseconds: 40),
      client: MockClient((request) async {
        hosts.add(request.url.host);
        if (request.url.host == 'primary.test') {
          return http.Response.bytes(primaryBytes, 200);
        }
        return http.Response.bytes(fallbackBytes, 200);
      }),
    );

    final result = await provider.debugLoad(
      'https://primary.test/tile',
      'https://fallback.test/tile',
    );

    expect(result, primaryBytes);
    expect(hosts, <String>['primary.test']);
    provider.dispose();
  });

  test('slow primary is hedged by the fallback instead of waiting for timeout',
      () async {
    final primaryBytes = _png(1);
    final fallbackBytes = _png(2);
    final hosts = <String>[];

    final provider = ResilientTileProvider(
      primaryTimeout: const Duration(seconds: 2),
      fallbackTimeout: const Duration(milliseconds: 500),
      hedgeDelay: const Duration(milliseconds: 30),
      client: MockClient((request) async {
        hosts.add(request.url.host);
        if (request.url.host == 'primary.test') {
          await Future<void>.delayed(const Duration(seconds: 1));
          return http.Response.bytes(primaryBytes, 200);
        }
        return http.Response.bytes(fallbackBytes, 200);
      }),
    );

    final watch = Stopwatch()..start();
    final result = await provider.debugLoad(
      'https://primary.test/tile',
      'https://fallback.test/tile',
    );
    watch.stop();

    expect(result, fallbackBytes);
    expect(hosts, contains('fallback.test'));
    expect(watch.elapsedMilliseconds, lessThan(800));
    provider.dispose();
  });

  test('memory cache prevents duplicate network requests', () async {
    final primaryBytes = _png(1);
    var calls = 0;

    final provider = ResilientTileProvider(
      primaryTimeout: const Duration(milliseconds: 200),
      fallbackTimeout: const Duration(milliseconds: 200),
      hedgeDelay: const Duration(milliseconds: 50),
      client: MockClient((request) async {
        calls++;
        return http.Response.bytes(primaryBytes, 200);
      }),
    );

    final first = await provider.debugLoad(
      'https://primary.test/cached',
      'https://fallback.test/cached',
    );
    expect(first, primaryBytes);
    expect(calls, 1);

    final second = await provider.debugLoad(
      'https://primary.test/cached',
      'https://fallback.test/cached',
    );
    expect(second, primaryBytes);
    expect(calls, 1);
    provider.dispose();
  });
}
