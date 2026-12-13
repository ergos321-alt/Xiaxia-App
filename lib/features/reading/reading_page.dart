import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'reading_controller.dart';
import 'reading_models.dart';

class ReadingPage extends StatefulWidget {
  const ReadingPage({super.key, required this.controller});

  final ReadingController controller;

  @override
  State<ReadingPage> createState() => _ReadingPageState();
}

class _ReadingPageState extends State<ReadingPage> {
  @override
  void initState() {
    super.initState();
    widget.controller.enter();
  }

  @override
  void dispose() {
    widget.controller.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('一起读')),
      body: AnimatedBuilder(
        animation: widget.controller,
        builder: (context, _) => _body(context, widget.controller),
      ),
    );
  }

  Widget _body(BuildContext context, ReadingController controller) {
    switch (controller.state) {
      case ReadingState.waking:
      case ReadingState.authenticating:
      case ReadingState.loadingBooks:
        final message = switch (controller.state) {
          ReadingState.waking => 'Reading House 正在醒来…',
          ReadingState.authenticating => '正在安全连接 Reading House…',
          _ => '正在打开书架…',
        };
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 18),
              Text(message),
            ],
          ),
        );
      case ReadingState.unavailable:
        return _failure(
          context,
          title: 'Reading House 暂时不可用',
          detail: '小屋还没有准备好，请稍后重试。',
          onRetry: controller.retry,
        );
      case ReadingState.authenticationRequired:
        return _failure(
          context,
          title: '暂时无法验证 Xiaxia App',
          detail: '请检查 App 的 Core 连接设置后重试。',
          onRetry: controller.retry,
        );
      case ReadingState.loaded:
        if (controller.books.isEmpty) {
          return const Center(child: Text('书架还空着，之后可以从 Reading House 添加书籍。'));
        }
        return ListView.separated(
          padding: const EdgeInsets.all(16),
          itemCount: controller.books.length,
          separatorBuilder: (_, _) => const SizedBox(height: 12),
          itemBuilder: (context, index) => _BookCard(
            book: controller.books[index],
            loadCover: controller.loadCover,
          ),
        );
    }
  }

  Widget _failure(
    BuildContext context, {
    required String title,
    required String detail,
    required Future<void> Function() onRetry,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(detail, textAlign: TextAlign.center),
            const SizedBox(height: 18),
            FilledButton(onPressed: onRetry, child: const Text('重试')),
          ],
        ),
      ),
    );
  }
}

class _BookCard extends StatelessWidget {
  const _BookCard({required this.book, required this.loadCover});

  final ReadingBook book;
  final Future<Uint8List> Function(Uri) loadCover;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            SizedBox(
              width: 74,
              height: 104,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: book.coverUri == null
                    ? _coverPlaceholder(context)
                    : FutureBuilder<Uint8List>(
                        future: loadCover(book.coverUri!),
                        builder: (context, snapshot) {
                          if (snapshot.hasData) {
                            return Image.memory(
                              snapshot.data!,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) =>
                                  _coverPlaceholder(context),
                            );
                          }
                          return _coverPlaceholder(context);
                        },
                      ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    book.title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if (book.author?.isNotEmpty == true) ...[
                    const SizedBox(height: 4),
                    Text(
                      book.author!,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ],
                  if (book.progressPercentage case final progress?) ...[
                    const SizedBox(height: 12),
                    LinearProgressIndicator(value: progress / 100),
                    const SizedBox(height: 4),
                    Text(
                      '${progress.toStringAsFixed(0)}%',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _coverPlaceholder(BuildContext context) => ColoredBox(
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    child: Icon(
      Icons.menu_book_outlined,
      color: Theme.of(context).colorScheme.primary,
    ),
  );
}
