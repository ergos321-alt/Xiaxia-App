enum ChatModelProfile {
  gpt6Sol('gpt-6-sol', 'GPT-6 Sol'),
  gpt56Sol('gpt-5.6-sol', 'GPT-5.6 Sol'),
  qwen('qwen', 'Qwen Flash'),
  grok43('grok-4.3', 'Grok 4.3'),
  grok47('grok-4.7', 'Grok 4.7（旧会话）');

  static const selectable = <ChatModelProfile>[gpt6Sol, gpt56Sol, qwen, grok43];

  const ChatModelProfile(this.id, this.label);

  final String id;
  final String label;

  static ChatModelProfile fromId(String? id) => ChatModelProfile.values
      .firstWhere((profile) => profile.id == id, orElse: () => gpt56Sol);
}

class CoreChatRequest {
  const CoreChatRequest({
    required this.message,
    required this.conversationId,
    this.modelProfile = ChatModelProfile.gpt56Sol,
  });

  final String message;
  final String? conversationId;
  final ChatModelProfile modelProfile;
}

class CoreChatReply {
  const CoreChatReply({
    required this.reply,
    required this.conversationId,
    required this.requestId,
    this.modelProfile,
    this.provider,
    this.model,
    this.diagnostics = const CoreReplyDiagnostics(),
  });

  final String reply;
  final String conversationId;
  final String requestId;
  final ChatModelProfile? modelProfile;
  final String? provider;
  final String? model;
  final CoreReplyDiagnostics diagnostics;

  CoreChatReply copyWith({CoreReplyDiagnostics? diagnostics}) {
    return CoreChatReply(
      reply: reply,
      conversationId: conversationId,
      requestId: requestId,
      modelProfile: modelProfile,
      provider: provider,
      model: model,
      diagnostics: diagnostics ?? this.diagnostics,
    );
  }
}

/// Response metadata for developer diagnostics. Chat presentation ignores it.
class CoreReplyDiagnostics {
  const CoreReplyDiagnostics({
    this.httpStatus,
    this.headerRequestId,
    this.modelProfile,
    this.provider,
    this.model,
    this.memoryRetrievedCount,
    this.memoryDegraded = false,
  });

  final int? httpStatus;
  final String? headerRequestId;
  final String? modelProfile;
  final String? provider;
  final String? model;
  final int? memoryRetrievedCount;
  final bool memoryDegraded;
}

class CoreHealthSnapshot {
  const CoreHealthSnapshot({
    required this.status,
    required this.service,
    required this.version,
  });

  final String status;
  final String service;
  final String version;
}

class CoreRuntimeStatusSnapshot {
  const CoreRuntimeStatusSnapshot({
    required this.service,
    required this.version,
    required this.environment,
    required this.modelName,
    required this.modelConfigured,
    required this.memoryName,
    required this.memoryConfigured,
    required this.memoryContractStatus,
    required this.databaseStatus,
    required this.identityStatus,
    required this.identityFilesLoaded,
  });

  final String service;
  final String version;
  final String environment;
  final String modelName;
  final bool modelConfigured;
  final String memoryName;
  final bool memoryConfigured;
  final String memoryContractStatus;
  final String databaseStatus;
  final String identityStatus;
  final int identityFilesLoaded;
}

class CoreProactiveMessage {
  const CoreProactiveMessage({
    required this.id,
    required this.content,
    required this.createdAt,
  });

  final int id;
  final String content;
  final DateTime createdAt;
}

class LifeRuntimeStatusSnapshot {
  const LifeRuntimeStatusSnapshot({
    required this.mode,
    required this.lastWakeAt,
    required this.nextWakeAt,
    required this.wakeCount,
    required this.cognitionCount,
    required this.tokenUsage,
    required this.proactiveDeliveryCount,
    required this.activeActivityCount,
    required this.privateThoughtCount,
    required this.candidateCount,
    required this.lastOutcomeType,
    required this.lastOutcomeAt,
    required this.sharedConversationReady,
  });

  final String mode;
  final DateTime? lastWakeAt;
  final DateTime? nextWakeAt;
  final int wakeCount;
  final int cognitionCount;
  final int tokenUsage;
  final int proactiveDeliveryCount;
  final int activeActivityCount;
  final int privateThoughtCount;
  final int candidateCount;
  final String? lastOutcomeType;
  final DateTime? lastOutcomeAt;
  final bool sharedConversationReady;
}
