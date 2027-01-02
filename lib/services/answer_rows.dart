/// The list of rows in an answer from the online database (none: empty).
List<Map<String, Object?>> answerRows(Object? v) => [
  for (final r in v as List? ?? const []) (r as Map).cast<String, Object?>(),
];
