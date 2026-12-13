import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../core/config/core_connection_repository.dart';
import 'reading_models.dart';

enum ReadingFailureKind { authentication, unavailable }

class ReadingApiException implements Exception {
  const ReadingApiException(this.kind);

  final ReadingFailureKind kind;
}

abstract interface class ReadingApi {
  Future<bool> checkHealth();
  Future<void> authenticate();
  Future<List<ReadingBook>> listBooks();
  Future<Uint8List> fetchCover(Uri uri);
}

class HttpReadingApiClient implements ReadingApi {
  HttpReadingApiClient({
    required CoreConnectionRepository connectionRepository,
    http.Client? httpClient,
    Uri? readingBaseUri,
    this.timeout = const Duration(seconds: 12),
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

  @override
  Future<List<ReadingBook>> listBooks() async {
    final response = await _authenticatedGet(
      readingBaseUri.resolve('/api/books'),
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
    final response = await _authenticatedGet(uri);
    if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
      throw const ReadingApiException(ReadingFailureKind.unavailable);
    }
    return response.bodyBytes;
  }

  Future<http.Response> _authenticatedGet(Uri uri) async {
    if (uri.origin != readingBaseUri.origin) {
      throw const ReadingApiException(ReadingFailureKind.unavailable);
    }
    if (_sessionCookie == null) await authenticate();
    var response = await _getWithSession(uri);
    if (response.statusCode == 401) {
      _sessionCookie = null;
      await authenticate();
      response = await _getWithSession(uri);
      if (response.statusCode == 401) {
        _sessionCookie = null;
        throw const ReadingApiException(ReadingFailureKind.authentication);
      }
    }
    return response;
  }

  Future<http.Response> _getWithSession(Uri uri) async {
    try {
      final response = await _httpClient
          .get(uri, headers: {'Accept': '*/*', 'Cookie': ?_sessionCookie})
          .timeout(timeout);
      _captureSessionCookie(response);
      return response;
    } on Exception {
      throw const ReadingApiException(ReadingFailureKind.unavailable);
    }
  }

  void _captureSessionCookie(http.Response response) {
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
