// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'validation_error.dart';

/// A rule to ignore in one file, or only for one [subject] in it.
class IgnoreEntry {
  IgnoreEntry({required this.ruleId, required this.fileName, this.subject, this.used = false});

  /// Creates an [IgnoreEntry] from [json].
  ///
  /// Throws a [TypeError] when [ruleIdKey] or [fileNameKey] is missing or not a
  /// [String], or when [subjectKey] is non-null and not a [String].
  factory IgnoreEntry.fromJson(Map<String, dynamic> json) => tryParse(json).entry!;

  static const String ruleIdKey = 'rule_id';
  static const String fileNameKey = 'file_name';
  static const String subjectKey = 'subject';

  /// Parses [json] into an [IgnoreEntry] or a problem description.
  ///
  /// The returned record sets either `entry` or `problem`, never both.
  static ({IgnoreEntry? entry, String? problem}) tryParse(Object? json) {
    if (json is! Map<String, dynamic>) {
      return (entry: null, problem: 'must be a JSON object.');
    }
    final Object? ruleId = json[ruleIdKey];
    final Object? fileName = json[fileNameKey];
    final Object? subject = json[subjectKey];
    if (ruleId is String && fileName is String && subject is String?) {
      return (
        entry: IgnoreEntry(ruleId: ruleId, fileName: fileName, subject: subject),
        problem: null,
      );
    }
    final problems = <String>[
      if (!json.containsKey(ruleIdKey))
        'missing "$ruleIdKey"'
      else if (ruleId is! String)
        '"$ruleIdKey" must be a string',
      if (!json.containsKey(fileNameKey))
        'missing "$fileNameKey"'
      else if (fileName is! String)
        '"$fileNameKey" must be a string',
      if (subject is! String?) '"$subjectKey" must be a string',
    ];
    return (entry: null, problem: '${problems.join('; ')}.');
  }

  /// The rule ID that should be suppressed (e.g., 'description_too_long').
  final String ruleId;

  /// The file name to apply this suppression to.
  final String fileName;

  /// The thing within [fileName] that this entry suppresses findings about.
  ///
  /// When `null`, the entry covers every finding of [ruleId] in [fileName].
  /// Otherwise it covers only the findings whose [ValidationError.subject] is
  /// exactly this value.
  final String? subject;

  /// Whether this entry has been used during the run.
  bool used;

  /// Tuple of `(ruleId, fileName, subject)` that identifies the findings an
  /// [IgnoreEntry] suppresses.
  (String, String, String?) get identity => (ruleId, fileName, subject);

  /// Converts the ignore entry to a JSON map.
  Map<String, dynamic> toJson() => <String, dynamic>{
    ruleIdKey: ruleId,
    fileNameKey: fileName,
    if (subject case final String value) subjectKey: value,
  };
}
