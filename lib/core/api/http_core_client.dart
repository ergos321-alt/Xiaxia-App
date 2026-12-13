import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/core_connection_config.dart';
import 'core_client.dart';
import 'core_contract_adapter.dart';
import 'core_models.dart';

class HttpCoreClient implements CoreClient {
  HttpCoreClient({
    required CoreConnectionConfig config,
    required CoreContractAdapter adapter,
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 100),
  }) : _config = config,
       _adapter = adapter,
       _httpClient = httpClient ?? http.Client();

  final CoreConnectionConfig _config;
  final CoreContractAdapter _adapter;
  final http.Client _httpClient;
  final Duration timeout;

  @override
  Future<CoreChatReply> sendChat(CoreChatRequest request) async {
    final baseUrl = _config.baseUrl;
    if (baseUrl == null || _config.bearerToken.isEmpty) {
      throw const CoreClientException(
        CoreFailureKind.missingConfiguration,
        '请先完成 Core 连接配置。',
      );
    }

    try {
      final response = await _httpClient
          .post(
            _adapter.chatUri(baseUrl),
            headers: {
              'Authorization': 'Bearer ${_config.bearerToken}',
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode(_adapter.encodeRequest(request)),
          )
          .timeout(timeout);

      final modelFailure = _modelFailure(response);
      if (modelFailure != null) throw modelFailure;
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw CoreClientException(
          CoreFailureKind.authentication,
          'Core 拒绝了当前访问凭证。',
          statusCode: response.statusCode,
        );
      }
      if (response.statusCode == 422) {
        throw const CoreClientException(
          CoreFailureKind.invalidRequest,
          '这条消息没有被 Core 接受，请修改后再试。',
          statusCode: 422,
        );
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw CoreClientException(
          CoreFailureKind.unavailable,
          '暂时无法连接 Xiaxia Core。',
          statusCode: response.statusCode,
        );
      }

      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Response root is not an object');
      }
      final reply = _adapter.decodeReply(decoded);
      _validateActualModel(request.modelProfile, reply, response);
      final headerRequestId = _nonBlankHeader(response, 'x-request-id');
      if (headerRequestId != null && headerRequestId != reply.requestId) {
        throw const FormatException('Request ID header/body mismatch');
      }
      return reply.copyWith(
        diagnostics: CoreReplyDiagnostics(
          httpStatus: response.statusCode,
          headerRequestId: headerRequestId,
          modelProfile: _nonBlankHeader(response, 'x-model-profile'),
          provider: _nonBlankHeader(response, 'x-model-provider'),
          model: _nonBlankHeader(response, 'x-model'),
          memoryRetrievedCount: int.tryParse(
            _nonBlankHeader(response, 'x-memory-retrieved-count') ?? '',
          ),
          memoryDegraded:
              _nonBlankHeader(response, 'x-memory-degraded')?.toLowerCase() ==
              'true',
        ),
      );
    } on TimeoutException {
      throw const CoreClientException(
        CoreFailureKind.timeout,
        'Core 回应超时，可以稍后重试。',
      );
    } on CoreClientException {
      rethrow;
    } on FormatException {
      throw const CoreClientException(
        CoreFailureKind.malformedResponse,
        'Core 返回了当前 App 无法识别的内容。',
      );
    } on http.ClientException {
      throw const CoreClientException(
        CoreFailureKind.unavailable,
        '暂时无法连接 Xiaxia Core。',
      );
    } catch (_) {
      throw const CoreClientException(CoreFailureKind.unexpected, '连接出现了意外问题。');
    }
  }

  @override
  Future<void> registerSharedConversation(String conversationId) async {
    final baseUrl = _configuredBaseUrl();
    try {
      final response = await _httpClient
          .post(
            _adapter.sharedConversationUri(baseUrl),
            headers: _authorizedHeaders,
            body: jsonEncode({'conversation_id': conversationId}),
          )
          .timeout(timeout);
      _decodeProtectedJson(response);
    } on TimeoutException {
      throw const CoreClientException(
        CoreFailureKind.timeout,
        'Core 回应超时，可以稍后再试。',
      );
    } on CoreClientException {
      rethrow;
    } on FormatException {
      throw const CoreClientException(
        CoreFailureKind.malformedResponse,
        'Core 返回了当前 App 无法识别的内容。',
      );
    } on http.ClientException {
      throw const CoreClientException(
        CoreFailureKind.unavailable,
        '暂时无法连接 Xiaxia Core。',
      );
    }
  }

  @override
  Future<List<CoreProactiveMessage>> fetchProactiveMessages(
    String conversationId, {
    int afterId = 0,
  }) async {
    final baseUrl = _configuredBaseUrl();
    try {
      final response = await _httpClient
          .get(
            _adapter.proactiveMessagesUri(baseUrl, conversationId, afterId),
            headers: _authorizedHeaders,
          )
          .timeout(timeout);
      return _adapter.decodeProactiveMessages(_decodeProtectedJson(response));
    } on TimeoutException {
      throw const CoreClientException(
        CoreFailureKind.timeout,
        'Core 回应超时，可以稍后再试。',
      );
    } on CoreClientException {
      rethrow;
    } on FormatException {
      throw const CoreClientException(
        CoreFailureKind.malformedResponse,
        'Core 返回了当前 App 无法识别的内容。',
      );
    } on http.ClientException {
      throw const CoreClientException(
        CoreFailureKind.unavailable,
        '暂时无法连接 Xiaxia Core。',
      );
    }
  }

  @override
  Future<LifeRuntimeStatusSnapshot> fetchLifeStatus() async {
    final baseUrl = _configuredBaseUrl();
    try {
      final response = await _httpClient
          .get(_adapter.lifeStatusUri(baseUrl), headers: _authorizedHeaders)
          .timeout(timeout);
      return _adapter.decodeLifeStatus(_decodeProtectedJson(response));
    } on TimeoutException {
      throw const CoreClientException(
        CoreFailureKind.timeout,
        'Core 回应超时，可以稍后再试。',
      );
    } on CoreClientException {
      rethrow;
    } on FormatException {
      throw const CoreClientException(
        CoreFailureKind.malformedResponse,
        'Core 返回了当前 App 无法识别的内容。',
      );
    } on http.ClientException {
      throw const CoreClientException(
        CoreFailureKind.unavailable,
        '暂时无法连接 Xiaxia Core。',
      );
    }
  }

  Uri _configuredBaseUrl() {
    final baseUrl = _config.baseUrl;
    if (baseUrl == null || _config.bearerToken.isEmpty) {
      throw const CoreClientException(
        CoreFailureKind.missingConfiguration,
        '请先完成 Core 连接配置。',
      );
    }
    return baseUrl;
  }

  Map<String, String> get _authorizedHeaders => {
    'Authorization': 'Bearer ${_config.bearerToken}',
    'Content-Type': 'application/json',
    'Accept': 'application/json',
  };

  Map<String, dynamic> _decodeProtectedJson(http.Response response) {
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw CoreClientException(
        CoreFailureKind.authentication,
        'Core 拒绝了当前访问凭证。',
        statusCode: response.statusCode,
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw CoreClientException(
        CoreFailureKind.unavailable,
        '暂时无法连接 Xiaxia Core。',
        statusCode: response.statusCode,
      );
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Response root is not an object');
    }
    return decoded;
  }

  @override
  void close() => _httpClient.close();

  static String? _nonBlankHeader(http.Response response, String name) {
    final value = response.headers[name]?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  static CoreClientException? _modelFailure(http.Response response) {
    final code = _errorCode(response.bodyBytes);
    final kind = switch (code) {
      'missing_credential' => CoreFailureKind.missingModelCredential,
      'provider_unavailable' ||
      'model_unavailable' => CoreFailureKind.modelUnavailable,
      'authentication_failure' => CoreFailureKind.modelAuthentication,
      'rate_limit' => CoreFailureKind.rateLimit,
      'insufficient_credits' => CoreFailureKind.insufficientCredits,
      'upstream_timeout' => CoreFailureKind.timeout,
      'tool_execution_failure' => CoreFailureKind.modelUnavailable,
      _ => null,
    };
    if (kind == null) return null;
    final message = switch (kind) {
      CoreFailureKind.missingModelCredential => '该模型暂未配置，请稍后再试。',
      CoreFailureKind.modelAuthentication => '该模型暂时无法完成鉴权，请稍后再试。',
      CoreFailureKind.rateLimit => '该模型请求较忙，请稍后再试。',
      CoreFailureKind.insufficientCredits => '该模型当前额度不足，请选择其他模型或稍后再试。',
      CoreFailureKind.timeout => '该模型回应超时，可以重试。',
      _ => '该模型当前不可用，可以稍后重试。',
    };
    return CoreClientException(kind, message, statusCode: response.statusCode);
  }

  static String? _errorCode(List<int> bodyBytes) {
    try {
      final decoded = jsonDecode(utf8.decode(bodyBytes));
      if (decoded is! Map<String, dynamic>) return null;
      final detail = decoded['detail'];
      if (detail is! Map<String, dynamic>) return null;
      final code = detail['code'];
      return code is String ? code : null;
    } on FormatException {
      return null;
    }
  }

  static void _validateActualModel(
    ChatModelProfile requested,
    CoreChatReply reply,
    http.Response response,
  ) {
    final headerProfile = _nonBlankHeader(response, 'x-model-profile');
    final headerProvider = _nonBlankHeader(response, 'x-model-provider');
    final headerModel = _nonBlankHeader(response, 'x-model');
    final profile = reply.modelProfile;
    final provider = reply.provider;
    final model = reply.model;
    final metadataMatches =
        profile == requested &&
        provider != null &&
        provider.isNotEmpty &&
        model != null &&
        model.isNotEmpty &&
        (headerProfile == null || headerProfile == requested.id) &&
        (headerProvider == null || headerProvider == provider) &&
        (headerModel == null || headerModel == model);
    if (!metadataMatches) {
      throw CoreClientException(
        CoreFailureKind.modelRoutingMismatch,
        'Core 未确认本轮实际使用的模型，消息没有按所选模型确认。',
        statusCode: response.statusCode,
      );
    }
  }
}
