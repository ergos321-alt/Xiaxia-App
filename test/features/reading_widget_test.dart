import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaxia_app/app/xiaxia_app.dart';
import 'package:xiaxia_app/features/reading/reading_api.dart';
import 'package:xiaxia_app/features/reading/reading_models.dart';
import 'package:xiaxia_app/features/reading/reading_page.dart';
import 'package:xiaxia_app/features/reading/reader_page.dart';

import '../test_support.dart';

void main() {
  test('annotations overview reuses the existing same-origin reader route', () {
    final readerUri = Uri.parse(
      'https://xiaxia-reading-house.onrender.com/reader/book-1',
    );
    expect(
      ReaderPage.annotationsOverviewUriFor(readerUri),
      Uri.parse(
        'https://xiaxia-reading-house.onrender.com/reader/book-1/annotations',
      ),
    );
  });

  testWidgets(
    'book opens the shared reader URL and Back returns through bookshelf to Home',
    (tester) async {
      final api = StubReadingApi(books: [sampleBook]);
      final harness = await createHarness(readingApi: api);
      Uri? readerUri;
      Future<Uint8List>? bootstrapBody;

      await tester.pumpWidget(
        XiaxiaApp(
          chatController: harness.controller,
          connectionRepository: harness.repository,
          readingController: harness.readingController,
          readingWebViewBuilder: (context, uri, createBody, onClose) {
            readerUri = uri;
            bootstrapBody ??= createBody();
            return TextButton(
              onPressed: onClose,
              child: Text('reader surface ${uri.path}'),
            );
          },
          themeMode: ThemeMode.light,
        ),
      );
      await tester.openReadingHouse();
      expect(find.text('真实书架测试书'), findsOneWidget);
      expect(find.text('作者'), findsOneWidget);
      expect(find.text('42%'), findsOneWidget);

      await tester.tap(find.byKey(const Key('open-book-book-1')));
      await tester.pumpAndSettle();
      expect(find.text('reader surface /reader/book-1'), findsOneWidget);
      expect(readerUri?.origin, 'https://xiaxia-reading-house.onrender.com');
      expect(readerUri?.path, '/reader/book-1');
      expect(readerUri?.query, isEmpty);
      expect(readerUri?.toString(), isNot(contains('assertion')));
      expect(
        utf8.decode(await bootstrapBody!),
        'assertion=widget-test-assertion',
      );
      expect(find.byKey(const Key('nav-home')), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('真实书架测试书'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('nav-home')), findsOneWidget);
    },
  );

  testWidgets('upload picker submits and refreshes the real bookshelf model', (
    tester,
  ) async {
    final api = StubReadingApi();
    final harness = await createHarness(readingApi: api);
    await tester.pumpWidget(
      MaterialApp(
        home: ReadingPage(
          controller: harness.readingController,
          epubPicker: () async => const ReadingUploadFile(
            path: '/tmp/temporary.epub',
            filename: 'temporary.epub',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reading-upload')));
    await tester.pumpAndSettle();

    expect(find.text('temporary.epub'), findsOneWidget);
    expect(api.books.single.title, 'temporary.epub');
    expect(find.text('已添加到书架'), findsOneWidget);
    expect(find.text('让夏夏整理'), findsOneWidget);
  });

  testWidgets('pending upload is readable and exposes manual preparation', (
    tester,
  ) async {
    final book = ReadingBook(
      id: 'pending-1',
      title: '待整理书',
      author: null,
      coverUri: null,
      progressPercentage: 0,
      textIndexStatus: ReadingTextIndexStatus.pending,
      publicationReady: true,
    );
    final api = StubReadingApi(books: [book]);
    final harness = await createHarness(readingApi: api);
    await tester.pumpWidget(
      MaterialApp(home: ReadingPage(controller: harness.readingController)),
    );
    await tester.pumpAndSettle();

    expect(find.text('让夏夏整理'), findsOneWidget);
    expect(find.byKey(const Key('open-book-pending-1')), findsOneWidget);
    await tester.tap(find.byKey(const Key('prepare-book-pending-1')));
    await tester.pumpAndSettle();
    expect(find.text('让夏夏整理'), findsNothing);
    expect(api.books.single.textIndexStatus, ReadingTextIndexStatus.ready);
  });

  testWidgets('processing is status-only and mapping failure has no retry', (
    tester,
  ) async {
    final api = StubReadingApi(
      books: [
        const ReadingBook(
          id: 'processing-1',
          title: '处理中',
          author: null,
          coverUri: null,
          progressPercentage: 0,
          textIndexStatus: ReadingTextIndexStatus.processing,
          publicationReady: true,
        ),
        const ReadingBook(
          id: 'mapping-failed',
          title: '不可重试',
          author: null,
          coverUri: null,
          progressPercentage: 0,
          textIndexStatus: ReadingTextIndexStatus.failed,
          textIndexRetryable: false,
          publicationReady: true,
        ),
        const ReadingBook(
          id: 'retryable-failed',
          title: '可重试',
          author: null,
          coverUri: null,
          progressPercentage: 0,
          textIndexStatus: ReadingTextIndexStatus.failed,
          textIndexRetryable: true,
          publicationReady: true,
        ),
        const ReadingBook(
          id: 'ready-1',
          title: '已整理',
          author: null,
          coverUri: null,
          progressPercentage: 0,
          textIndexStatus: ReadingTextIndexStatus.ready,
          publicationReady: true,
        ),
      ],
    );
    final harness = await createHarness(readingApi: api);
    await tester.pumpWidget(
      MaterialApp(home: ReadingPage(controller: harness.readingController)),
    );
    await tester.pumpAndSettle();

    expect(find.text('夏夏正在整理…'), findsOneWidget);
    expect(find.byKey(const Key('prepare-book-processing-1')), findsNothing);
    expect(find.byKey(const Key('prepare-book-mapping-failed')), findsNothing);
    expect(find.text('重新整理'), findsOneWidget);
    expect(find.byKey(const Key('prepare-book-ready-1')), findsNothing);
    expect(find.byKey(const Key('open-book-processing-1')), findsOneWidget);
    expect(find.byKey(const Key('open-book-mapping-failed')), findsOneWidget);
  });

  testWidgets(
    'upload failure stays native and leaves the bookshelf unchanged',
    (tester) async {
      final api = StubReadingApi(failUpload: true);
      final harness = await createHarness(readingApi: api);
      await tester.pumpWidget(
        MaterialApp(
          home: ReadingPage(
            controller: harness.readingController,
            epubPicker: () async => const ReadingUploadFile(
              path: '/tmp/broken.epub',
              filename: 'broken.epub',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('reading-upload')));
      await tester.pumpAndSettle();

      expect(api.books, isEmpty);
      expect(find.text('这本 EPUB 暂时没有上架成功，请稍后重试。'), findsOneWidget);
    },
  );

  testWidgets(
    'delete requires explicit confirmation and refreshes after approval',
    (tester) async {
      final api = StubReadingApi(books: [sampleBook]);
      final harness = await createHarness(readingApi: api);
      await tester.pumpWidget(
        MaterialApp(home: ReadingPage(controller: harness.readingController)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('manage-book-book-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除这本书'));
      await tester.pumpAndSettle();
      expect(find.text('从书架删除？'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(api.deletedIds, isEmpty);
      expect(find.text('真实书架测试书'), findsOneWidget);

      await tester.tap(find.byKey(const Key('manage-book-book-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除这本书'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除').last);
      await tester.pumpAndSettle();
      expect(api.deletedIds, ['book-1']);
      expect(find.text('真实书架测试书'), findsNothing);
    },
  );

  testWidgets('wake state is native and retry reaches the empty bookshelf', (
    tester,
  ) async {
    final api = WakeThenReadyReadingApi();
    final harness = await createHarness(readingApi: api);
    await tester.pumpWidget(
      XiaxiaApp(
        chatController: harness.controller,
        connectionRepository: harness.repository,
        readingController: harness.readingController,
        themeMode: ThemeMode.light,
      ),
    );
    await tester.openReadingHouse();
    expect(find.text('Reading House 暂时不可用'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('书架还空着，之后可以从 Reading House 添加书籍。'), findsOneWidget);
  });
}

const sampleBook = ReadingBook(
  id: 'book-1',
  title: '真实书架测试书',
  author: '作者',
  coverUri: null,
  progressPercentage: 42,
);

extension on WidgetTester {
  Future<void> openReadingHouse() async {
    await pump();
    await scrollUntilVisible(
      find.byKey(const Key('open-reading-row')),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tap(find.byKey(const Key('open-reading-row')));
    await pumpAndSettle();
  }
}

class WakeThenReadyReadingApi implements ReadingApi {
  int checks = 0;

  @override
  Future<bool> checkHealth() async => ++checks > 1;

  @override
  Future<void> authenticate() async {}

  @override
  Future<Uint8List> createWebViewBootstrapBody() async => Uint8List(0);

  @override
  Future<List<ReadingBook>> listBooks() async => const [];

  @override
  Future<Uint8List> fetchCover(Uri uri) async => Uint8List(0);

  @override
  Future<ReadingBook> uploadBook({
    required String path,
    required String filename,
    ReadingUploadProgress? onProgress,
  }) async => sampleBook;

  @override
  Future<void> deleteBook(String id) async {}

  @override
  Future<void> prepareTextIndex(String id) async {}

  @override
  Uri readerUri(String bookId) =>
      Uri.parse('https://xiaxia-reading-house.onrender.com/reader/$bookId');
}
