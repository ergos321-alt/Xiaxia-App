import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../core/config/core_connection_repository.dart';
import 'reading_models.dart';

enum ReadingFailureKind { authentication, unavailable }

typedef ReadingUploadProgress = void Function(int sent, int total);

class ReadingApiException implements Exception {
  const ReadingApiException(this.kind, {this.retryable, this.message});

  final ReadingFailureKind kind;
  final bool? retryable;
  final String? message;
}

abstract interface class ReadingApi {
  Future<bool> checkHealth();
  Future<void> authenticate();
  Future<Uint8List> createWebViewBootstrapBody();
  Future<List<ReadingBook>> listBooks();
  Future<Uint8List> fetchCover(Uri uri);
  Future<ReadingBook> uploadBook({
    required String path,
    required String filename,
    ReadingUploadProgress? onProgress,
  });
  Future<void> prepareTextIndex(String id);
  Future<void> deleteBook(String id);
  Uri readerUri(String bookId);
}

class HttpReadingApiClient implements ReadingApi {
  HttpReadingApiClient({
    required CoreConnectionRepository connectionRepository,
    http.Client? httpClient,
    Uri? readingBaseUri,
    this.timeout = const Duration(seconds: 12),
    this.uploadTimeout = const Duration(minutes: 3),
    this.preparationTimeout = const Duration(minutes: 2),
  }) : readingBaseUri = readingBaseUri ?? productionReadingBaseUri,
       _connectionRepository = connectionRepository,
       _httpClient = httpClient ?? http.Client() {
    if (this.readingBaseUri.scheme != 'https') {
      throw ArgumentError.value(
        this.readingBaseUri,
        'readingBaseUri',
        'HTTPS required',
      );
    }
  }

  static final productionReadingBaseUri = Uri.parse(
    'https://xiaxia-reading-house.onrender.com',
  );

  final CoreConnectionRepository _connectionRepository;
  final http.Client _httpClient;
  final Uri readingBaseUri;
  final Duration timeout;
  final Duration uploadTimeout;
  final Duration preparationTimeout;
  String? _sessionCookie;

  @override
  Future<bool> checkHealth() async {
    try {
      final response = await _httpClient
          .get(
            readingBaseUri.resolve('/health'),
            headers: const {'Accept': 'application/json'},
          )
          .timeout(timeout);
      if (response.statusCode != 200) return false;
      final contentType = response.headers['content-type'] ?? '';
      if (!contentType.toLowerCase().contains('application/json')) return false;
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      return decoded is Map<String, dynamic> && decoded['status'] == 'ok';
    } on Exception {
      return false;
    }
  }

  @override
  Future<void> authenticate() async {
    final assertion = await _createAssertion();
    try {
      final bootstrapResponse = await _httpClient
          .post(
            readingBaseUri.resolve('/api/app/bootstrap'),
            headers: const {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode({'assertion': assertion}),
          )
          .timeout(timeout);
      _captureSessionCookie(bootstrapResponse);
      if (bootstrapResponse.statusCode == 401 ||
          bootstrapResponse.statusCode == 403) {
        throw const ReadingApiException(ReadingFailureKind.authentication);
      }
      if (bootstrapResponse.statusCode != 200 || _sessionCookie == null) {
        throw const ReadingApiException(ReadingFailureKind.unavailable);
      }
    } on ReadingApiException {
      rethrow;
    } on Exception {
      throw const ReadingApiException(ReadingFailureKind.unavailable);
    }
  }

  Future<String> _createAssertion() async {
    final config = await _connectionRepository.load();
    final coreBaseUri = config.baseUrl;
    if (coreBaseUri == null || config.bearerToken.isEmpty) {
      throw const ReadingApiException(ReadingFailureKind.authentication);
    }
    try {
      final assertionResponse = await _httpClient
          .post(
            coreBaseUri.resolve('/v1/reading/session'),
            headers: {
              'Authorization': 'Bearer ${config.bearerToken}',
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: '{}',
          )
          .timeout(timeout);
      if (assertionResponse.statusCode == 401 ||
          assertionResponse.statusCode == 403) {
        throw const ReadingApiException(ReadingFailureKind.authentication);
      }
      if (assertionResponse.statusCode != 200) {
        throw const ReadingApiException(ReadingFailureKind.unavailable);
      }
      final assertionJson = _decodeObject(assertionResponse);
      final assertion = assertionJson['assertion'];
      if (assertion is! String || assertion.isEmpty) {
        throw const ReadingApiException(ReadingFailureKind.unavailable);
      }
      return assertion;
    } on ReadingApiException {
      rethrow;
    } on Exception {
      throw const ReadingApiException(ReadingFailureKind.unavailable);
    }
  }

  @override
  Future<Uint8List> createWebViewBootstrapBody() async {
    final assertion = await _createAssertion();
    return Uint8List.fromList(
      utf8.encode('assertion=${Uri.encodeQueryComponent(assertion)}'),
    );
  }

  @override
  Future<List<ReadingBook>> listBooks() async {
    final response = await _authenticatedRequest(
      () => _httpClient.get(
        readingBaseUri.resolve('/api/books'),
        headers: {'Accept': 'application/json', 'Cookie': ?_sessionCookie},
      ),
    );
    if (response.statusCode != 200) {
      throw const ReadingApiException(ReadingFailureKind.unavailable);
    }
    try {
      final body = _decodeObject(response);
      final values = body['books'];
      if (values is! List) throw const FormatException('Missing books');
      return values
          .map((value) {
            if (value is! Map<String, dynamic>) {
              throw const FormatException('Malformed book');
            }
            return ReadingBook.fromJson(value, readingBaseUri);
          })
          .toList(growable: false);
    } on FormatException {
      throw const ReadingApiException(ReadingFailureKind.unavailable);
    }
  }

  @override
  Future<Uint8List> fetchCover(Uri uri) async {
    if (uri.origin != readingBaseUri.origin) {
      throw const ReadingApiException(ReadingFailureKind.unavailable);
    }
    final response = await _authenticatedRequest(
      () => _httpClient.get(
        uri,
        headers: {'Accept': '*/*', 'Cookie': ?_sessionCookie},
      ),
    );
    if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
      throw const ReadingApiException(ReadingFailureKind.unavailable);
    }
    return response.bodyBytes;
  }

  @override
  Future<ReadingBook> uploadBook({
    required String path,
    required String filename,
    ReadingUploadProgress? onProgress,
  }) async {
    final uri = readingBaseUri.resolve('/api/books');
    final response = await _authenticatedRequest(
      () => _sendUpload(uri, path, filename, onProgress),
      requestTimeout: uploadTimeout,
    );
    if (response.statusCode != 201) {
      throw const ReadingApiException(ReadingFailureKind.unavailable);
    }
    final book = _decodeObject(response)['book'];
    if (book is! Map<String, dynamic>) {
      throw const ReadingApiException(ReadingFailureKind.unavailable);
    }
    try {
      return ReadingBook.fromJson(book, readingBaseUri);
    } on FormatException {
      throw const ReadingApiException(ReadingFailureKind.unavailable);
    }
  }

  Future<http.Response> _sendUpload(
    Uri uri,
    String path,
    String filename,
    ReadingUploadProgress? onProgress,
  ) async {
    try {
      final file = File(path);
      final total = await file.length();
      var sent = 0;
      final stream = file.openRead().transform(
        StreamTransformer<List<int>, List<int>>.fromHandlers(
          handleData: (chunk, sink) {
            sent += chunk.length;
            onProgress?.call(sent, total);
            sink.add(chunk);
          },
        ),
      );
      final request = http.MultipartRequest('POST', uri)
        ..headers['Accept'] = 'application/json'
        ..files.add(
          http.MultipartFile('file', stream, total, filename: filename),
        );
      if (_sessionCookie case final cookie?) {
        request.headers['Cookie'] = cookie;
      }
      final response = await _httpClient.send(request).timeout(uploadTimeout);
      _captureSessionCookie(response);
      return await http.Response.fromStream(response).timeout(uploadTimeout);
    } on ReadingApiException {
      rethrow;
    } on Exception {
      throw const ReadingApiException(ReadingFailureKind.unavailable);
    }
  }

  @override
  Future<void> deleteBook(String id) async {
    final response = await _authenticatedRequest(
      () => _httpClient.delete(
        readingBaseUri.resolve('/api/books/${Uri.encodeComponent(id)}'),
        headers: {'Accept': 'application/json', 'Cookie': ?_sessionCookie},
      ),
    );
    if (response.statusCode != 200 ||
        _decodeObject(response)['deleted'] != true) {
      throw const ReadingApiException(ReadingFailureKind.unavailable);
    }
  }

  @override
  Future<void> prepareTextIndex(String id) async {
    final response = await _authenticatedRequest(
      () => _httpClient.post(
        readingBaseUri.resolve(
          '/api/books/${Uri.encodeComponent(id)}/text-index',
        ),
        headers: {'Accept': 'application/json', 'Cookie': ?_sessionCookie},
      ),
      requestTimeout: preparationTimeout,
    );
    if (response.statusCode == 200) return;
    bool? retryable;
    String? message;
    try {
      final body = _decodeObject(response);
      retryable = body['retryable'] is bool ? body['retryable'] as bool : null;
      message = body['message'] is String ? body['message'] as String : null;
    } on FormatException {
      // Keep provider HTML and other non-JSON responses out of the UI.
    }
    throw ReadingApiException(
      ReadingFailureKind.unavailable,
      retryable: retryable,
      message: message,
    );
  }

  @override
  Uri readerUri(String bookId) =>
      readingBaseUri.resolve('/reader/${Uri.encodeComponent(bookId)}');

  Future<http.Response> _authenticatedRequest(
    Future<http.Response> Function() request, {
    Duration? requestTimeout,
  }) async {
    try {
      if (_sessionCookie == null) await authenticate();
      var response = await request().timeout(requestTimeout ?? timeout);
      _captureSessionCookie(response);
      if (response.statusCode == 401) {
        _sessionCookie = null;
        await authenticate();
        response = await request().timeout(requestTimeout ?? timeout);
        _captureSessionCookie(response);
        if (response.statusCode == 401) {
          _sessionCookie = null;
          throw const ReadingApiException(ReadingFailureKind.authentication);
        }
      }
      return response;
    } on ReadingApiException {
      rethrow;
    } on Exception {
      throw const ReadingApiException(ReadingFailureKind.unavailable);
    }
  }

  void _captureSessionCookie(http.BaseResponse response) {
    final header = response.headers['set-cookie'];
    if (header == null) return;
    final cookie = header.split(';').first.trim();
    if (cookie.startsWith('session=') && cookie.length > 'session='.length) {
      _sessionCookie = cookie;
    }
  }

  static Map<String, dynamic> _decodeObject(http.Response response) {
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return decoded;
  }
}
