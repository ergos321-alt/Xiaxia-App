import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../api/core_models.dart';
import '../../domain/chat/chat_message.dart';

class StoredConversation {
  const StoredConversation({
    required this.coreConversationId,
    required this.messages,
    this.modelProfile = ChatModelProfile.gpt56Sol,
  });

  final String? coreConversationId;
  final List<ChatMessage> messages;
  final ChatModelProfile modelProfile;
}

class ConversationStore {
  ConversationStore(this._preferences);

  static const _conversationIdKey = 'xiaxia.chat.conversation_id';
  static const _messagesKey = 'xiaxia.chat.messages.v1';
  static const _modelProfilesKey = 'xiaxia.chat.model_profiles.v1';
  static const _draftModelProfileKey = 'xiaxia.chat.model_profile.draft';
  final SharedPreferences _preferences;

  Future<StoredConversation> load() async {
    final savedId = _preferences.getString(_conversationIdKey)?.trim();
    final coreConversationId =
        savedId == null || savedId.isEmpty || savedId.startsWith('app-')
        ? null
        : savedId;
    if (savedId != null && coreConversationId == null) {
      await _preferences.remove(_conversationIdKey);
    }
    final encoded = _preferences.getStringList(_messagesKey) ?? const [];
    final messages = <ChatMessage>[];
    for (final item in encoded) {
      try {
        final json = jsonDecode(item);
        if (json is Map<String, dynamic>) {
          messages.add(ChatMessage.fromJson(json));
        }
      } on FormatException {
        // Keep the healthy messages; a corrupt local row is not authoritative.
      }
    }
    final modelProfile = coreConversationId == null
        ? ChatModelProfile.fromId(_preferences.getString(_draftModelProfileKey))
        : await loadModelProfile(coreConversationId);
    return StoredConversation(
      coreConversationId: coreConversationId,
      messages: messages,
      modelProfile: modelProfile,
    );
  }

  Future<void> save(StoredConversation conversation) async {
    final coreConversationId = conversation.coreConversationId;
    if (coreConversationId == null) {
      await _preferences.remove(_conversationIdKey);
      await _preferences.setString(
        _draftModelProfileKey,
        conversation.modelProfile.id,
      );
    } else {
      await _preferences.setString(_conversationIdKey, coreConversationId);
      await saveModelProfileForConversation(
        coreConversationId,
        conversation.modelProfile,
      );
      await _preferences.remove(_draftModelProfileKey);
    }
    await _preferences.setStringList(
      _messagesKey,
      conversation.messages.map((message) => message.encode()).toList(),
    );
  }

  Future<ChatModelProfile> loadModelProfile(String conversationId) async {
    final profiles = _readModelProfiles();
    return ChatModelProfile.fromId(profiles[conversationId]);
  }

  Future<void> saveModelProfileForConversation(
    String conversationId,
    ChatModelProfile profile,
  ) async {
    final profiles = _readModelProfiles()..[conversationId] = profile.id;
    await _preferences.setString(_modelProfilesKey, jsonEncode(profiles));
  }

  Map<String, String> _readModelProfiles() {
    final encoded = _preferences.getString(_modelProfilesKey);
    if (encoded == null) return {};
    try {
      final decoded = jsonDecode(encoded);
      if (decoded is! Map<String, dynamic>) return {};
      return decoded.map((key, value) => MapEntry(key, value.toString()));
    } on FormatException {
      return {};
    }
  }
}
