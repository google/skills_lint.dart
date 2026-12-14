// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:skills_lint/skills_lint.dart';
import 'package:skills_lint/src/models/config_notification.dart';
import 'package:skills_lint/src/models/ignore_entry.dart';
import 'package:skills_lint/src/models/skills_ignores.dart';
import 'package:skills_lint/src/reporters/reporter.dart';
import 'package:skills_lint/src/session_ignores.dart';
import 'package:skills_lint/src/write/skills_ignores_storage.dart';
import 'package:skills_lint/src/write/write_boundary.dart';
import 'package:test/test.dart';

class _RecordingReporter extends Reporter {
  final List<String> ignoreFileErrors = [];
  final List<({String path, int entryCount, List<String> skills})> droppedEntries = [];
  final List<({String path, Object error})> baselineFailures = [];
  final List<({String action, String reason})> writeRefusals = [];
  final List<({String ruleId, String skillName, String ignorePath, String? subject})> staleIgnores =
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
  void onWriteRefused({required String action, required String reason}) {
    writeRefusals.add((action: action, reason: reason));
  }

  @override
  void onStaleIgnoreFound({
    required String ruleId,
    required String skillName,
    required String ignorePath,
    String? subject,
  }) {
    staleIgnores.add((
      ruleId: ruleId,
      skillName: skillName,
      ignorePath: ignorePath,
      subject: subject,
    ));
  }

  @override
  void onSessionComplete(
    List<ValidationResult> results, {
    List<SkillRule> customRules = const [],
    List<ConfigNotification> configNotifications = const [],
  }) {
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

  // Tests of loading, caching and stale reporting rather than confinement
  // let saves land anywhere.
  const unbounded = WriteBoundary.none();

  group('missing ignore files', () {
    test('does not create a missing configured ignore file on load', () async {
      final String customPath = p.join(tempDir.path, 'custom_ignore.json');
      final SessionIgnores store = createStore();

      final (:String ignorePath, :SkillsIgnores ignores) = await store.loadForTarget(
        localIgnoreFile: customPath,
        defaultDir: tempDir,
        boundary: unbounded,
      );

      expect(ignorePath, equals(customPath));
      expect(ignores.skills, isEmpty);
      expect(File(customPath).existsSync(), isFalse, reason: 'only save creates an ignore file');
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

    test(
      'reports save failures via onBaselineFailed and marks ignoreFileSavesSucceeded false without throwing',
      () async {
        final String unwritablePath = p.join(tempDir.path, 'missing-dir', 'baseline.json');
        final SessionIgnores store = createStore();
        expect(store.ignoreFileSavesSucceeded, isTrue);

        await store.save(unwritablePath, SkillsIgnores(skills: {}));

        expect(store.ignoreFileSavesSucceeded, isFalse);
        expect(reporter.baselineFailures, hasLength(1));
        expect(reporter.baselineFailures.single.path, equals(unwritablePath));
        expect(reporter.baselineFailures.single.error, isA<FileSystemException>());
      },
    );
  });

  group('root cache lifetime and finalization', () {
    test('shares cached ignores across root passes and reports stale entries once', () async {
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
      final ({String ignorePath, SkillsIgnores ignores}) first = await firstPass.loadForSkill(
        null,
        boundary: unbounded,
      );
      final ({String ignorePath, SkillsIgnores ignores}) second = await firstPass.loadForSkill(
        null,
        boundary: unbounded,
      );

      expect(first.ignorePath, equals(ignorePath));
      expect(second.ignorePath, equals(ignorePath));
      expect(identical(first.ignores, second.ignores), isTrue);

      first.ignores.skills['skill-a']!.single.used = true;
      await firstPass.finish();
      expect(reporter.staleIgnores, isEmpty);

      final RootIgnores secondPass = store.forRoot(rootDir);
      final ({String ignorePath, SkillsIgnores ignores}) third = await secondPass.loadForSkill(
        null,
        boundary: unbounded,
      );
      expect(third.ignorePath, equals(ignorePath));
      expect(identical(third.ignores, first.ignores), isTrue);
      expect(third.ignores.skills['skill-a']!.single.used, isTrue);

      store.reportStaleIgnores(
        validatedSkillsByIgnore: {
          ignorePath: {'skill-a'},
        },
        stoppedEarly: false,
      );
      store.reportStaleIgnores(
        validatedSkillsByIgnore: {
          ignorePath: {'skill-a'},
        },
        stoppedEarly: false,
      );

      expect(reporter.staleIgnores, hasLength(1));
      expect(reporter.staleIgnores.single.skillName, equals('skill-b'));
      expect(reporter.staleIgnores.single.ruleId, equals('rule-b'));
      expect(reporter.staleIgnores.single.ignorePath, equals(ignorePath));
    });

    test('omits unvalidated skills after an early stop while still saving renamed files', () async {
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
        boundary: unbounded,
      );

      store.recordRename(
        oldName: 'old-skill',
        newName: 'new-skill',
        ignores: loaded.ignores,
        oldIgnorePath: loaded.ignorePath,
        ignorePath: loaded.ignorePath,
      );
      await rootIgnores.finish();
      store.reportStaleIgnores(
        validatedSkillsByIgnore: {
          ignorePath: {'new-skill'},
        },
        stoppedEarly: true,
      );

      expect(reporter.staleIgnores, hasLength(1));
      expect(reporter.staleIgnores.single.skillName, equals('new-skill'));
      expect(reporter.staleIgnores.single.ignorePath, equals(ignorePath));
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
        boundary: unbounded,
      );
      loaded.ignores.skills['skill-a'] = [IgnoreEntry(fileName: 'SKILL.md', ruleId: 'rule-a')];

      await rootIgnores.finish();
      store.reportStaleIgnores(
        validatedSkillsByIgnore: {
          ignorePath: {'skill-a'},
        },
        stoppedEarly: false,
      );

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
        boundary: unbounded,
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

      await store.finishSkill(ignorePath: newIgnorePath, ignores: ignores);
      store.reportStaleIgnores(
        validatedSkillsByIgnore: {
          newIgnorePath: {'new-skill'},
        },
        stoppedEarly: false,
      );

      expect(reporter.droppedEntries, hasLength(1));
      expect(reporter.droppedEntries.single.path, equals(newIgnorePath));
      expect(reporter.staleIgnores, hasLength(1));
      expect(reporter.staleIgnores.single.skillName, equals('new-skill'));
      expect(reporter.staleIgnores.single.ignorePath, equals(newIgnorePath));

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

  group('write boundaries', () {
    test(
      'save refuses a shared file outside any boundary recorded for it, and reports it once',
      () async {
        final repo = Directory(p.join(tempDir.path, 'repo'))..createSync();
        final sub = Directory(p.join(repo.path, 'sub'))..createSync();
        final String sharedPath = p.join(repo.path, 'shared_ignore.json');
        File(sharedPath).writeAsStringSync('{"skills": {}}');
        final SessionIgnores store = createStore(generateBaseline: true);

        // The first target allows `repo/`, the second only `repo/sub/`.
        final (:String ignorePath, :SkillsIgnores ignores) = await store.loadForTarget(
          localIgnoreFile: sharedPath,
          defaultDir: repo,
          boundary: WriteBoundary(repo.path),
        );
        await store.loadForTarget(
          localIgnoreFile: sharedPath,
          defaultDir: sub,
          boundary: WriteBoundary(sub.path),
        );
        ignores.skills['foo'] = [IgnoreEntry(ruleId: 'invalid-skill-name', fileName: 'SKILL.md')];
        // Each target that shares the file tries to save it.
        await store.finishSkill(ignorePath: ignorePath, ignores: ignores);
        await store.finishSkill(ignorePath: ignorePath, ignores: ignores);

        expect(store.writeRefused, isTrue);
        expect(reporter.writeRefusals, hasLength(1));
        expect(reporter.writeRefusals.single.action, "write ignore file '$sharedPath'");
        expect(reporter.writeRefusals.single.reason, contains('outside'));
        expect(jsonDecode(File(sharedPath).readAsStringSync()), {'skills': <String, Object?>{}});
      },
    );

    test('save writes a file inside every boundary recorded for it', () async {
      final SessionIgnores store = createStore(generateBaseline: true);
      final (:String ignorePath, :SkillsIgnores ignores) = await store.loadForTarget(
        localIgnoreFile: null,
        defaultDir: tempDir,
        boundary: WriteBoundary(tempDir.path),
      );
      ignores.skills['foo'] = [IgnoreEntry(ruleId: 'invalid-skill-name', fileName: 'SKILL.md')];

      await store.finishSkill(ignorePath: ignorePath, ignores: ignores);

      expect(store.writeRefused, isFalse);
      expect(store.ignoreFileSavesSucceeded, isTrue);
      expect(reporter.writeRefusals, isEmpty);
      final IgnoresLoad reloaded = await SkillsIgnoresStorage().load(ignorePath);
      expect(reloaded.ignores.skills.keys, ['foo']);
    });
  });
}
