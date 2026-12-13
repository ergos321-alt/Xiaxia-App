import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:xiaxia_app/app/xiaxia_app.dart';
import 'package:xiaxia_app/core/api/core_models.dart';
import 'package:xiaxia_app/features/chat/chat_page.dart';

import '../test_support.dart';

void main() {
  testWidgets('message copy writes the complete plain message text', (
    tester,
  ) async {
    final text = List.filled(500, '完整回复正文').join('\n');
    final stub = StubCoreClient(
      reply: CoreChatReply(
        reply: text,
        conversationId: 'copy-conversation',
        requestId: 'copy-request',
      ),
    );
    final harness = await createHarness(factory: StubCoreClientFactory(stub));
    await harness.controller.send('生成长回复');
    String? copied;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatPage(controller: harness.controller, onOpenSettings: () {}),
        ),
      ),
    );
    final assistantMessageId = harness.controller.messages.last.id;
    final copyButton = find.byKey(Key('copy-message-$assistantMessageId'));
    final onPressed = tester.widget<IconButton>(copyButton).onPressed!;
    await (onPressed as Future<void> Function())();
    await tester.pumpAndSettle();

    expect(copied, text);
    expect(copied, isNot(contains('夏夏')));
  });

  testWidgets('model selector updates and shows server-confirmed profile', (
    tester,
  ) async {
    final stub = StubCoreClient();
    final harness = await createHarness(factory: StubCoreClientFactory(stub));
    await tester.pumpWidget(
      XiaxiaApp(
        chatController: harness.controller,
        connectionRepository: harness.repository,
        readingController: harness.readingController,
      ),
    );
    await tester.tap(find.byKey(const Key('nav-chat')));
    await tester.pumpAndSettle();

    expect(find.text('GPT-5.6 Sol'), findsOneWidget);
    await tester.tap(find.byKey(const Key('model-profile-selector')));
    await tester.pumpAndSettle();
    expect(find.text('GPT-6 Sol'), findsOneWidget);
    expect(find.text('GPT-5.6 Sol'), findsNWidgets(2));
    expect(find.text('Qwen Flash'), findsOneWidget);
    expect(find.text('Grok 4.3'), findsOneWidget);
    expect(find.text('Grok 4.7（旧会话）'), findsNothing);
    await tester.tap(find.text('Grok 4.3').last);
    await tester.pumpAndSettle();

    expect(find.text('Grok 4.3'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('chat-input')), '测试路由');
    await tester.tap(find.byKey(const Key('send-message-button')));
    await tester.pumpAndSettle();

    expect(stub.requests.single.modelProfile.id, 'grok-4.3');
    expect(find.text('上轮实际：Grok 4.3'), findsOneWidget);
  });

  testWidgets(
    'shows a retryable Core error without a fabricated Xiaxia message',
    (tester) async {
      final harness = await createHarness();
      await tester.pumpWidget(
        XiaxiaApp(
          chatController: harness.controller,
          connectionRepository: harness.repository,
          readingController: harness.readingController,
        ),
      );
      await tester.tap(find.byKey(const Key('nav-chat')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('chat-input')), '你在吗');
      await tester.tap(find.byKey(const Key('send-message-button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('core-error-state')), findsOneWidget);
      expect(find.text('暂时无法连接 Xiaxia Core。'), findsOneWidget);
      expect(harness.controller.messages, hasLength(1));
    },
  );

  testWidgets('startup resume and manual refresh use one deduplicated sync', (
    tester,
  ) async {
    final stub = StubCoreClient(
      reply: const CoreChatReply(
        reply: '我在。',
        conversationId: 'shared-conversation',
        requestId: 'request-1',
      ),
      proactiveMessages: [
        CoreProactiveMessage(
          id: 42,
          content: '主动消息',
          createdAt: DateTime.now(),
        ),
      ],
    );
    final harness = await createHarness(factory: StubCoreClientFactory(stub));
    await harness.controller.send('先建立共享对话');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatPage(controller: harness.controller, onOpenSettings: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(stub.registeredConversations, hasLength(1));

    await tester.tap(find.byKey(const Key('refresh-proactive-messages')));
    await tester.pumpAndSettle();
    expect(stub.registeredConversations, hasLength(2));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(stub.registeredConversations, hasLength(3));
    expect(find.text('主动消息'), findsOneWidget);
    expect(
      harness.controller.messages.where(
        (message) => message.id == 'proactive-42',
      ),
      hasLength(1),
    );
  });
}
