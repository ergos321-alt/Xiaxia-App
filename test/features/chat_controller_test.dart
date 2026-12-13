import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:xiaxia_app/core/api/core_client.dart';
import 'package:xiaxia_app/core/api/core_models.dart';
import 'package:xiaxia_app/core/persistence/conversation_store.dart';
import 'package:xiaxia_app/domain/chat/chat_message.dart';
import 'package:xiaxia_app/features/chat/chat_controller.dart';

import '../test_support.dart';

void main() {
  test(
    'defaults to Sol and maps each selected profile on the same session',
    () async {
      final stub = StubCoreClient();
      final harness = await createHarness(factory: StubCoreClientFactory(stub));

      expect(
        harness.controller.selectedModelProfile,
        ChatModelProfile.gpt56Sol,
      );
      await harness.controller.send('Sol');
      await harness.controller.selectModelProfile(ChatModelProfile.gpt6Sol);
      await harness.controller.send('GPT-6');
      await harness.controller.selectModelProfile(ChatModelProfile.qwen);
      await harness.controller.send('Qwen');
      await harness.controller.selectModelProfile(ChatModelProfile.grok43);
      await harness.controller.send('Grok');

      expect(stub.requests.map((request) => request.modelProfile), [
        ChatModelProfile.gpt56Sol,
        ChatModelProfile.gpt6Sol,
        ChatModelProfile.qwen,
        ChatModelProfile.grok43,
      ]);
      expect(stub.requests.map((request) => request.conversationId), [
        null,
        'core-conversation-1',
        'core-conversation-1',
        'core-conversation-1',
      ]);
      expect(harness.controller.coreConversationId, 'core-conversation-1');
    },
  );

  test('selected profile restores after controller restart', () async {
    final stub = StubCoreClient();
    final harness = await createHarness(factory: StubCoreClientFactory(stub));
    await harness.controller.selectModelProfile(ChatModelProfile.grok43);
    await harness.controller.send('建立同一会话');

    final restored = ChatController(
      store: ConversationStore(harness.preferences),
      connectionRepository: harness.repository,
      clientFactory: StubCoreClientFactory(stub),
    );
    await restored.initialize();

    expect(restored.selectedModelProfile, ChatModelProfile.grok43);
    expect(restored.coreConversationId, 'core-conversation-1');
    expect(restored.messages, hasLength(2));
  });

  test('request profile is pinned while selection changes in flight', () async {
    final stub = StubCoreClient()..pendingReply = Completer<CoreChatReply>();
    final harness = await createHarness(factory: StubCoreClientFactory(stub));

    final send = harness.controller.send('本轮固定使用 Sol');
    for (var i = 0; i < 20 && stub.lastRequest == null; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(stub.lastRequest?.modelProfile, ChatModelProfile.gpt56Sol);
    expect(harness.controller.inFlightModelProfile, ChatModelProfile.gpt56Sol);

    await harness.controller.selectModelProfile(ChatModelProfile.grok43);
    expect(harness.controller.selectedModelProfile, ChatModelProfile.grok43);
    expect(stub.lastRequest?.modelProfile, ChatModelProfile.gpt56Sol);

    stub.pendingReply!.complete(
      const CoreChatReply(
        reply: 'Sol 回复',
        conversationId: 'core-conversation-1',
        requestId: 'request-1',
        modelProfile: ChatModelProfile.gpt56Sol,
        provider: 'openai-codex',
        model: 'gpt-5.6-sol',
      ),
    );
    await send;

    expect(
      harness.controller.lastActualModelProfile,
      ChatModelProfile.gpt56Sol,
    );
    expect(harness.controller.selectedModelProfile, ChatModelProfile.grok43);
  });

  test(
    'provider failure retains selection and failed message without fallback',
    () async {
      final stub = StubCoreClient(
        error: const CoreClientException(
          CoreFailureKind.insufficientCredits,
          '该模型当前额度不足，请选择其他模型或稍后再试。',
        ),
      );
      final harness = await createHarness(factory: StubCoreClientFactory(stub));
      await harness.controller.selectModelProfile(ChatModelProfile.grok43);

      await harness.controller.send('保留这条消息');

      expect(stub.requests, hasLength(1));
      expect(stub.requests.single.modelProfile, ChatModelProfile.grok43);
      expect(harness.controller.selectedModelProfile, ChatModelProfile.grok43);
      expect(harness.controller.messages, hasLength(1));
      expect(harness.controller.messages.single.text, '保留这条消息');
      expect(
        harness.controller.messages.single.deliveryState,
        DeliveryState.failed,
      );
      expect(harness.controller.lastActualModelProfile, isNull);
      expect(harness.controller.errorMessage, contains('额度不足'));
    },
  );

  test(
    'legacy Grok 4.7 profile is preserved for an existing conversation',
    () async {
      final stub = StubCoreClient();
      final harness = await createHarness(factory: StubCoreClientFactory(stub));
      await harness.preferences.setString(
        'xiaxia.chat.model_profiles.v1',
        '{"core-conversation-1":"grok-4.7"}',
      );
      await harness.preferences.setString(
        'xiaxia.chat.conversation_id',
        'core-conversation-1',
      );
      final restored = ChatController(
        store: ConversationStore(harness.preferences),
        connectionRepository: harness.repository,
        clientFactory: StubCoreClientFactory(stub),
      );
      await restored.initialize();

      expect(restored.selectedModelProfile, ChatModelProfile.grok47);
      await restored.send('保留旧模型选择');
      expect(stub.requests.single.modelProfile.id, 'grok-4.7');
      expect(restored.selectedModelProfile.id, 'grok-4.7');
    },
  );

  test('persists a local conversation and Core reply', () async {
    final stub = StubCoreClient(
      reply: const CoreChatReply(
        reply: '我在。',
        conversationId: 'core-conversation',
        requestId: 'core-request',
      ),
    );
    final harness = await createHarness(factory: StubCoreClientFactory(stub));

    await harness.controller.send('夏夏？');

    expect(harness.controller.messages, hasLength(2));
    expect(harness.controller.messages.last.author, ChatAuthor.xiaxia);
    expect(harness.controller.messages.last.text, '我在。');
    expect(
      harness.controller.lastIntegrationReceipt?.conversationId,
      'core-conversation',
    );
    expect(
      harness.controller.lastIntegrationReceipt?.requestId,
      'core-request',
    );
    expect(harness.controller.lastIntegrationReceipt?.replyNonEmpty, isTrue);
    final reloaded = await ConversationStore(harness.preferences).load();
    expect(reloaded.coreConversationId, 'core-conversation');
    expect(reloaded.messages, hasLength(2));
  });

  test(
    'first request omits Core conversation ID and follow-up reuses it',
    () async {
      final stub = StubCoreClient(
        reply: const CoreChatReply(
          reply: '我在。',
          conversationId: 'core-issued-conversation',
          requestId: 'core-request',
        ),
      );
      final harness = await createHarness(factory: StubCoreClientFactory(stub));

      await harness.controller.send('第一句');
      await harness.controller.send('第二句');

      expect(stub.requests, hasLength(2));
      expect(stub.requests.first.conversationId, isNull);
      expect(stub.requests.last.conversationId, 'core-issued-conversation');
      expect(harness.controller.coreConversationId, 'core-issued-conversation');
    },
  );

  test('exposes an auditable retry state without inventing a reply', () async {
    final stub = StubCoreClient(
      error: const CoreClientException(
        CoreFailureKind.unavailable,
        '暂时无法连接 Xiaxia Core。',
      ),
    );
    final harness = await createHarness(factory: StubCoreClientFactory(stub));

    await harness.controller.send('你在吗');

    expect(harness.controller.messages, hasLength(1));
    expect(
      harness.controller.messages.single.deliveryState,
      DeliveryState.failed,
    );
    expect(harness.controller.canRetry, isTrue);
    expect(harness.controller.errorMessage, contains('无法连接'));

    stub
      ..error = null
      ..reply = CoreChatReply(
        reply: '在。',
        conversationId: stub.lastRequest!.conversationId ?? 'core-conversation',
        requestId: 'retry-request',
      );
    await harness.controller.retry();
    expect(harness.controller.messages, hasLength(2));
    expect(harness.controller.messages.last.text, '在。');
  });

  test('resume-sync adds proactive messages once and persists them', () async {
    final stub = StubCoreClient(
      reply: const CoreChatReply(
        reply: '我在。',
        conversationId: 'shared-conversation',
        requestId: 'request-1',
      ),
      proactiveMessages: [
        CoreProactiveMessage(
          id: 42,
          content: '突然想和你说句话。',
          createdAt: DateTime.utc(2026, 9, 21, 8),
        ),
      ],
    );
    final harness = await createHarness(factory: StubCoreClientFactory(stub));
    await harness.controller.send('夏夏？');

    await harness.controller.refreshProactive();
    await harness.controller.refreshProactive();

    expect(stub.registeredConversations, [
      'shared-conversation',
      'shared-conversation',
    ]);
    expect(
      harness.controller.messages.where(
        (message) => message.id == 'proactive-42',
      ),
      hasLength(1),
    );
    expect(
      harness.controller.messages
          .singleWhere((message) => message.id == 'proactive-42')
          .text,
      '突然想和你说句话。',
    );
    final stored = await ConversationStore(harness.preferences).load();
    expect(
      stored.messages.where((message) => message.id == 'proactive-42'),
      hasLength(1),
    );
  });

  test('proactive sync failure never blocks normal chat', () async {
    final stub = StubCoreClient(
      reply: const CoreChatReply(
        reply: '我在。',
        conversationId: 'shared-conversation',
        requestId: 'request-1',
      ),
    );
    final harness = await createHarness(factory: StubCoreClientFactory(stub));
    await harness.controller.send('第一句');
    stub.error = const CoreClientException(CoreFailureKind.unavailable, '同步失败');

    await harness.controller.refreshProactive();

    expect(harness.controller.canSend, isTrue);
    expect(harness.controller.errorMessage, isNull);
  });
}
