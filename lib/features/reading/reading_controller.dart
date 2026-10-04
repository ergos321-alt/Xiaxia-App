import 'dart:async';

import 'package:flutter/foundation.dart';

import 'reading_api.dart';
import 'reading_models.dart';

enum ReadingState {
  waking,
  authenticating,
  loadingBooks,
  loaded,
  unavailable,
  authenticationRequired,
}

class ReadingController extends ChangeNotifier {
  ReadingController({
    required ReadingApi api,
    Future<void> Function(Duration)? wait,
    this.wakeDelays = const [
      Duration.zero,
      Duration(seconds: 2),
      Duration(seconds: 4),
      Duration(seconds: 7),
      Duration(seconds: 10),
      Duration(seconds: 10),
      Duration(seconds: 10),
    ],
  }) : _api = api,
       _wait = wait ?? Future<void>.delayed;

  final ReadingApi _api;
  final Future<void> Function(Duration) _wait;
  final List<Duration> wakeDelays;
  int _generation = 0;
  ReadingState state = ReadingState.waking;
  List<ReadingBook> books = const [];
  bool isUploading = false;
  double? uploadProgress;
  String? operationError;
  final Set<String> _preparingBookIds = {};

  bool isPreparingTextIndex(String bookId) =>
      _preparingBookIds.contains(bookId);

  Future<void> enter() async {
    final generation = ++_generation;
    state = ReadingState.waking;
    books = const [];
    notifyListeners();

    var awake = false;
    for (final delay in wakeDelays) {
      if (delay > Duration.zero) await _wait(delay);
      if (generation != _generation) return;
      var healthy = false;
      try {
        healthy = await _api.checkHealth();
      } catch (_) {
        healthy = false;
      }
      if (healthy) {
        awake = true;
        break;
      }
    }
    if (generation != _generation) return;
    if (!awake) {
      state = ReadingState.unavailable;
      notifyListeners();
      return;
    }

    state = ReadingState.authenticating;
    notifyListeners();
    try {
      await _api.authenticate();
      if (generation != _generation) return;
      state = ReadingState.loadingBooks;
      notifyListeners();
      books = await _api.listBooks();
      if (generation != _generation) return;
      state = ReadingState.loaded;
    } on ReadingApiException catch (error) {
      if (generation != _generation) return;
      state = error.kind == ReadingFailureKind.authentication
          ? ReadingState.authenticationRequired
          : ReadingState.unavailable;
    } catch (_) {
      if (generation != _generation) return;
      state = ReadingState.unavailable;
    }
    notifyListeners();
  }

  Future<void> retry() => enter();

  Uri readerUri(String bookId) => _api.readerUri(bookId);

  Future<Uint8List> createWebViewBootstrapBody() =>
      _api.createWebViewBootstrapBody();

  Future<bool> uploadBook({
    required String path,
    required String filename,
  }) async {
    if (isUploading) return false;
    isUploading = true;
    uploadProgress = 0;
    operationError = null;
    notifyListeners();
    var uploadCompleted = false;
    try {
      await _api.uploadBook(
        path: path,
        filename: filename,
        onProgress: (sent, total) {
          if (total <= 0) return;
          uploadProgress = (sent / total).clamp(0, 1).toDouble();
          notifyListeners();
        },
      );
      uploadCompleted = true;
      books = await _api.listBooks();
      return true;
    } on Exception {
      operationError = uploadCompleted
          ? '上传已完成，但书架刷新失败；返回书架后可重试刷新。'
          : '这本 EPUB 暂时没有上架成功，请稍后重试。';
      return false;
    } finally {
      isUploading = false;
      uploadProgress = null;
      notifyListeners();
    }
  }

  Future<bool> deleteBook(String id) async {
    operationError = null;
    try {
      await _api.deleteBook(id);
      books = await _api.listBooks();
      notifyListeners();
      return true;
    } on Exception {
      operationError = '暂时无法删除这本书，请确认网络后重试。';
      notifyListeners();
      return false;
    }
  }

  Future<bool> prepareTextIndex(String id) async {
    if (!_preparingBookIds.add(id)) return false;
    operationError = null;
    notifyListeners();
    var completed = false;
    try {
      await _api.prepareTextIndex(id);
      completed = true;
    } on ReadingApiException catch (error) {
      operationError = error.message ?? '暂时无法整理这本书。';
    } on Exception {
      operationError = '暂时无法整理这本书。';
    }
    try {
      books = await _api.listBooks();
    } on Exception {
      operationError ??= '整理请求已发送，但书架状态暂时无法刷新。';
      completed = false;
    } finally {
      _preparingBookIds.remove(id);
      notifyListeners();
    }
    return completed;
  }

  Future<void> cancel() async {
    _generation++;
  }

  Future<Uint8List> loadCover(Uri uri) => _api.fetchCover(uri);
}
