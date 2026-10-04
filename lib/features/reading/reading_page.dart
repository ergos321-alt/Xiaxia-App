import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'reading_controller.dart';
import 'reading_models.dart';
import 'reader_page.dart';

class ReadingUploadFile {
  const ReadingUploadFile({required this.path, required this.filename});

  final String path;
  final String filename;
}

typedef ReadingEpubPicker = Future<ReadingUploadFile?> Function();

class ReadingPage extends StatefulWidget {
  const ReadingPage({
    super.key,
    required this.controller,
    this.epubPicker,
    this.readerWebViewBuilder,
  });

  final ReadingController controller;
  final ReadingEpubPicker? epubPicker;
  final ReadingWebViewBuilder? readerWebViewBuilder;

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

  Future<void> _pickAndUpload() async {
    try {
      final file = await (widget.epubPicker ?? _pickEpub)();
      if (!mounted || file == null) return;
      final uploaded = await widget.controller.uploadBook(
        path: file.path,
        filename: file.filename,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            uploaded
                ? '已添加到书架'
                : widget.controller.operationError ?? '上传失败，请稍后重试。',
          ),
        ),
      );
    } on Exception {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('暂时无法选择这本 EPUB。')));
    }
  }

  static Future<ReadingUploadFile?> _pickEpub() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['epub'],
      allowMultiple: false,
      withData: false,
    );
    if (result == null || result.files.isEmpty) return null;
    final file = result.files.single;
    final path = file.path;
    if (path == null ||
        path.isEmpty ||
        file.extension?.toLowerCase() != 'epub') {
      throw const FormatException('A local EPUB file is required');
    }
    return ReadingUploadFile(path: path, filename: file.name);
  }

  Future<void> _confirmDelete(ReadingBook book) async {
    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('从书架删除？'),
        content: Text('“${book.title}”及其 Reading House 文件会被删除，无法撤销。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (!mounted || shouldDelete != true) return;
    final deleted = await widget.controller.deleteBook(book.id);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          deleted ? '已从书架删除' : widget.controller.operationError ?? '暂时无法删除这本书。',
        ),
      ),
    );
  }

  Future<void> _prepareTextIndex(ReadingBook book) async {
    final messenger = ScaffoldMessenger.of(context);
    final completed = await widget.controller.prepareTextIndex(book.id);
    if (!mounted || completed) return;
    final message = widget.controller.operationError;
    if (message != null) {
      messenger.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('一起读'),
        actions: [
          IconButton(
            key: const Key('reading-upload'),
            tooltip: '上传 EPUB',
            onPressed: widget.controller.isUploading ? null : _pickAndUpload,
            icon: const Icon(Icons.file_upload_outlined),
          ),
        ],
      ),
      body: AnimatedBuilder(
        animation: widget.controller,
        builder: (context, _) => Column(
          children: [
            if (widget.controller.isUploading)
              LinearProgressIndicator(value: widget.controller.uploadProgress),
            Expanded(child: _body(context, widget.controller)),
          ],
        ),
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
            isPreparing: controller.isPreparingTextIndex(
              controller.books[index].id,
            ),
            onPrepare: () => _prepareTextIndex(controller.books[index]),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ReaderPage(
                  controller: controller,
                  book: controller.books[index],
                  webViewBuilder: widget.readerWebViewBuilder,
                ),
              ),
            ),
            onDelete: () => _confirmDelete(controller.books[index]),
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
  const _BookCard({
    required this.book,
    required this.loadCover,
    required this.isPreparing,
    required this.onPrepare,
    required this.onTap,
    required this.onDelete,
  });

  final ReadingBook book;
  final Future<Uint8List> Function(Uri) loadCover;
  final bool isPreparing;
  final VoidCallback onPrepare;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('open-book-${book.id}'),
        onTap: onTap,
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
                    if (book.textIndexStatus case final status
                        when status != ReadingTextIndexStatus.ready) ...[
                      const SizedBox(height: 8),
                      Text(switch ((status, isPreparing)) {
                        (_, true) => '夏夏正在整理…',
                        (ReadingTextIndexStatus.pending, _) => '正文尚未整理',
                        (ReadingTextIndexStatus.processing, _) => '夏夏正在整理…',
                        (ReadingTextIndexStatus.failed, _) => '夏夏暂时还不能完整读取这本书',
                        _ => '',
                      }, style: Theme.of(context).textTheme.bodySmall),
                      if (status == ReadingTextIndexStatus.pending ||
                          (status == ReadingTextIndexStatus.failed &&
                              book.textIndexRetryable))
                        TextButton(
                          key: Key('prepare-book-${book.id}'),
                          onPressed: isPreparing ? null : onPrepare,
                          child: Text(
                            status == ReadingTextIndexStatus.pending
                                ? '让夏夏整理'
                                : '重新整理',
                          ),
                        ),
                    ],
                  ],
                ),
              ),
              PopupMenuButton<String>(
                key: Key('manage-book-${book.id}'),
                tooltip: '管理书籍',
                onSelected: (value) {
                  if (value == 'delete') onDelete();
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'delete', child: Text('删除这本书')),
                ],
                icon: const Icon(Icons.more_vert),
              ),
            ],
          ),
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
