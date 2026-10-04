import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xiaxia_app/features/reading/reading_api.dart';
import 'package:xiaxia_app/features/reading/reading_models.dart';

import '../test_support.dart';

void main() {
  test('book model preserves AI readiness and server retryability', () {
    final book = ReadingBook.fromJson({
      'id': 'pending-book',
      'title': '待整理书',
      'text_index_status': 'failed',
      'text_index_retryable': false,
      'publication_ready': true,
    }, Uri.parse('https://xiaxia-reading-house.onrender.com'));

    expect(book.textIndexStatus, ReadingTextIndexStatus.failed);
    expect(book.textIndexRetryable, isFalse);
    expect(book.publicationReady, isTrue);
  });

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
    'WebView bootstrap assertion is sent as an encoded POST body only',
    () async {
      final harness = await createHarness();
      final requests = <http.Request>[];
      final client = HttpReadingApiClient(
        connectionRepository: harness.repository,
        httpClient: MockClient((request) async {
          requests.add(request);
          if (request.url.path == '/v1/reading/session') {
            return http.Response(
              jsonEncode({'assertion': 'short-lived.assertion-token'}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          throw StateError('Unexpected endpoint ${request.url.path}');
        }),
      );

      final body = await client.createWebViewBootstrapBody();

      expect(utf8.decode(body), 'assertion=short-lived.assertion-token');
      expect(requests.single.url.query, isEmpty);
      expect(requests.single.headers['authorization'], 'Bearer test-token');
      expect(requests.single.url.path, '/v1/reading/session');
    },
  );

  test('upload streams EPUB and delete uses the same human session', () async {
    final harness = await createHarness();
    final tempDir = await Directory.systemTemp.createTemp('reading-phase-b-');
    addTearDown(() => tempDir.delete(recursive: true));
    final file = File('${tempDir.path}/sample.epub');
    await file.writeAsBytes([1, 2, 3, 4]);
    final requests = <http.Request>[];
    final client = HttpReadingApiClient(
      connectionRepository: harness.repository,
      httpClient: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/v1/reading/session') {
          return http.Response(
            jsonEncode({'assertion': 'short-lived'}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/app/bootstrap') {
          return http.Response(
            '{"status":"ok"}',
            200,
            headers: {'set-cookie': 'session=human-session; HttpOnly; Secure'},
          );
        }
        if (request.url.path == '/api/books' && request.method == 'POST') {
          expect(request.headers['cookie'], 'session=human-session');
          expect(request.headers['authorization'], isNull);
          expect(request.body, contains('sample.epub'));
          return http.Response(
            jsonEncode({
              'book': {'id': 'uploaded-book', 'title': 'sample.epub'},
            }),
            201,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/books/uploaded-book' &&
            request.method == 'DELETE') {
          expect(request.headers['cookie'], 'session=human-session');
          return http.Response('{"deleted":true}', 200);
        }
        throw StateError('Unexpected endpoint ${request.url.path}');
      }),
    );

    final book = await client.uploadBook(
      path: file.path,
      filename: 'sample.epub',
    );
    await client.deleteBook(book.id);

    expect(book.id, 'uploaded-book');
    expect(requests.where((request) => request.method == 'POST').length, 3);
    expect(requests.last.method, 'DELETE');
  });

  test(
    'preparation uses the human Reading session and existing endpoint',
    () async {
      final harness = await createHarness();
      final requests = <http.Request>[];
      final client = HttpReadingApiClient(
        connectionRepository: harness.repository,
        httpClient: MockClient((request) async {
          requests.add(request);
          if (request.url.path == '/v1/reading/session') {
            return http.Response(
              jsonEncode({'assertion': 'short-lived'}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (request.url.path == '/api/app/bootstrap') {
            return http.Response(
              '{"status":"ok"}',
              200,
              headers: {
                'set-cookie': 'session=human-session; HttpOnly; Secure',
              },
            );
          }
          if (request.url.path == '/api/books/book-1/text-index') {
            expect(request.method, 'POST');
            expect(request.headers['cookie'], 'session=human-session');
            expect(request.headers['authorization'], isNull);
            return http.Response('{"book":{"text_index_status":"ready"}}', 200);
          }
          throw StateError('Unexpected endpoint ${request.url.path}');
        }),
      );

      await client.prepareTextIndex('book-1');
      expect(
        requests.map((request) => request.url.path),
        contains('/api/books/book-1/text-index'),
      );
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
