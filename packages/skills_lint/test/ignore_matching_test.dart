// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:skills_lint/skills_lint.dart';
import 'package:skills_lint/src/ignore_matching.dart';
import 'package:skills_lint/src/models/ignore_entry.dart';
import 'package:skills_lint/src/models/skills_ignores.dart';
import 'package:test/test.dart';

ValidationResult _resultFor(List<ValidationError> errors) =>
    ValidationResult(validationErrors: errors);

ValidationError _error({
  String ruleId = 'test-rule',
  String file = SkillContext.skillFileName,
  String? subject,
  bool isIgnored = false,
}) => ValidationError(
  ruleId: ruleId,
  file: file,
  subject: subject,
  message: 'problem',
  severity: AnalysisSeverity.error,
  isIgnored: isIgnored,
);

void main() {
  final skillDir = Directory(p.join(Directory.systemTemp.path, 'workspace', 'skills', 'my-skill'));

  group('applyIgnores', () {
    test('entry with a subject suppresses only the finding about that subject', () {
      final ValidationError first = _error(subject: 'first');
      final ValidationError second = _error(subject: 'second');
      final entry = IgnoreEntry(
        ruleId: 'test-rule',
        fileName: SkillContext.skillFileName,
        subject: 'first',
      );

      applyIgnores(_resultFor([first, second]), [entry], skillDir);

      expect(first.isIgnored, isTrue);
      expect(second.isIgnored, isFalse);
      expect(entry.used, isTrue);
    });

    test('entry without a subject suppresses every finding of the rule in the file', () {
      final ValidationError first = _error(subject: 'first');
      final ValidationError second = _error(subject: 'second');
      final wholeFile = IgnoreEntry(ruleId: 'test-rule', fileName: SkillContext.skillFileName);

      applyIgnores(_resultFor([first, second]), [wholeFile], skillDir);

      expect(first.isIgnored, isTrue);
      expect(second.isIgnored, isTrue);
      expect(wholeFile.used, isTrue);
    });

    test('matching subject entry wins over a whole-file entry regardless of order', () {
      for (final wholeFileFirst in const [true, false]) {
        final ValidationError error = _error(subject: 'docs/missing.md');
        final wholeFile = IgnoreEntry(ruleId: 'test-rule', fileName: SkillContext.skillFileName);
        final specific = IgnoreEntry(
          ruleId: 'test-rule',
          fileName: SkillContext.skillFileName,
          subject: 'docs/missing.md',
        );
        final entries = wholeFileFirst ? [wholeFile, specific] : [specific, wholeFile];

        applyIgnores(_resultFor([error]), entries, skillDir);

        expect(error.isIgnored, isTrue, reason: 'wholeFileFirst=$wholeFileFirst');
        expect(specific.used, isTrue, reason: 'wholeFileFirst=$wholeFileFirst');
        expect(wholeFile.used, isFalse, reason: 'wholeFileFirst=$wholeFileFirst');
      }
    });

    test('matches a nested file when written with forward slashes or backslashes', () {
      final String nestedAbsolute = p.join(skillDir.path, 'references', 'guide.md');
      for (final ignoreFileName in const ['references/guide.md', r'references\guide.md']) {
        final ValidationError error = _error(file: nestedAbsolute);
        final entry = IgnoreEntry(ruleId: 'test-rule', fileName: ignoreFileName);

        applyIgnores(_resultFor([error]), [entry], skillDir);

        expect(error.isIgnored, isTrue, reason: 'ignoreFileName=$ignoreFileName');
        expect(entry.used, isTrue, reason: 'ignoreFileName=$ignoreFileName');
      }
    });

    test('matches when the entry file name is the trailing segments of the absolute path', () {
      final String nestedAbsolute = p.join(skillDir.path, 'references', 'guide.md');
      final String trailingSegments = p.join('skills', 'my-skill', 'references', 'guide.md');
      final ValidationError matchedError = _error(file: nestedAbsolute);
      final matchingEntry = IgnoreEntry(ruleId: 'test-rule', fileName: trailingSegments);

      applyIgnores(_resultFor([matchedError]), [matchingEntry], skillDir);

      expect(matchedError.isIgnored, isTrue);
      expect(matchingEntry.used, isTrue);

      final ValidationError unmatchedError = _error(file: nestedAbsolute);
      final wrongPrefix = IgnoreEntry(
        ruleId: 'test-rule',
        fileName: p.join('other-skill', 'references', 'guide.md'),
      );

      applyIgnores(_resultFor([unmatchedError]), [wrongPrefix], skillDir);

      expect(unmatchedError.isIgnored, isFalse);
      expect(wrongPrefix.used, isFalse);
    });

    test('skips findings that are already ignored', () {
      final ValidationError error = _error(isIgnored: true);
      final entry = IgnoreEntry(ruleId: 'test-rule', fileName: SkillContext.skillFileName);

      applyIgnores(_resultFor([error]), [entry], skillDir);

      expect(entry.used, isFalse);
    });
  });

  group('baselineFileName', () {
    test('uses forward-slash relative paths for POSIX and Windows skill directories', () {
      expect(
        baselineFileName(
          p.posix.join('/skills', 'my-skill', 'references', 'guide.md'),
          Directory(p.posix.join('/skills', 'my-skill')),
          pathContext: p.posix,
        ),
        'references/guide.md',
      );
      expect(
        baselineFileName(
          p.posix.join('/skills', 'my-skill'),
          Directory(p.posix.join('/skills', 'my-skill')),
          pathContext: p.posix,
        ),
        '.',
      );
      expect(
        baselineFileName(
          p.windows.join(r'C:\skills', 'my-skill', 'references', 'guide.md'),
          Directory(p.windows.join(r'C:\skills', 'my-skill')),
          pathContext: p.windows,
        ),
        'references/guide.md',
      );
      expect(
        baselineFileName(
          p.windows.join(r'C:\skills', 'my-skill'),
          Directory(p.windows.join(r'C:\skills', 'my-skill')),
          pathContext: p.windows,
        ),
        '.',
      );
    });

    test('returns paths outside the skill directory normalized', () {
      final String outside = p.posix.join('/other', 'dir', '..', 'file.md');
      expect(
        baselineFileName(
          outside,
          Directory(p.posix.join('/skills', 'my-skill')),
          pathContext: p.posix,
        ),
        p.posix.join('/other', 'file.md'),
      );
    });
  });

  group('updateBaselineForSkill', () {
    test('records unsuppressed findings, skips ignored and unexpected-error, and deduplicates', () {
      final ignores = SkillsIgnores(
        skills: {
          'my-skill': [IgnoreEntry(ruleId: 'test-rule', fileName: 'SKILL.md', subject: 'dup')],
        },
      );
      final ValidationResult result = _resultFor([
        _error(file: p.join(skillDir.path, 'SKILL.md'), subject: 'dup'),
        _error(file: p.join(skillDir.path, 'references', 'guide.md'), subject: 'new-subject'),
        _error(file: p.join(skillDir.path, 'SKILL.md'), subject: 'ignored', isIgnored: true),
        _error(ruleId: Validator.unexpectedError),
      ]);

      updateBaselineForSkill(ignores, result, 'my-skill', skillDir);

      expect(ignores.skills['my-skill']!.map((e) => e.identity), [
        ('test-rule', 'SKILL.md', 'dup'),
        ('test-rule', 'references/guide.md', 'new-subject'),
      ]);
    });

    test('removes the skill key when no entries remain', () {
      final ignores = SkillsIgnores(skills: {'my-skill': []});
      updateBaselineForSkill(ignores, _resultFor(const []), 'my-skill', skillDir);

      expect(ignores.skills.containsKey('my-skill'), isFalse);
    });

    test('copies an unmodifiable entry list before adding new baseline entries', () {
      final ignores = SkillsIgnores(skills: {'my-skill': const <IgnoreEntry>[]});
      final ValidationResult result = _resultFor([_error(file: p.join(skillDir.path, 'SKILL.md'))]);

      updateBaselineForSkill(ignores, result, 'my-skill', skillDir);

      expect(ignores.skills['my-skill']!.map((e) => e.identity), [('test-rule', 'SKILL.md', null)]);
    });
  });
}
