import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xiaxia_app/features/reading/reading_api.dart';

import '../test_support.dart';

void main() {
  test(
    '401 performs one Core re-bootstrap then retries direct Reading API once',
    () async {
      final harness = await createHarness();
      var coreAssertions = 0;
      var bootstraps = 0;
      var bookReads = 0;
      final requests = <http.Request>[];
      final client = HttpReadingApiClient(
        connectionRepository: harness.repository,
        httpClient: MockClient((request) async {
          requests.add(request);
          if (request.url.path == '/v1/reading/session') {
            coreAssertions++;
            return http.Response(
              jsonEncode({'assertion': 'short-lived-$coreAssertions'}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (request.url.path == '/api/app/bootstrap') {
            bootstraps++;
            return http.Response(
              '{"status":"ok"}',
              200,
              headers: {
                'content-type': 'application/json',
                'set-cookie':
                    'session=human-session; HttpOnly; Secure; SameSite=Strict',
              },
            );
          }
          if (request.url.path == '/api/books') {
            bookReads++;
            if (bookReads == 1) {
              return http.Response('{"error":"unauthorized"}', 401);
            }
            return http.Response(
              jsonEncode({
                'books': [
                  {
                    'id': 'shared-book',
                    'title': '共享书',
                    'author': '作者',
                    'cover_url': '/api/books/shared-book/assets/cover.jpg',
                    'progress_percentage': 12.5,
                  },
                ],
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          throw StateError('Unexpected endpoint ${request.url.path}');
        }),
      );

      await client.authenticate();
      final books = await client.listBooks();

      expect(coreAssertions, 2);
      expect(bootstraps, 2);
      expect(bookReads, 2);
      expect(books.single.title, '共享书');
      expect(
        books.single.coverUri?.origin,
        'https://xiaxia-reading-house.onrender.com',
      );
      final coreRequest = requests.firstWhere(
        (request) => request.url.path == '/v1/reading/session',
      );
      expect(coreRequest.headers['authorization'], 'Bearer test-token');
      final readingRequest = requests.firstWhere(
        (request) => request.url.path == '/api/app/bootstrap',
      );
      expect(readingRequest.headers.containsKey('authorization'), isFalse);
      final bookRequest = requests.last;
      expect(bookRequest.headers['cookie'], 'session=human-session');
      expect(bookRequest.headers.containsKey('authorization'), isFalse);
    },
  );

  test(
    'health treats provider HTML as waking rather than displaying it',
    () async {
      final harness = await createHarness();
      final client = HttpReadingApiClient(
        connectionRepository: harness.repository,
        httpClient: MockClient(
          (_) async => http.Response(
            '<html>service waking</html>',
            200,
            headers: {'content-type': 'text/html'},
          ),
        ),
      );

      expect(await client.checkHealth(), isFalse);
    },
  );
}
