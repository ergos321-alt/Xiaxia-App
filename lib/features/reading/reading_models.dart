enum ReadingTextIndexStatus { pending, processing, ready, failed }

class ReadingBook {
  const ReadingBook({
    required this.id,
    required this.title,
    required this.author,
    required this.coverUri,
    required this.progressPercentage,
    this.textIndexStatus = ReadingTextIndexStatus.ready,
    this.textIndexRetryable = false,
    this.publicationReady = true,
  });

  final String id;
  final String title;
  final String? author;
  final Uri? coverUri;
  final double? progressPercentage;
  final ReadingTextIndexStatus textIndexStatus;
  final bool textIndexRetryable;
  final bool publicationReady;

  factory ReadingBook.fromJson(Map<String, dynamic> json, Uri baseUri) {
    final id = json['id'];
    final title = json['title'];
    if (id is! String || id.isEmpty || title is! String || title.isEmpty) {
      throw const FormatException('Malformed Reading book');
    }
    final cover = json['cover_url'];
    final progress = json['progress_percentage'];
    final textIndexStatus = switch (json['text_index_status']) {
      'pending' => ReadingTextIndexStatus.pending,
      'processing' => ReadingTextIndexStatus.processing,
      'failed' => ReadingTextIndexStatus.failed,
      _ => ReadingTextIndexStatus.ready,
    };
    return ReadingBook(
      id: id,
      title: title,
      author: json['author'] is String ? json['author'] as String : null,
      coverUri: cover is String && cover.isNotEmpty
          ? baseUri.resolve(cover)
          : null,
      progressPercentage: progress is num
          ? progress.toDouble().clamp(0, 100)
          : null,
      textIndexStatus: textIndexStatus,
      textIndexRetryable: json['text_index_retryable'] == true,
      publicationReady: json['publication_ready'] != false,
    );
  }
}
