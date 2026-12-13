import 'package:flutter/foundation.dart';

/// What makes a task a visa task (Assign a task › Visa): the client, the
/// visa, and the client's Google Drive folder that the checklist's
/// documents are looked for in.
@immutable
class TaskVisa {
  const TaskVisa({
    this.type = '',
    this.rec,
    this.client = '',
    this.folderId,
    this.folderName = '',
    this.folderPath = '',
    this.checkedAt,
    this.checkError,
  });

  /// "Student visa".
  final String type;

  /// The client's Student tracker record.
  final String? rec;
  final String client;

  /// Their Drive folder (null: none chosen, so nothing is checked).
  final String? folderId;
  final String folderName;

  /// Where it is: "Clients › UK › Brian Sample".
  final String folderPath;

  /// When the Drive check last looked (set by the server).
  final DateTime? checkedAt;

  /// Why the last check couldn't look ("folder_missing"); null: it did.
  final String? checkError;

  /// The folder in Google Drive, for the browser.
  Uri? get folderUrl => folderId == null
      ? null
      : Uri.parse('https://drive.google.com/drive/folders/$folderId');

  /// The most match words on one document.
  static const maxWords = 8;

  factory TaskVisa.fromJson(Map<String, Object?> j) => TaskVisa(
    type: j['type'] as String? ?? '',
    rec: j['rec'] as String?,
    client: j['client'] as String? ?? '',
    folderId: j['folder_id'] as String?,
    folderName: j['folder_name'] as String? ?? '',
    folderPath: j['folder_path'] as String? ?? '',
    checkedAt: DateTime.tryParse(j['checked_at'] as String? ?? '')?.toLocal(),
    checkError: j['check_error'] as String?,
  );

  /// As kept on this device (with what the server added).
  Map<String, Object?> toJson() => {
    if (type.isNotEmpty) 'type': type,
    'rec': ?rec,
    if (client.isNotEmpty) 'client': client,
    'folder_id': ?folderId,
    if (folderName.isNotEmpty) 'folder_name': folderName,
    if (folderPath.isNotEmpty) 'folder_path': folderPath,
    'checked_at': ?checkedAt?.toUtc().toIso8601String(),
    'check_error': ?checkError,
  };

  /// What is sent when saving (the server sets the rest).
  Map<String, Object?> toSaveJson() => {
    if (type.isNotEmpty) 'type': type,
    'rec': ?rec,
    if (client.isNotEmpty) 'client': client,
    'folder_id': ?folderId,
    if (folderName.isNotEmpty) 'folder_name': folderName,
    if (folderPath.isNotEmpty) 'folder_path': folderPath,
  };

  @override
  bool operator ==(Object other) =>
      other is TaskVisa &&
      other.type == type &&
      other.rec == rec &&
      other.client == client &&
      other.folderId == folderId &&
      other.folderName == folderName &&
      other.folderPath == folderPath &&
      other.checkedAt == checkedAt &&
      other.checkError == checkError;

  @override
  int get hashCode => Object.hash(
    type,
    rec,
    client,
    folderId,
    folderName,
    folderPath,
    checkedAt,
    checkError,
  );
}

/// One document (or thing to confirm) on a saved list.
@immutable
class VisaItem {
  const VisaItem(this.text, [this.match = const []]);

  final String text;

  /// Words looked for in file names; none: a person ticks it.
  final List<String> match;

  factory VisaItem.fromJson(Map<String, Object?> j) =>
      VisaItem(j['text'] as String? ?? '', [
        for (final w in (j['match'] as List?) ?? const [])
          if (w is String && w.trim().isNotEmpty) w.trim(),
      ]);

  Map<String, Object?> toJson() => {
    'text': text,
    if (match.isNotEmpty) 'match': match,
  };

  @override
  bool operator ==(Object other) =>
      other is VisaItem && other.text == text && listEquals(other.match, match);

  @override
  int get hashCode => Object.hash(text, Object.hashAll(match));
}

/// A saved document list: what to look for for one country's visa type.
@immutable
class VisaList {
  const VisaList({
    this.id,
    required this.country,
    required this.type,
    required this.items,
    this.updatedAt,
    this.updatedByName = '',
  });

  final int? id;

  /// A country id from taskCountryIds ("uk").
  final String country;
  final String type;
  final List<VisaItem> items;
  final DateTime? updatedAt;
  final String updatedByName;

  factory VisaList.fromJson(Map<String, Object?> j) => VisaList(
    id: (j['id'] as num?)?.toInt(),
    country: j['country'] as String? ?? '',
    type: j['type'] as String? ?? '',
    items: [
      for (final i in (j['items'] as List?) ?? const [])
        if (i is Map) VisaItem.fromJson(i.cast<String, Object?>()),
    ],
    updatedAt: DateTime.tryParse(j['updated_at'] as String? ?? '')?.toLocal(),
    updatedByName: j['updated_by_name'] as String? ?? '',
  );

  Map<String, Object?> toJson() => {
    'id': ?id,
    'country': country,
    'type': type,
    'items': [for (final i in items) i.toJson()],
  };
}

/// Words typed for a document ("passport, bio page") as a list: split on
/// commas, trimmed, each once, at most [TaskVisa.maxWords].
List<String> parseMatchWords(String text) {
  final out = <String>[];
  final seen = <String>{};
  for (final part in text.split(',')) {
    final w = part.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (w.isEmpty || w.length > 40 || !seen.add(w.toLowerCase())) continue;
    out.add(w);
    if (out.length == TaskVisa.maxWords) break;
  }
  return out;
}

/// The words a new document starts with: its name, lower-case and without
/// anything in brackets ("Bank statement (6 months)" → "bank statement"),
/// when that's three words or fewer; else none, to be typed.
List<String> defaultMatchWords(String text) {
  final w = text
      .replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]'), ' ')
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), ' ');
  if (w.isEmpty || w.length > 40 || w.split(' ').length > 3) return const [];
  return [w];
}
