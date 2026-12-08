// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:skills_lint/src/models/ignore_entry.dart';
import 'package:skills_lint/src/models/skills_ignores.dart';
import 'package:test/test.dart';

void main() {
  group('IgnoreEntry Serialization', () {
    test('toJson serializes rule_id and file_name and omits null subject', () {
      final entry = IgnoreEntry(ruleId: 'description_too_long', fileName: 'SKILL.md');
      final Map<String, dynamic> json = entry.toJson();
      expect(json[IgnoreEntry.ruleIdKey], equals('description_too_long'));
      expect(json[IgnoreEntry.fileNameKey], equals('SKILL.md'));
      expect(json.containsKey(IgnoreEntry.subjectKey), isFalse);
      expect(json.containsKey('used'), isFalse); // Suppressed
    });

    test('toJson serializes non-null subject', () {
      final entry = IgnoreEntry(
        ruleId: 'check-relative-paths',
        fileName: 'SKILL.md',
        subject: '../../RULES.md',
      );
      final Map<String, dynamic> json = entry.toJson();
      expect(json[IgnoreEntry.subjectKey], equals('../../RULES.md'));
    });

    test('tryParse parses valid entries and describes malformed ones', () {
      final ({IgnoreEntry? entry, String? problem}) withoutSubject = IgnoreEntry.tryParse(const {
        IgnoreEntry.ruleIdKey: 'description-too-long',
        IgnoreEntry.fileNameKey: 'SKILL.md',
      });
      expect(withoutSubject.problem, isNull);
      expect(withoutSubject.entry?.ruleId, equals('description-too-long'));
      expect(withoutSubject.entry?.fileName, equals('SKILL.md'));
      expect(withoutSubject.entry?.subject, isNull);
      expect(withoutSubject.entry?.used, isFalse);

      final ({IgnoreEntry? entry, String? problem}) valid = IgnoreEntry.tryParse(const {
        IgnoreEntry.ruleIdKey: 'rule1',
        IgnoreEntry.fileNameKey: 'SKILL.md',
        IgnoreEntry.subjectKey: 'a.md',
      });
      expect(valid.problem, isNull);
      expect(valid.entry?.ruleId, equals('rule1'));
      expect(valid.entry?.fileName, equals('SKILL.md'));
      expect(valid.entry?.subject, equals('a.md'));

      expect(IgnoreEntry.tryParse('not a map').problem, equals('must be a JSON object.'));
      expect(
        IgnoreEntry.tryParse(const {IgnoreEntry.ruleIdKey: 123}).problem,
        equals('"rule_id" must be a string; missing "file_name".'),
      );
      expect(
        IgnoreEntry.tryParse(const {IgnoreEntry.ruleIdKey: 'rule1'}).problem,
        equals('missing "file_name".'),
      );
      expect(
        IgnoreEntry.tryParse(const {IgnoreEntry.fileNameKey: 3}).problem,
        equals('missing "rule_id"; "file_name" must be a string.'),
      );
      expect(
        IgnoreEntry.tryParse(const {
          IgnoreEntry.ruleIdKey: 'rule1',
          IgnoreEntry.fileNameKey: 'SKILL.md',
          IgnoreEntry.subjectKey: 42,
        }).problem,
        equals('"subject" must be a string.'),
      );
    });
  });

  group('SkillsIgnores Serialization', () {
    test('toJson serializes nested skills map', () {
      final entry = IgnoreEntry(ruleId: 'rule1', fileName: 'file1.md');
      final ignores = SkillsIgnores(
        skills: {
          'skill-a': [entry],
        },
      );
      final Map<String, dynamic> json = ignores.toJson();

      expect(json.containsKey(SkillsIgnores.skillsKey), isTrue);
      final skillsJson = json[SkillsIgnores.skillsKey] as Map<String, dynamic>;
      expect(skillsJson.containsKey('skill-a'), isTrue);
      final skillAList = skillsJson['skill-a'] as List<dynamic>;
      final firstItem = skillAList[0] as Map<String, dynamic>;
      expect(firstItem[IgnoreEntry.ruleIdKey], equals('rule1'));
    });
  });

  group('SkillsIgnores.renameSkill', () {
    test('keeps moved entries that differ from existing ones only by subject', () {
      final ignores = SkillsIgnores(
        skills: {
          'old': [
            IgnoreEntry(ruleId: 'check-relative-paths', fileName: 'SKILL.md', subject: 'b.md'),
          ],
          'new': [
            IgnoreEntry(ruleId: 'check-relative-paths', fileName: 'SKILL.md', subject: 'a.md'),
          ],
        },
      );

      expect(ignores.renameSkill('old', 'new'), isTrue);

      expect(ignores.skills.keys, ['new']);
      expect(ignores.skills['new']!.map((e) => e.subject), unorderedEquals(['a.md', 'b.md']));
    });

    test('drops a moved entry that covers the same findings as an existing one', () {
      final ignores = SkillsIgnores(
        skills: {
          'old': [IgnoreEntry(ruleId: 'r', fileName: 'SKILL.md', subject: 'a.md')],
          'new': [IgnoreEntry(ruleId: 'r', fileName: 'SKILL.md', subject: 'a.md')],
        },
      );

      ignores.renameSkill('old', 'new');

      expect(ignores.skills['new'], hasLength(1));
    });
  });
}
