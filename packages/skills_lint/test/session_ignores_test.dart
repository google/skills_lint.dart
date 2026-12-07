// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:skills_lint/skills_lint.dart';
import 'package:skills_lint/src/models/ignore_entry.dart';
import 'package:skills_lint/src/models/skills_ignores.dart';
import 'package:skills_lint/src/reporters/reporter.dart';
import 'package:skills_lint/src/session_ignores.dart';
import 'package:skills_lint/src/skills_ignores_storage.dart';
import 'package:test/test.dart';

class _RecordingReporter extends Reporter {
  final List<String> ignoreFileErrors = [];
  final List<({String path, int entryCount, List<String> skills})> droppedEntries = [];
  final List<({String path, Object error})> baselineFailures = [];
  final List<({String ruleId, String skillName, String fullPath, String? subject})> staleIgnores =
      [];

  @override
  void onIgnoreFileError(String problem) {
    ignoreFileErrors.add(problem);
  }

  @override
  void onIgnoreEntriesDropped(
    String ignorePath, {
    required int entryCount,
    required List<String> skills,
  }) {
    droppedEntries.add((path: ignorePath, entryCount: entryCount, skills: skills));
  }

  @override
  void onBaselineFailed(String ignorePath, Object error) {
    baselineFailures.add((path: ignorePath, error: error));
  }

  @override
  void onStaleIgnoreFound({
    required String ruleId,
    required String skillName,
    required String fullPath,
    String? subject,
  }) {
    staleIgnores.add((ruleId: ruleId, skillName: skillName, fullPath: fullPath, subject: subject));
  }

  @override
  void onSessionComplete(List<ValidationResult> results, {List<SkillRule> customRules = const []}) {
    // Unused by SessionIgnores tests.
  }
}

void main() {
  late Directory tempDir;
  late _RecordingReporter reporter;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('session_ignores_test.');
    reporter = _RecordingReporter();
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  SessionIgnores createStore({bool generateBaseline = false}) =>
      SessionIgnores(reporter: reporter, generateBaseline: generateBaseline);

  group('missing ignore files', () {
    test('creates an empty custom ignore file with expected bytes and logs a warning', () async {
      final String customPath = p.join(tempDir.path, 'custom_ignore.json');
      final records = <LogRecord>[];
      final StreamSubscription<LogRecord> sub = Logger('skills_lint').onRecord.listen(records.add);
      addTearDown(sub.cancel);

      final SessionIgnores store = createStore();
      final SkillsIgnores loaded = await store.loadCustom(customPath);

      expect(loaded.skills, isEmpty);
      expect(File(customPath).existsSync(), isTrue);
      expect(File(customPath).readAsStringSync(), equals('{"skills":{}}'));
      expect(
        records.map((r) => (r.level, r.message)),
        contains((Level.WARNING, 'File not found generating-baseline')),
      );
    });

    test('silently returns empty ignores when a missing custom file cannot be created', () async {
      final String unwritablePath = p.join(tempDir.path, 'no-such-dir', 'custom_ignore.json');
      final SessionIgnores store = createStore();

      final SkillsIgnores loaded = await store.loadCustom(unwritablePath);

      expect(loaded.skills, isEmpty);
      expect(File(unwritablePath).existsSync(), isFalse);
      expect(reporter.baselineFailures, isEmpty);
    });

    test('returns empty ignores without writing when a default ignore file is absent', () async {
      final String defaultPath = p.join(tempDir.path, defaultIgnoreFileName);
      final SessionIgnores store = createStore();

      final SkillsIgnores loaded = await store.load(defaultPath);

      expect(loaded.skills, isEmpty);
      expect(File(defaultPath).existsSync(), isFalse);
    });
  });

  group('malformed entries and save reporting', () {
    test('reports load problems once per file and dropped entries once per file', () async {
      final String ignorePath = p.join(tempDir.path, 'malformed.json');
      File(ignorePath).writeAsStringSync(
        jsonEncode({
          SkillsIgnores.skillsKey: {
            'z-skill': [
              {'file_name': 42, 'rule_id': 'check-a'},
            ],
            'a-skill': [
              {'file_name': 'SKILL.md', 'rule_id': 99},
              {'file_name': 'SKILL.md', 'rule_id': 'valid-rule'},
            ],
          },
        }),
      );

      final SessionIgnores store = createStore();
      final SkillsIgnores first = await store.load(ignorePath);
      await store.load(ignorePath);

      expect(reporter.ignoreFileErrors, hasLength(2));

      await store.save(ignorePath, first);
      await store.save(ignorePath, first);

      expect(reporter.droppedEntries, hasLength(1));
      expect(reporter.droppedEntries.single.path, equals(ignorePath));
      expect(reporter.droppedEntries.single.entryCount, equals(2));
      expect(reporter.droppedEntries.single.skills, equals(['a-skill', 'z-skill']));
    });

    test('reports save failures via onBaselineFailed without throwing', () async {
      final String unwritablePath = p.join(tempDir.path, 'missing-dir', 'baseline.json');
      final SessionIgnores store = createStore();

      await store.save(unwritablePath, SkillsIgnores(skills: {}));

      expect(reporter.baselineFailures, hasLength(1));
      expect(reporter.baselineFailures.single.path, equals(unwritablePath));
      expect(reporter.baselineFailures.single.error, isA<FileSystemException>());
    });
  });

  group('root cache lifetime and finalization', () {
    test('reuses cached ignores within one root pass and reloads in a second pass', () async {
      final rootDir = Directory(p.join(tempDir.path, 'skills'))..createSync();
      final String ignorePath = p.join(rootDir.path, defaultIgnoreFileName);
      File(ignorePath).writeAsStringSync(
        jsonEncode({
          SkillsIgnores.skillsKey: {
            'skill-a': [
              {'file_name': 'SKILL.md', 'rule_id': 'rule-a'},
            ],
            'skill-b': [
              {'file_name': 'SKILL.md', 'rule_id': 'rule-b'},
            ],
          },
        }),
      );

      final SessionIgnores store = createStore();
      final RootIgnores firstPass = store.forRoot(rootDir);
      final ({String ignorePath, SkillsIgnores ignores}) first = await firstPass.loadForSkill(null);
      final ({String ignorePath, SkillsIgnores ignores}) second = await firstPass.loadForSkill(
        null,
      );

      expect(first.ignorePath, equals(ignorePath));
      expect(second.ignorePath, equals(ignorePath));
      expect(identical(first.ignores, second.ignores), isTrue);

      first.ignores.skills['skill-a']!.single.used = true;
      await firstPass.finish();

      expect(reporter.staleIgnores, hasLength(1));
      expect(reporter.staleIgnores.single.skillName, equals('skill-b'));
      expect(reporter.staleIgnores.single.ruleId, equals('rule-b'));
      expect(
        reporter.staleIgnores.single.fullPath,
        equals(p.normalize(p.join(rootDir.path, 'skill-b'))),
      );

      final RootIgnores secondPass = store.forRoot(rootDir);
      final ({String ignorePath, SkillsIgnores ignores}) third = await secondPass.loadForSkill(
        null,
      );
      expect(third.ignorePath, equals(ignorePath));
      expect(identical(third.ignores, first.ignores), isFalse);
      expect(third.ignores.skills['skill-a']!.single.used, isFalse);
    });

    test('shares one SkillsIgnores instance across concurrent loadForSkill calls', () async {
      final rootDir = Directory(p.join(tempDir.path, 'skills'))..createSync();
      final String ignorePath = p.join(rootDir.path, defaultIgnoreFileName);
      File(ignorePath).writeAsStringSync(
        jsonEncode({
          SkillsIgnores.skillsKey: {
            'skill-a': [
              {'file_name': 'SKILL.md', 'rule_id': 'rule-a'},
            ],
          },
        }),
      );

      final SessionIgnores store = createStore();
      final RootIgnores root = store.forRoot(rootDir);
      final List<({String ignorePath, SkillsIgnores ignores})> results = await Future.wait([
        root.loadForSkill(null),
        root.loadForSkill(null),
      ]);

      expect(results[0].ignorePath, equals(ignorePath));
      expect(results[1].ignorePath, equals(ignorePath));
      expect(identical(results[0].ignores, results[1].ignores), isTrue);
    });

    test('skips stale reporting after fast-fail while still saving renamed ignore files', () async {
      final rootDir = Directory(p.join(tempDir.path, 'skills'))..createSync();
      final String ignorePath = p.join(rootDir.path, defaultIgnoreFileName);
      File(ignorePath).writeAsStringSync(
        jsonEncode({
          SkillsIgnores.skillsKey: {
            'old-skill': [
              {'file_name': 'SKILL.md', 'rule_id': 'rule-a'},
            ],
            'unvisited-skill': [
              {'file_name': 'SKILL.md', 'rule_id': 'rule-b'},
            ],
          },
        }),
      );

      final SessionIgnores store = createStore();
      final RootIgnores rootIgnores = store.forRoot(rootDir);
      final ({String ignorePath, SkillsIgnores ignores}) loaded = await rootIgnores.loadForSkill(
        null,
      );

      store.recordRename(
        oldName: 'old-skill',
        newName: 'new-skill',
        ignores: loaded.ignores,
        oldIgnorePath: loaded.ignorePath,
        ignorePath: loaded.ignorePath,
      );
      await rootIgnores.finishAfterFastFail();

      expect(reporter.staleIgnores, isEmpty);
      final IgnoresLoad saved = await SkillsIgnoresStorage().load(ignorePath);
      expect(saved.problems, isEmpty);
      expect(saved.ignores.skills.keys, containsAll(['new-skill', 'unvisited-skill']));
      // Check raw JSON too because SkillsIgnoresStorage.load omits skills with empty entry lists.
      final rawSkills =
          (jsonDecode(File(ignorePath).readAsStringSync())
                  as Map<String, dynamic>)[SkillsIgnores.skillsKey]
              as Map<String, dynamic>;
      expect(rawSkills.containsKey('old-skill'), isFalse);
    });

    test('saves baseline without reporting stale ignores when generateBaseline is true', () async {
      final rootDir = Directory(p.join(tempDir.path, 'skills'))..createSync();
      final String ignorePath = p.join(rootDir.path, defaultIgnoreFileName);

      final SessionIgnores store = createStore(generateBaseline: true);
      final RootIgnores rootIgnores = store.forRoot(rootDir);
      final ({String ignorePath, SkillsIgnores ignores}) loaded = await rootIgnores.loadForSkill(
        null,
      );
      loaded.ignores.skills['skill-a'] = [IgnoreEntry(fileName: 'SKILL.md', ruleId: 'rule-a')];

      await rootIgnores.finish();

      expect(loaded.ignorePath, equals(ignorePath));
      expect(reporter.staleIgnores, isEmpty);
      expect(File(ignorePath).existsSync(), isTrue);
      final IgnoresLoad saved = await SkillsIgnoresStorage().load(ignorePath);
      expect(saved.problems, isEmpty);
      expect(saved.ignores.skills['skill-a']!.single.ruleId, equals('rule-a'));
    });
  });

  group('single-skill rename and finish', () {
    test('carries load problems across moved per-skill ignore file and saves on finish', () async {
      final oldDir = Directory(p.join(tempDir.path, 'old-skill'))..createSync();
      final newDir = Directory(p.join(tempDir.path, 'new-skill'))..createSync();
      final String oldIgnorePath = p.join(oldDir.path, defaultIgnoreFileName);
      final String newIgnorePath = p.join(newDir.path, defaultIgnoreFileName);

      File(oldIgnorePath).writeAsStringSync(
        jsonEncode({
          SkillsIgnores.skillsKey: {
            'old-skill': [
              {'file_name': 'SKILL.md', 'rule_id': 'stale-rule'},
              {'file_name': 123, 'rule_id': 'bad-entry'},
            ],
          },
        }),
      );

      final SessionIgnores store = createStore();
      final (:String ignorePath, :SkillsIgnores ignores) = await store.loadForTarget(
        localIgnoreFile: null,
        defaultDir: oldDir,
      );
      expect(ignorePath, equals(oldIgnorePath));
      expect(reporter.ignoreFileErrors, hasLength(1));

      // Simulate the directory rename moving the per-skill ignore file.
      File(oldIgnorePath).renameSync(newIgnorePath);
      store.recordRename(
        oldName: 'old-skill',
        newName: 'new-skill',
        ignores: ignores,
        oldIgnorePath: oldIgnorePath,
        ignorePath: newIgnorePath,
      );

      await store.finishSkill(skillDir: newDir, ignorePath: newIgnorePath, ignores: ignores);

      expect(reporter.droppedEntries, hasLength(1));
      expect(reporter.droppedEntries.single.path, equals(newIgnorePath));
      expect(reporter.staleIgnores, hasLength(1));
      expect(reporter.staleIgnores.single.skillName, equals('new-skill'));
      expect(reporter.staleIgnores.single.fullPath, equals(p.absolute(newDir.path)));

      final IgnoresLoad saved = await SkillsIgnoresStorage().load(newIgnorePath);
      expect(saved.problems, isEmpty);
      expect(saved.ignores.skills.keys, equals(['new-skill']));
      // Check raw JSON too because SkillsIgnoresStorage.load omits skills with empty entry lists.
      final rawSkills =
          (jsonDecode(File(newIgnorePath).readAsStringSync())
                  as Map<String, dynamic>)[SkillsIgnores.skillsKey]
              as Map<String, dynamic>;
      expect(rawSkills.keys, equals(['new-skill']));
    });
  });
}
