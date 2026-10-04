import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaxia_app/app/xiaxia_app.dart';
import 'package:xiaxia_app/features/reading/reading_api.dart';
import 'package:xiaxia_app/features/reading/reading_models.dart';

import '../test_support.dart';

void main() {
  testWidgets(
    'Reading House entry opens native bookshelf and Back returns Home',
    (tester) async {
      final api = StubReadingApi(
        books: const [
          ReadingBook(
            id: 'book-1',
            title: '真实书架测试书',
            author: '作者',
            coverUri: null,
            progressPercentage: 42,
          ),
        ],
      );
      final harness = await createHarness(readingApi: api);
      await tester.pumpWidget(
        XiaxiaApp(
          chatController: harness.controller,
          connectionRepository: harness.repository,
          readingController: harness.readingController,
          themeMode: ThemeMode.light,
        ),
      );
      await tester.pump();

      await tester.scrollUntilVisible(
        find.byKey(const Key('open-reading-row')),
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byKey(const Key('open-reading-row')));
      await tester.pumpAndSettle();
      expect(find.text('一起读'), findsOneWidget);
      expect(find.text('真实书架测试书'), findsOneWidget);
      expect(find.text('作者'), findsOneWidget);
      expect(find.text('42%'), findsOneWidget);
      expect(find.byKey(const Key('nav-home')), findsNothing);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('nav-home')), findsOneWidget);
      expect(find.byKey(const Key('nav-chat')), findsOneWidget);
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
    await tester.pump();
    await tester.scrollUntilVisible(
      find.byKey(const Key('open-reading-row')),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('open-reading-row')));
    await tester.pumpAndSettle();
    expect(find.text('Reading House 暂时不可用'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('书架还空着，之后可以从 Reading House 添加书籍。'), findsOneWidget);
  });
}

class WakeThenReadyReadingApi implements ReadingApi {
  int checks = 0;

  @override
  Future<bool> checkHealth() async => ++checks > 1;

  @override
  Future<void> authenticate() async {}

  @override
  Future<List<ReadingBook>> listBooks() async => const [];

  @override
  Future<Uint8List> fetchCover(Uri uri) async => Uint8List(0);
}
