import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jetlag_app/services/api_cache.dart';

void main() {
  group('CachingHttpClient', () {
    test('serves repeated identical requests from cache', () async {
      var calls = 0;
      final inner = MockClient((req) async {
        calls++;
        return http.Response(
          jsonEncode({
            'elements': [
              {'type': 'node', 'id': 1, 'lat': 1.0, 'lon': 2.0},
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final client = CachingHttpClient(inner, cache: ApiCache());
      final uri = Uri.parse('https://example.com/api?data=abc');

      final first = await client.get(uri);
      final second = await client.get(uri);
      expect(calls, 1);
      expect(second.body, first.body);
      expect(second.headers['x-api-cache'], 'hit');

      await client.get(Uri.parse('https://example.com/api?data=other'));
      expect(calls, 2);
    });

    test('does not cache errors, remarks or empty result sets', () async {
      var calls = 0;
      final bodies = <http.Response>[
        http.Response('busy', 429),
        http.Response(
          '{"elements":[{"id":1}],"remark":"runtime error: timeout"}',
          200,
          headers: {'content-type': 'application/json'},
        ),
        http.Response(
          '{"elements":[]}',
          200,
          headers: {'content-type': 'application/json'},
        ),
      ];
      final inner = MockClient((req) async => bodies[calls++]);
      final client = CachingHttpClient(inner, cache: ApiCache());
      final uri = Uri.parse('https://example.com/api');

      for (var i = 0; i < bodies.length; i++) {
        await client.get(uri);
      }
      expect(calls, 3);
    });

    test('caches POST requests per body and expires after ttl', () async {
      var calls = 0;
      var now = DateTime(2026, 1, 1);
      final cache = ApiCache(
        ttl: const Duration(days: 1),
        now: () => now,
      );
      final inner = MockClient((req) async {
        calls++;
        return http.Response(
          '[{"lat":"1","lon":"2"}]',
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final client = CachingHttpClient(inner, cache: cache);
      final uri = Uri.parse('https://example.com/post');

      await client.post(uri, body: 'data=a');
      await client.post(uri, body: 'data=a');
      expect(calls, 1);
      await client.post(uri, body: 'data=b');
      expect(calls, 2);

      now = now.add(const Duration(days: 2));
      await client.post(uri, body: 'data=a');
      expect(calls, 3);
    });
  });
}
