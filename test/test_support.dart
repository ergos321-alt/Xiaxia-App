import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaxia_app/core/api/core_client.dart';
import 'package:xiaxia_app/core/api/core_models.dart';
import 'package:xiaxia_app/core/config/core_connection_config.dart';
import 'package:xiaxia_app/core/config/core_connection_repository.dart';
import 'package:xiaxia_app/core/config/secure_token_store.dart';
import 'package:xiaxia_app/core/persistence/conversation_store.dart';
import 'package:xiaxia_app/features/chat/chat_controller.dart';
import 'package:xiaxia_app/features/reading/reading_api.dart';
import 'package:xiaxia_app/features/reading/reading_controller.dart';
import 'package:xiaxia_app/features/reading/reading_models.dart';

class TestHarness {
  TestHarness({
    required this.preferences,
    required this.tokenStore,
    required this.repository,
    required this.controller,
    required this.readingController,
  });

  final SharedPreferences preferences;
  final MemorySecureTokenStore tokenStore;
  final CoreConnectionRepository repository;
  final ChatController controller;
  final ReadingController readingController;
}

Future<TestHarness> createHarness({
  CoreClientFactory? factory,
  ReadingApi? readingApi,
  bool configured = true,
}) async {
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  final tokenStore = MemorySecureTokenStore();
  final repository = CoreConnectionRepository(
    preferences: preferences,
    tokenStore: tokenStore,
  );
  if (configured) {
    await repository.save(
      baseUrl: 'https://core.example.test',
      bearerToken: 'test-token',
    );
  }
  final controller = ChatController(
    store: ConversationStore(preferences),
    connectionRepository: repository,
    clientFactory:
        factory ??
        StubCoreClientFactory(
          StubCoreClient(
            error: const CoreClientException(
              CoreFailureKind.unavailable,
              '暂时无法连接 Xiaxia Core。',
            ),
          ),
        ),
  );
  await controller.initialize();
  final readingController = ReadingController(
    api: readingApi ?? StubReadingApi(),
    wakeDelays: const [Duration.zero],
  );
  return TestHarness(
    preferences: preferences,
    tokenStore: tokenStore,
    repository: repository,
    controller: controller,
    readingController: readingController,
  );
}

class StubReadingApi implements ReadingApi {
  StubReadingApi({List<ReadingBook> books = const [], this.failUpload = false})
    : books = List.of(books);

  final List<ReadingBook> books;
  final bool failUpload;
  int healthChecks = 0;
  int authentications = 0;
  final List<String> deletedIds = [];

  @override
  Future<bool> checkHealth() async {
    healthChecks++;
    return true;
  }

  @override
  Future<void> authenticate() async {
    authentications++;
  }

  @override
  Future<Uint8List> createWebViewBootstrapBody() async =>
      Uint8List.fromList(utf8.encode('assertion=widget-test-assertion'));

  @override
  Future<List<ReadingBook>> listBooks() async => List.unmodifiable(books);

  @override
  Future<Uint8List> fetchCover(Uri uri) async => Uint8List(0);

  @override
  Future<ReadingBook> uploadBook({
    required String path,
    required String filename,
    ReadingUploadProgress? onProgress,
  }) async {
    if (failUpload) {
      throw const ReadingApiException(ReadingFailureKind.unavailable);
    }
    onProgress?.call(1, 1);
    final book = ReadingBook(
      id: 'uploaded-${books.length + 1}',
      title: filename,
      author: null,
      coverUri: null,
      progressPercentage: 0,
      textIndexStatus: ReadingTextIndexStatus.pending,
      publicationReady: true,
    );
    books.add(book);
    return book;
  }

  @override
  Future<void> deleteBook(String id) async {
    deletedIds.add(id);
    books.removeWhere((book) => book.id == id);
  }

  @override
  Future<void> prepareTextIndex(String id) async {
    final index = books.indexWhere((book) => book.id == id);
    if (index == -1) return;
    books[index] = ReadingBook(
      id: books[index].id,
      title: books[index].title,
      author: books[index].author,
      coverUri: books[index].coverUri,
      progressPercentage: books[index].progressPercentage,
      textIndexStatus: ReadingTextIndexStatus.ready,
      publicationReady: books[index].publicationReady,
    );
  }

  @override
  Uri readerUri(String bookId) =>
      Uri.parse('https://xiaxia-reading-house.onrender.com/reader/$bookId');
}

class StubCoreClientFactory implements CoreClientFactory {
  StubCoreClientFactory(this.client);
  final CoreClient client;

  @override
  CoreClient create(CoreConnectionConfig config) => client;
}

class StubCoreClient implements CoreClient {
  StubCoreClient({
    this.reply,
    this.error,
    this.proactiveMessages = const [],
    this.lifeStatus,
  });
  CoreChatReply? reply;
  CoreClientException? error;
  Completer<CoreChatReply>? pendingReply;
  List<CoreProactiveMessage> proactiveMessages;
  LifeRuntimeStatusSnapshot? lifeStatus;
  CoreChatRequest? lastRequest;
  final List<CoreChatRequest> requests = [];
  final List<String> registeredConversations = [];

  @override
  Future<CoreChatReply> sendChat(CoreChatRequest request) async {
    lastRequest = request;
    requests.add(request);
    final failure = error;
    if (failure != null) throw failure;
    final pending = pendingReply;
    if (pending != null) return pending.future;
    return reply ??
        CoreChatReply(
          reply: '我在。',
          conversationId: request.conversationId ?? 'core-conversation-1',
          requestId: 'request-${requests.length}',
          modelProfile: request.modelProfile,
          provider: 'mock-provider',
          model: request.modelProfile.id,
        );
  }

  @override
  Future<void> registerSharedConversation(String conversationId) async {
    final failure = error;
    if (failure != null) throw failure;
    registeredConversations.add(conversationId);
  }

  @override
  Future<List<CoreProactiveMessage>> fetchProactiveMessages(
    String conversationId, {
    int afterId = 0,
  }) async {
    final failure = error;
    if (failure != null) throw failure;
    return proactiveMessages
        .where((message) => message.id > afterId)
        .toList(growable: false);
  }

  @override
  Future<LifeRuntimeStatusSnapshot> fetchLifeStatus() async {
    final failure = error;
    if (failure != null) throw failure;
    return lifeStatus ??
        LifeRuntimeStatusSnapshot(
          mode: 'idle',
          lastWakeAt: null,
          nextWakeAt: DateTime.utc(2026, 9, 21, 12),
          wakeCount: 0,
          cognitionCount: 0,
          tokenUsage: 0,
          proactiveDeliveryCount: 0,
          activeActivityCount: 0,
          privateThoughtCount: 0,
          candidateCount: 0,
          lastOutcomeType: null,
          lastOutcomeAt: null,
          sharedConversationReady: false,
        );
  }

  @override
  void close() {}
}
