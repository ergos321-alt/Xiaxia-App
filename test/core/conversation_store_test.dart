import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaxia_app/core/api/core_models.dart';
import 'package:xiaxia_app/core/persistence/conversation_store.dart';

void main() {
  test('new local cache has no invented Core conversation ID', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();

    final stored = await ConversationStore(preferences).load();

    expect(stored.coreConversationId, isNull);
    expect(stored.modelProfile, ChatModelProfile.gpt56Sol);
  });

  test('legacy app-generated placeholder is discarded', () async {
    SharedPreferences.setMockInitialValues({
      'xiaxia.chat.conversation_id': 'app-123456',
    });
    final preferences = await SharedPreferences.getInstance();

    final stored = await ConversationStore(preferences).load();

    expect(stored.coreConversationId, isNull);
    expect(preferences.containsKey('xiaxia.chat.conversation_id'), isFalse);
  });

  test('Core-issued conversation ID persists unchanged', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final store = ConversationStore(preferences);

    await store.save(
      const StoredConversation(
        coreConversationId: 'core-issued-id',
        messages: [],
        modelProfile: ChatModelProfile.grok47,
      ),
    );
    final stored = await store.load();

    expect(stored.coreConversationId, 'core-issued-id');
    expect(stored.modelProfile, ChatModelProfile.grok47);
  });

  test('each Core conversation keeps its own profile', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final store = ConversationStore(preferences);

    await store.saveModelProfileForConversation(
      'conversation-qwen',
      ChatModelProfile.qwen,
    );
    await store.saveModelProfileForConversation(
      'conversation-grok',
      ChatModelProfile.grok47,
    );

    expect(
      await store.loadModelProfile('conversation-qwen'),
      ChatModelProfile.qwen,
    );
    expect(
      await store.loadModelProfile('conversation-grok'),
      ChatModelProfile.grok47,
    );
    expect(
      await store.loadModelProfile('conversation-sol'),
      ChatModelProfile.gpt56Sol,
    );
  });

  test('legacy conversations without a profile keep the Sol default', () async {
    SharedPreferences.setMockInitialValues({
      'xiaxia.chat.conversation_id': 'legacy-core-id',
    });
    final preferences = await SharedPreferences.getInstance();

    final stored = await ConversationStore(preferences).load();

    expect(stored.modelProfile, ChatModelProfile.gpt56Sol);
  });

  test(
    'draft profile survives restart before Core creates a conversation',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final store = ConversationStore(preferences);
      await store.save(
        const StoredConversation(
          coreConversationId: null,
          messages: [],
          modelProfile: ChatModelProfile.qwen,
        ),
      );

      expect((await store.load()).modelProfile, ChatModelProfile.qwen);
    },
  );
}
