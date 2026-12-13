import 'package:flutter/foundation.dart';

import '../../core/api/core_client.dart';
import '../../core/api/core_models.dart';
import '../../core/config/core_connection_repository.dart';
import '../../core/persistence/conversation_store.dart';
import '../../domain/chat/chat_message.dart';

class ChatController extends ChangeNotifier {
  ChatController({
    required ConversationStore store,
    required CoreConnectionRepository connectionRepository,
    required CoreClientFactory clientFactory,
  }) : _store = store,
       _connectionRepository = connectionRepository,
       _clientFactory = clientFactory;

  final ConversationStore _store;
  final CoreConnectionRepository _connectionRepository;
  final CoreClientFactory _clientFactory;

  final List<ChatMessage> _messages = [];
  String? _coreConversationId;
  bool _sending = false;
  bool _refreshingProactive = false;
  ChatModelProfile _selectedModelProfile = ChatModelProfile.gpt56Sol;
  ChatModelProfile? _inFlightModelProfile;
  ChatModelProfile? _lastActualModelProfile;
  final Map<String, ChatModelProfile> _messageModelProfiles = {};
  String? _errorMessage;
  String? _failedMessageId;
  CoreIntegrationReceipt? _lastIntegrationReceipt;

  List<ChatMessage> get messages => List.unmodifiable(_messages);
  bool get sending => _sending;
  bool get refreshingProactive => _refreshingProactive;
  String? get errorMessage => _errorMessage;
  bool get canRetry => _failedMessageId != null && !_sending;
  bool get canSend => !_sending;
  String? get coreConversationId => _coreConversationId;
  CoreIntegrationReceipt? get lastIntegrationReceipt => _lastIntegrationReceipt;
  ChatModelProfile get selectedModelProfile => _selectedModelProfile;
  ChatModelProfile? get inFlightModelProfile => _inFlightModelProfile;
  ChatModelProfile? get lastActualModelProfile => _lastActualModelProfile;

  Future<void> initialize() async {
    final stored = await _store.load();
    _coreConversationId = stored.coreConversationId;
    _selectedModelProfile = stored.modelProfile;
    _messages
      ..clear()
      ..addAll(stored.messages);
    notifyListeners();
  }

  Future<void> selectModelProfile(ChatModelProfile profile) async {
    if (_selectedModelProfile == profile) return;
    _selectedModelProfile = profile;
    await _persist();
    notifyListeners();
  }

  Future<void> send(String rawText) async {
    final text = rawText.trim();
    if (text.isEmpty || !canSend) return;
    final requestProfile = _selectedModelProfile;

    final message = ChatMessage(
      id: _newId('user'),
      author: ChatAuthor.user,
      text: text,
      timestamp: DateTime.now(),
      deliveryState: DeliveryState.sending,
    );
    _messages.add(message);
    _messageModelProfiles[message.id] = requestProfile;
    _errorMessage = null;
    _failedMessageId = null;
    await _persist();
    notifyListeners();
    await _requestReply(message, requestProfile);
  }

  Future<void> retry() async {
    final failedId = _failedMessageId;
    if (failedId == null || !canSend) return;
    final message = _messages.where((item) => item.id == failedId).firstOrNull;
    if (message == null) return;
    await _requestReply(
      message.copyWith(deliveryState: DeliveryState.sending),
      _messageModelProfiles[failedId] ?? _selectedModelProfile,
    );
  }

  Future<void> refreshProactive() async {
    final conversationId = _coreConversationId;
    if (conversationId == null || _refreshingProactive) return;
    _refreshingProactive = true;
    notifyListeners();

    CoreClient? client;
    try {
      final config = await _connectionRepository.load();
      if (!config.isConfigured) return;
      client = _clientFactory.create(config);
      await client.registerSharedConversation(conversationId);
      final messages = await client.fetchProactiveMessages(
        conversationId,
        afterId: _lastProactiveServerId,
      );
      final knownIds = _messages.map((message) => message.id).toSet();
      for (final message in messages) {
        final localId = 'proactive-${message.id}';
        if (knownIds.add(localId)) {
          _messages.add(
            ChatMessage(
              id: localId,
              author: ChatAuthor.xiaxia,
              text: message.content,
              timestamp: message.createdAt,
            ),
          );
        }
      }
      if (messages.isNotEmpty) {
        _messages.sort((a, b) => a.timestamp.compareTo(b.timestamp));
        await _persist();
      }
    } catch (error) {
      if (kDebugMode) debugPrint('Proactive resume-sync failed: $error');
    } finally {
      client?.close();
      _refreshingProactive = false;
      notifyListeners();
    }
  }

  int get _lastProactiveServerId {
    var latest = 0;
    for (final message in _messages) {
      if (!message.id.startsWith('proactive-')) continue;
      final id = int.tryParse(message.id.substring('proactive-'.length));
      if (id != null && id > latest) latest = id;
    }
    return latest;
  }

  Future<void> _requestReply(
    ChatMessage userMessage,
    ChatModelProfile requestProfile,
  ) async {
    _replace(userMessage.copyWith(deliveryState: DeliveryState.sending));
    _sending = true;
    _inFlightModelProfile = requestProfile;
    _errorMessage = null;
    notifyListeners();

    CoreClient? client;
    try {
      final config = await _connectionRepository.load();
      if (!config.isConfigured) {
        throw const CoreClientException(
          CoreFailureKind.missingConfiguration,
          '请先完成 Core 连接配置。',
        );
      }
      client = _clientFactory.create(config);
      final reply = await client.sendChat(
        CoreChatRequest(
          message: userMessage.text,
          conversationId: _coreConversationId,
          modelProfile: requestProfile,
        ),
      );
      _coreConversationId = reply.conversationId;
      _lastIntegrationReceipt = CoreIntegrationReceipt(
        httpStatus: reply.diagnostics.httpStatus,
        conversationId: reply.conversationId,
        requestId: reply.requestId,
        replyNonEmpty: reply.reply.trim().isNotEmpty,
        modelProfile: reply.modelProfile,
        provider: reply.provider,
        model: reply.model,
      );
      _lastActualModelProfile = reply.modelProfile;
      if (kDebugMode) {
        debugPrint(
          'Core integration receipt: '
          'status=${reply.diagnostics.httpStatus ?? 'unknown'} '
          'conversation_id=${reply.conversationId} '
          'request_id=${reply.requestId} '
          'reply_non_empty=${reply.reply.trim().isNotEmpty}',
        );
      }
      _replace(userMessage.copyWith(deliveryState: DeliveryState.sent));
      _messages.add(
        ChatMessage(
          id: _newId('xiaxia'),
          author: ChatAuthor.xiaxia,
          text: reply.reply,
          timestamp: DateTime.now(),
        ),
      );
      _failedMessageId = null;
    } on CoreClientException catch (error) {
      _replace(userMessage.copyWith(deliveryState: DeliveryState.failed));
      _failedMessageId = userMessage.id;
      _errorMessage = error.userMessage;
    } catch (_) {
      _replace(userMessage.copyWith(deliveryState: DeliveryState.failed));
      _failedMessageId = userMessage.id;
      _errorMessage = '连接出现了意外问题。';
    } finally {
      client?.close();
      _sending = false;
      _inFlightModelProfile = null;
      await _persist();
      notifyListeners();
    }
  }

  void _replace(ChatMessage updated) {
    final index = _messages.indexWhere((message) => message.id == updated.id);
    if (index >= 0) _messages[index] = updated;
  }

  Future<void> _persist() => _store.save(
    StoredConversation(
      coreConversationId: _coreConversationId,
      messages: _messages,
      modelProfile: _selectedModelProfile,
    ),
  );

  static String _newId(String prefix) {
    return '$prefix-${DateTime.now().microsecondsSinceEpoch}';
  }
}

class CoreIntegrationReceipt {
  const CoreIntegrationReceipt({
    required this.httpStatus,
    required this.conversationId,
    required this.requestId,
    required this.replyNonEmpty,
    this.modelProfile,
    this.provider,
    this.model,
  });

  final int? httpStatus;
  final String conversationId;
  final String requestId;
  final bool replyNonEmpty;
  final ChatModelProfile? modelProfile;
  final String? provider;
  final String? model;
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
