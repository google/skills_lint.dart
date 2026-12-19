// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:skills_lint/skills_lint.dart';
import 'package:skills_lint/src/ignore_matching.dart';
import 'package:skills_lint/src/models/ignore_entry.dart';
import 'package:skills_lint/src/models/skills_ignores.dart';
import 'package:skills_lint/src/reporters/reporter.dart';
import 'package:skills_lint/src/session_ignores.dart';
import 'package:skills_lint/src/write/write_boundary.dart';
import 'package:test/test.dart';

class _Reporter extends Reporter {
  @override
  void onSessionComplete(List<ValidationResult> results,
      {List<SkillRule> customRules = const [],
      List<ConfigNotification> configNotifications = const []}) {}
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('baseline_regression_test.');
  });

  tearDown(() async {
    if (tempDir.existsSync()) await tempDir.delete(recursive: true);
  });

  test('regeneration prunes obsolete entries and retains current findings', () {
    final Directory skillDir = Directory(p.join(tempDir.path, 'skill'));
    final SkillsIgnores ignores = SkillsIgnores(skills: {
      'skill': [
        IgnoreEntry(ruleId: 'current', fileName: 'SKILL.md'),
        IgnoreEntry(ruleId: 'obsolete', fileName: 'SKILL.md'),
      ],
    });
    final ValidationError current = ValidationError(
      ruleId: 'current', file: p.join(skillDir.path, 'SKILL.md'),
      message: 'problem', severity: AnalysisSeverity.error,
    );

    updateBaselineForSkill(
      ignores,
      ValidationResult(validationErrors: [current]),
      'skill',
      skillDir,
    );

    expect(ignores.skills['skill']!.map((entry) => entry.ruleId), ['current']);
  });

  test('baseline generation leaves clean configured roots without ignore files', () async {
    final Directory cleanRoot = Directory(p.join(tempDir.path, 'clean'))..createSync();
    final String ignorePath = p.join(cleanRoot.path, defaultIgnoreFileName);
    final SessionIgnores store = SessionIgnores(reporter: _Reporter(), generateBaseline: true);
    final RootIgnores root = store.forRoot(cleanRoot);
    final ({String ignorePath, SkillsIgnores ignores}) loaded = await root.loadForSkill(
      null,
      boundary: const WriteBoundary.none(),
    );
    expect(loaded.ignores.skills, isEmpty);

    await root.finish();

    expect(File(ignorePath).existsSync(), isFalse);
  });
}
