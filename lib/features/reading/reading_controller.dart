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

  Future<void> cancel() async {
    _generation++;
  }

  Future<Uint8List> loadCover(Uri uri) => _api.fetchCover(uri);
}
