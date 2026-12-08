// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:skills_lint/src/config_parser.dart';
import 'package:skills_lint/src/feature/yaml/yaml_limits.dart';
import 'package:skills_lint/src/models/analysis_severity.dart';
import 'package:skills_lint/src/models/ignore_entry.dart';
import 'package:skills_lint/src/models/output_format.dart';
import 'package:skills_lint/src/models/rule_config.dart';
import 'package:skills_lint/src/models/skill_context.dart';
import 'package:skills_lint/src/models/skill_rule.dart';
import 'package:skills_lint/src/models/skills_ignores.dart';
import 'package:skills_lint/src/models/validation_error.dart';
import 'package:skills_lint/src/pub_archive_loader.dart';
import 'package:skills_lint/src/reporters/reporter.dart';
import 'package:skills_lint/src/rules/pub_archive_includes_skill_rule.dart';
import 'package:skills_lint/src/rules/published_skill_name_rule.dart';
import 'package:skills_lint/src/rules/trailing_whitespace_rule.dart';
import 'package:skills_lint/src/validation_session.dart';
import 'package:skills_lint/src/validator.dart';
import 'package:test/test.dart';

import 'test_utils.dart';

ValidationSession createTestSession({
  Configuration? config,
  Map<String, RuleConfigPatch> resolvedRuleConfigs = const {},
  String? ignoreFileOverride,
  List<SkillRule> customRules = const [],
  bool printWarnings = true,
  bool fastFail = false,
  bool quiet = true,
  bool generateBaseline = false,
  bool fix = false,
  bool fixApply = false,
  OutputFormat format = OutputFormat.text,
  PubArchiveLoader? pubArchiveLoader,
}) => ValidationSession(
  config: config ?? const Configuration(),
  resolvedRuleConfigs: resolvedRuleConfigs,
  ignoreFileOverride: ignoreFileOverride,
  customRules: customRules,
  printWarnings: printWarnings,
  fastFail: fastFail,
  quiet: quiet,
  generateBaseline: generateBaseline,
  fix: fix,
  fixApply: fixApply,
  format: format,
  pubArchiveLoader: pubArchiveLoader,
);

void main() {
  group('ValidationSession', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('validation_session_test.');
    });

    tearDown(() async {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('validates a valid skill directory successfully', () async {
      final Directory skillDir = await createDummySkill(
        tempDir,
        name: 'valid-skill',
        skillContent:
            '${buildFrontmatter(name: 'valid-skill', description: 'A valid skill description.')}\n# Valid Skill\n',
      );

      final ValidationSession session = createTestSession();
      final bool shouldContinue = await session.processIndividualSkill(skillDir.path);

      expect(shouldContinue, isTrue);
      expect(session.anySkillsValidated, isTrue);
      expect(session.anyFailed, isFalse);
    });

    test('records failure on invalid skill and respects fastFail flag', () async {
      final Directory skillDir = await createDummySkill(
        tempDir,
        name: 'invalid_skill',
        skillContent:
            '${buildFrontmatter(name: 'Invalid_Skill_Name', description: 'A skill description.')}\n# Skill\n',
      );

      final ValidationSession session = createTestSession(fastFail: true);
      final bool shouldContinue = await session.processIndividualSkill(skillDir.path);

      expect(shouldContinue, isFalse);
      expect(session.anySkillsValidated, isTrue);
      expect(session.anyFailed, isTrue);
    });

    test('throws ArgumentError when fastFail and generateBaseline are both true', () {
      expect(
        () => createTestSession(fastFail: true, generateBaseline: true),
        throwsA(
          isA<ArgumentError>().having(
            (ArgumentError e) => e.message,
            'message',
            contains('Cannot combine fastFail with generateBaseline'),
          ),
        ),
      );
    });

    test('applies fix to SKILL.md and aligns directory name on disk when fixApply is true', () async {
      final pkgDir = Directory(p.join(tempDir.path, 'test_pkg'))..createSync(recursive: true);
      File(p.join(pkgDir.path, 'pubspec.yaml')).writeAsStringSync('name: test_pkg\n');

      final skillsDir = Directory(p.join(pkgDir.path, 'skills'))..createSync(recursive: true);
      final Directory skillDir = await createDummySkill(
        skillsDir,
        name: 'dart-test-pkg-setup',
        skillContent:
            '${buildFrontmatter(name: 'dart-test-pkg-setup', description: 'Setup skill.')}\n# Setup\n',
      );

      final ValidationSession session = createTestSession(
        fix: true,
        fixApply: true,
        resolvedRuleConfigs: {
          PublishedSkillNameRule.ruleName: const RuleConfigPatch(severity: AnalysisSeverity.error),
        },
      );

      final bool shouldContinue = await session.processIndividualSkill(skillDir.path);

      expect(shouldContinue, isTrue);
      expect(session.anySkillsValidated, isTrue);
      expect(session.anyFailed, isFalse);

      // Old directory should no longer exist; renamed directory should exist with updated SKILL.md.
      expect(skillDir.existsSync(), isFalse);
      final newDir = Directory(p.join(pkgDir.path, 'skills', 'test-pkg-setup'));
      expect(newDir.existsSync(), isTrue);
      final String content = File(p.join(newDir.path, 'SKILL.md')).readAsStringSync();
      expect(content, contains('name: test-pkg-setup'));
    });

    test('dry-run fix does not mutate SKILL.md or rename directory on disk', () async {
      final pkgDir = Directory(p.join(tempDir.path, 'test_pkg'))..createSync(recursive: true);
      File(p.join(pkgDir.path, 'pubspec.yaml')).writeAsStringSync('name: test_pkg\n');

      final skillsDir = Directory(p.join(pkgDir.path, 'skills'))..createSync(recursive: true);
      final Directory skillDir = await createDummySkill(
        skillsDir,
        name: 'dart-test-pkg-setup',
        skillContent:
            '${buildFrontmatter(name: 'dart-test-pkg-setup', description: 'Setup skill.')}\n# Setup\n',
      );

      final ValidationSession session = createTestSession(
        fix: true,
        resolvedRuleConfigs: {
          PublishedSkillNameRule.ruleName: const RuleConfigPatch(severity: AnalysisSeverity.error),
        },
      );

      final bool shouldContinue = await session.processIndividualSkill(skillDir.path);

      expect(shouldContinue, isTrue);
      expect(session.anySkillsValidated, isTrue);
      expect(session.anyFailed, isTrue);

      // Verify original directory and file contents remain intact.
      expect(skillDir.existsSync(), isTrue);
      final String content = File(p.join(skillDir.path, 'SKILL.md')).readAsStringSync();
      expect(content, contains('name: dart-test-pkg-setup'));
    });
    test('formatOutput produces non-empty output for text, json, and sarif formats', () async {
      final Directory skillDir = await createDummySkill(
        tempDir,
        name: 'sample-skill',
        skillContent: '${buildFrontmatter(name: "sample-skill")}\n# Sample\n',
      );

      final ValidationSession textSession = createTestSession(quiet: false);
      await textSession.processIndividualSkill(skillDir.path);
      final String textOutput = textSession.formatOutput();
      expect(textOutput, contains('Validating skill: sample-skill'));
      expect(textOutput, contains('Skill is valid.'));

      final ValidationSession jsonSession = createTestSession(format: OutputFormat.json);
      await jsonSession.processIndividualSkill(skillDir.path);
      final String jsonOutput = jsonSession.formatOutput();
      expect(jsonOutput, contains('"isValid": true'));

      final ValidationSession sarifSession = createTestSession(format: OutputFormat.sarif);
      await sarifSession.processIndividualSkill(skillDir.path);
      final String sarifOutput = sarifSession.formatOutput();
      expect(sarifOutput, contains('"version": "2.1.0"'));
    });

    test('reports a rule that throws as a tool error and checks the other skills', () async {
      final rootDir = Directory(p.join(tempDir.path, 'skills'))..createSync();
      await createDummySkill(
        rootDir,
        name: 'broken-skill',
        skillContent: '${buildFrontmatter(name: 'broken-skill')}\n# Skill\n',
      );
      await createDummySkill(
        rootDir,
        name: 'good-skill',
        skillContent: '${buildFrontmatter(name: 'good-skill')}\n# Skill\n',
      );

      final ValidationSession session = createTestSession(
        format: OutputFormat.json,
        customRules: [_ThrowingRule('broken-skill')],
      );
      await session.processSkillRoot(rootDir.path);

      expect(session.anyFailed, isTrue);
      final String output = session.formatOutput();
      final List<Map<String, Object?>> results = (jsonDecode(output) as List<Object?>)
          .cast<Map<String, Object?>>();
      Map<String, Object?> resultFor(String skillName) =>
          results.singleWhere((result) => result[ValidationResult.keySkillName] == skillName);
      expect(resultFor('good-skill')[ValidationResult.keyIsValid], isTrue, reason: output);
      expect(resultFor('broken-skill')[ValidationResult.keyIsValid], isFalse, reason: output);
      expect(
        jsonEncode(resultFor('broken-skill')),
        allOf(
          contains(Validator.unexpectedError),
          contains(Reporter.toolErrorPrefix),
          contains('boom in broken-skill'),
          contains('This is a bug in a custom rule'),
        ),
      );
    });

    test('runs the rules after a rule that throws on the same skill', () async {
      final Directory skillDir = await createDummySkill(
        tempDir,
        name: 'broken-skill',
        skillContent: '${buildFrontmatter(name: 'broken-skill')}\n# Skill\n',
      );

      final ValidationSession session = createTestSession(
        format: OutputFormat.json,
        customRules: [_ThrowingRule('broken-skill'), _ReportingRule()],
      );
      await session.processIndividualSkill(skillDir.path);

      final String output = session.formatOutput();
      final List<Map<String, Object?>> results = (jsonDecode(output) as List<Object?>)
          .cast<Map<String, Object?>>();
      expect(
        jsonEncode(results.single),
        allOf(contains(Validator.unexpectedError), contains(_ReportingRule.ruleName)),
        reason: output,
      );
    });

    test('--generate-baseline does not record a rule that throws', () async {
      final Directory skillDir = await createDummySkill(
        tempDir,
        name: 'broken-skill',
        skillContent: '${buildFrontmatter(name: 'broken-skill')}\n# Skill\n',
      );
      final String ignorePath = p.join(tempDir.path, 'ignores.json');

      await createTestSession(
        ignoreFileOverride: ignorePath,
        generateBaseline: true,
        customRules: [_ThrowingRule('broken-skill')],
      ).processIndividualSkill(skillDir.path);
      final ValidationSession nextRun = createTestSession(
        ignoreFileOverride: ignorePath,
        customRules: [_ThrowingRule('broken-skill')],
      );
      await nextRun.processIndividualSkill(skillDir.path);

      final String baseline = File(ignorePath).readAsStringSync();
      expect(baseline, isNot(contains(Validator.unexpectedError)));
      expect(nextRun.anyFailed, isTrue, reason: baseline);
    });

    test('--fix reports frontmatter nested too deeply and checks the other skills', () async {
      final rootDir = Directory(p.join(tempDir.path, 'skills'))..createSync();
      // The trailing spaces give --fix a change to plan, so the fixer reads
      // the frontmatter again.
      await createDummySkill(
        rootDir,
        name: 'deep-skill',
        skillContent:
            '---\nname: deep-skill\ndescription: d\nmetadata:\n  ${'- ' * 20000}x\n---\nBody   \n',
      );
      await createDummySkill(
        rootDir,
        name: 'good-skill',
        skillContent: '${buildFrontmatter(name: 'good-skill')}\n# Skill\n',
      );

      final ValidationSession session = createTestSession(
        format: OutputFormat.json,
        fix: true,
        resolvedRuleConfigs: {
          TrailingWhitespaceRule.ruleName: const RuleConfigPatch(severity: AnalysisSeverity.error),
        },
      );
      await session.processSkillRoot(rootDir.path);

      final String output = session.formatOutput();
      expect(output, contains('nests more than ${YamlLimits.maxDepth} levels deep'));
      expect(output, contains('"skillName": "good-skill"'));
    });

    test(
      'reports a YAML loader error for one skill, checks later skills, and emits SARIF',
      () async {
        final rootDir = Directory(p.join(tempDir.path, 'skills'))..createSync();
        await createDummySkill(
          rootDir,
          name: 'a-bad-skill',
          skillContent:
              '---\nname: a-bad-skill\ndescription: Use when testing.\nk: !!float 1\n---\n# A\n',
        );
        await createDummySkill(
          rootDir,
          name: 'b-good-skill',
          skillContent: '${buildFrontmatter(name: 'b-good-skill')}\n# B\n',
        );

        final ValidationSession session = createTestSession(format: OutputFormat.sarif);
        await session.processSkillRoot(rootDir.path);

        expect(session.anyFailed, isTrue);
        expect(
          session.results.map((r) => p.basename(r.context!.directory.path)),
          containsAll(['a-bad-skill', 'b-good-skill']),
        );
        final sarif = jsonDecode(session.formatOutput()) as Map<String, Object?>;
        final runs = sarif['runs']! as List<Object?>;
        final run = runs.single! as Map<String, Object?>;
        final results = run['results']! as List<Object?>;
        expect(
          results.cast<Map<String, Object?>>().map((r) => r['ruleId']),
          contains('valid-yaml-metadata'),
        );
      },
    );

    test('records a failure and continues when the skills root cannot be listed', () async {
      final rootDir = Directory(p.join(tempDir.path, 'unlistable'))..createSync();
      await createDummySkill(
        rootDir,
        name: 'some-skill',
        skillContent: '${buildFrontmatter(name: 'some-skill')}\n# Skill\n',
      );
      _chmod('000', rootDir.path);
      addTearDown(() => _chmod('755', rootDir.path));

      final ValidationSession session = createTestSession();
      final bool shouldContinue = await session.processSkillRoot(rootDir.path);

      expect(shouldContinue, isTrue);
      expect(session.anyFailed, isTrue);
      expect(
        session.results.expand((r) => r.validationErrors).map((e) => e.message),
        contains(contains('Failed to list children of')),
      );
      // Skipped on Windows: the test removes permissions with the POSIX `chmod`
      // command (see `_chmod`), which Windows does not provide, and NTFS access
      // is controlled by ACLs rather than mode bits.
    }, testOn: '!windows');

    test('continues when the custom ignore file and baseline cannot be written', () async {
      final Directory skillDir = await createDummySkill(
        tempDir,
        name: 'baseline-skill',
        skillContent: '${buildFrontmatter(name: 'Bad_Name')}\n# Skill\n',
      );
      // The parent directory does not exist, so both the empty ignore file
      // created on load and the baseline written afterwards fail with a
      // FileSystemException.
      final String ignorePath = p.join(tempDir.path, 'missing-dir', 'ignores.json');

      final ValidationSession session = createTestSession(
        ignoreFileOverride: ignorePath,
        generateBaseline: true,
      );
      final bool shouldContinue = await session.processIndividualSkill(skillDir.path);

      expect(shouldContinue, isTrue);
      expect(session.anySkillsValidated, isTrue);
      expect(File(ignorePath).existsSync(), isFalse);
    });

    test('leaves the skill directory in place when the rename fails', () async {
      final pkgDir = Directory(p.join(tempDir.path, 'test_pkg'))..createSync(recursive: true);
      File(p.join(pkgDir.path, 'pubspec.yaml')).writeAsStringSync('name: test_pkg\n');
      final skillsDir = Directory(p.join(pkgDir.path, 'skills'))..createSync(recursive: true);
      final Directory skillDir = await createDummySkill(
        skillsDir,
        name: 'dart-test-pkg-setup',
        skillContent:
            '${buildFrontmatter(name: 'dart-test-pkg-setup', description: 'Setup skill.')}\n# Setup\n',
      );
      // A read-only parent lets the fixer rewrite SKILL.md but makes the
      // directory rename fail with a FileSystemException.
      _chmod('555', skillsDir.path);
      addTearDown(() => _chmod('755', skillsDir.path));

      final ValidationSession session = createTestSession(
        fix: true,
        fixApply: true,
        resolvedRuleConfigs: {
          PublishedSkillNameRule.ruleName: const RuleConfigPatch(severity: AnalysisSeverity.error),
        },
      );
      final bool shouldContinue = await session.processIndividualSkill(skillDir.path);

      expect(shouldContinue, isTrue);
      expect(skillDir.existsSync(), isTrue);
      expect(Directory(p.join(skillsDir.path, 'test-pkg-setup')).existsSync(), isFalse);
      // Skipped on Windows: the test removes permissions with the POSIX `chmod`
      // command (see `_chmod`), which Windows does not provide, and NTFS access
      // is controlled by ACLs rather than mode bits.
    }, testOn: '!windows');

    group('ignore entries for a custom rule', () {
      late Directory skillDir;

      setUp(() async {
        skillDir = await createDummySkill(
          tempDir,
          name: 'my-skill',
          skillContent: buildFrontmatter(name: 'my-skill'),
        );
      });

      /// Validates the skill with [_TwoSubjectsRule] and returns the subjects
      /// of its errors that no entry in [ignoring] suppresses.
      Future<List<String?>> unsuppressedSubjects({
        List<Map<String, String>> ignoring = const [],
        bool generateBaseline = false,
      }) async {
        File(p.join(skillDir.path, defaultIgnoreFileName)).writeAsStringSync(
          jsonEncode({
            SkillsIgnores.skillsKey: {'my-skill': ignoring},
          }),
        );
        final ValidationSession session = createTestSession(
          customRules: [_TwoSubjectsRule()],
          generateBaseline: generateBaseline,
        );
        await session.processIndividualSkill(skillDir.path);
        return [
          for (final ValidationError error in session.results.single.validationErrors)
            if (error.ruleId == _TwoSubjectsRule.ruleName && !error.isIgnored) error.subject,
        ];
      }

      const Map<String, String> wholeFile = {
        IgnoreEntry.ruleIdKey: _TwoSubjectsRule.ruleName,
        IgnoreEntry.fileNameKey: 'SKILL.md',
      };

      test('are written to a baseline with each subject', () async {
        await unsuppressedSubjects(generateBaseline: true);

        final ignores = SkillsIgnores.fromJson(
          jsonDecode(File(p.join(skillDir.path, defaultIgnoreFileName)).readAsStringSync())
              as Map<String, dynamic>,
        );
        expect(ignores.skills['my-skill']!.map((entry) => entry.subject), ['first', 'second']);
      });

      test('with a subject suppress only the error about it', () async {
        final List<String?> left = await unsuppressedSubjects(
          ignoring: [
            {...wholeFile, IgnoreEntry.subjectKey: 'first'},
          ],
        );

        expect(left, ['second']);
      });

      test('without a subject suppress every error of the rule in the file', () async {
        expect(await unsuppressedSubjects(ignoring: [wholeFile]), isEmpty);
      });
    });

    group('ignore entries for a nested file', () {
      late Directory skillDir;

      setUp(() async {
        skillDir = await createDummySkill(
          tempDir,
          name: 'my-skill',
          skillContent: buildFrontmatter(name: 'my-skill'),
        );
      });

      String ignorePath() => p.join(skillDir.path, defaultIgnoreFileName);

      /// Validates the skill with [_NestedFileRule], ignoring its error with
      /// an entry whose `file_name` is [fileName], and returns whether the
      /// error is suppressed.
      Future<bool> isSuppressedBy(String fileName) async {
        File(ignorePath()).writeAsStringSync(
          jsonEncode({
            SkillsIgnores.skillsKey: {
              'my-skill': [
                {
                  IgnoreEntry.ruleIdKey: _NestedFileRule.ruleName,
                  IgnoreEntry.fileNameKey: fileName,
                },
              ],
            },
          }),
        );
        final ValidationSession session = createTestSession(customRules: [_NestedFileRule()]);
        await session.processIndividualSkill(skillDir.path);
        return session.results.single.validationErrors
            .singleWhere((error) => error.ruleId == _NestedFileRule.ruleName)
            .isIgnored;
      }

      test('are written to a baseline with forward slashes', () async {
        final ValidationSession session = createTestSession(
          customRules: [_NestedFileRule()],
          generateBaseline: true,
        );
        await session.processIndividualSkill(skillDir.path);

        final ignores = SkillsIgnores.fromJson(
          jsonDecode(File(ignorePath()).readAsStringSync()) as Map<String, dynamic>,
        );
        expect(ignores.skills['my-skill']!.map((entry) => entry.fileName), ['references/guide.md']);
      });

      test('are named with forward slashes for a Windows skill directory', () {
        expect(
          ValidationSession.baselineFileName(
            r'C:\skills\my-skill\references\guide.md',
            Directory(r'C:\skills\my-skill'),
            pathContext: p.windows,
          ),
          'references/guide.md',
        );
        expect(
          ValidationSession.baselineFileName(
            r'C:\skills\my-skill',
            Directory(r'C:\skills\my-skill'),
            pathContext: p.windows,
          ),
          '.',
        );
      });

      test('match when written with forward slashes', () async {
        expect(await isSuppressedBy('references/guide.md'), isTrue);
      });

      test('match when written with backslashes on Windows', () async {
        expect(await isSuppressedBy(r'references\guide.md'), isTrue);
      });
    });

    group('reportStaleIgnores', () {
      test('reports stale entries once across targets for direct callers', () async {
        final Directory root1 = await Directory(p.join(tempDir.path, 'root1')).create();
        final Directory root2 = await Directory(p.join(tempDir.path, 'root2')).create();
        await createDummySkill(
          root1,
          name: 'skill-a',
          skillContent: '${buildFrontmatter(name: 'skill-a')}Body\n',
        );
        await createDummySkill(
          root2,
          name: 'skill-b',
          skillContent: '${buildFrontmatter(name: 'Skill_B')}Body\n',
        );
        final String ignorePath = p.join(tempDir.path, 'shared.json');
        await File(ignorePath).writeAsString(
          jsonEncode({
            SkillsIgnores.skillsKey: {
              'skill-a': [
                {IgnoreEntry.ruleIdKey: 'invalid-skill-name', IgnoreEntry.fileNameKey: 'SKILL.md'},
              ],
              'skill-b': [
                {IgnoreEntry.ruleIdKey: 'invalid-skill-name', IgnoreEntry.fileNameKey: 'SKILL.md'},
              ],
              'missing-skill': [
                {IgnoreEntry.ruleIdKey: 'invalid-skill-name', IgnoreEntry.fileNameKey: 'SKILL.md'},
              ],
            },
          }),
        );

        final out = CapturedOutput();
        await IOOverrides.runZoned(() async {
          final ValidationSession session = createTestSession(ignoreFileOverride: ignorePath);
          await session.processSkillRoot(root1.path);
          await session.processSkillRoot(root2.path);
          session.reportStaleIgnores();
          // Calling reportStaleIgnores again must not emit duplicates.
          session.reportStaleIgnores();
        }, stdout: () => out);

        final List<String> staleLines = out.buffer
            .toString()
            .split('\n')
            .where((line) => line.startsWith('Stale ignore entry'))
            .toList();
        final String expectedIgnorePath = p.normalize(ignorePath);
        expect(
          staleLines,
          unorderedEquals([
            reportsStaleIgnore(
              ruleId: 'invalid-skill-name',
              skillName: 'skill-a',
              ignorePath: expectedIgnorePath,
            ),
            reportsStaleIgnore(
              ruleId: 'invalid-skill-name',
              skillName: 'missing-skill',
              ignorePath: expectedIgnorePath,
            ),
          ]),
        );
      });

      test(
        'reports one stale line naming the ignore file when two roots share a skill name',
        () async {
          final Directory root1 = await Directory(p.join(tempDir.path, 'root1')).create();
          final Directory root2 = await Directory(p.join(tempDir.path, 'root2')).create();
          for (final root in [root1, root2]) {
            await createDummySkill(
              root,
              name: 'dup-skill',
              skillContent: '${buildFrontmatter(name: 'dup-skill')}Body\n',
            );
          }
          final String ignorePath = p.join(tempDir.path, 'shared.json');
          await File(ignorePath).writeAsString(
            jsonEncode({
              SkillsIgnores.skillsKey: {
                'dup-skill': [
                  {
                    IgnoreEntry.ruleIdKey: 'invalid-skill-name',
                    IgnoreEntry.fileNameKey: 'SKILL.md',
                  },
                ],
              },
            }),
          );

          final out = CapturedOutput();
          await IOOverrides.runZoned(() async {
            final ValidationSession session = createTestSession(ignoreFileOverride: ignorePath);
            await session.processSkillRoot(root1.path);
            await session.processSkillRoot(root2.path);
            session.reportStaleIgnores();
          }, stdout: () => out);

          final List<String> staleLines = out.buffer
              .toString()
              .split('\n')
              .where((line) => line.startsWith('Stale ignore entry'))
              .toList();
          expect(staleLines, [
            reportsStaleIgnore(
              ruleId: 'invalid-skill-name',
              skillName: 'dup-skill',
              ignorePath: p.normalize(ignorePath),
            ),
          ]);
        },
      );

      test('after a fast-fail stop, reports stale entries for validated skills only', () async {
        final Directory root = await Directory(p.join(tempDir.path, 'skills')).create();
        await createDummySkill(
          root,
          name: 'a-valid',
          skillContent: '${buildFrontmatter(name: 'a-valid')}Body\n',
        );
        await createDummySkill(
          root,
          name: 'b-broken',
          skillContent: '${buildFrontmatter(name: 'Bad_Name')}Body\n',
        );
        await createDummySkill(
          root,
          name: 'c-unreached',
          skillContent: '${buildFrontmatter(name: 'Still_Bad')}Body\n',
        );
        final String rootIgnorePath = p.join(root.path, defaultIgnoreFileName);
        await File(rootIgnorePath).writeAsString(
          jsonEncode({
            SkillsIgnores.skillsKey: {
              'a-valid': [
                {IgnoreEntry.ruleIdKey: 'invalid-skill-name', IgnoreEntry.fileNameKey: 'SKILL.md'},
              ],
              'c-unreached': [
                {IgnoreEntry.ruleIdKey: 'invalid-skill-name', IgnoreEntry.fileNameKey: 'SKILL.md'},
              ],
            },
          }),
        );

        final out = CapturedOutput();
        await IOOverrides.runZoned(
          () async {
            final ValidationSession session = createTestSession(fastFail: true);
            await session.processSkillRoot(root.path);
            session.reportStaleIgnores();
          },
          stdout: () => out,
          stderr: CapturedOutput.new,
        );

        final List<String> staleLines = out.buffer
            .toString()
            .split('\n')
            .where((line) => line.startsWith('Stale ignore entry'))
            .toList();
        expect(staleLines, [
          reportsStaleIgnore(
            ruleId: 'invalid-skill-name',
            skillName: 'a-valid',
            ignorePath: p.normalize(rootIgnorePath),
          ),
        ]);
      });

      test('emits nothing when generateBaseline is true', () async {
        final Directory root = await Directory(p.join(tempDir.path, 'skills')).create();
        await createDummySkill(
          root,
          name: 'valid-skill',
          skillContent: '${buildFrontmatter(name: 'valid-skill')}Body\n',
        );
        await File(p.join(root.path, defaultIgnoreFileName)).writeAsString(
          jsonEncode({
            SkillsIgnores.skillsKey: {
              'valid-skill': [
                {IgnoreEntry.ruleIdKey: 'invalid-skill-name', IgnoreEntry.fileNameKey: 'SKILL.md'},
              ],
              'removed-skill': [
                {IgnoreEntry.ruleIdKey: 'invalid-skill-name', IgnoreEntry.fileNameKey: 'SKILL.md'},
              ],
            },
          }),
        );

        final out = CapturedOutput();
        await IOOverrides.runZoned(() async {
          final ValidationSession session = createTestSession(generateBaseline: true);
          await session.processSkillRoot(root.path);
          session.reportStaleIgnores();
        }, stdout: () => out);

        final List<String> staleLines = out.buffer
            .toString()
            .split('\n')
            .where((line) => line.startsWith('Stale ignore entry'))
            .toList();
        expect(staleLines, isEmpty, reason: 'Baseline generation must not report stale entries.');
      });

      test('scopes validated skill paths to the ignore file that validated each skill', () async {
        final Directory root1 = await Directory(p.join(tempDir.path, 'root1')).create();
        final Directory root2 = await Directory(p.join(tempDir.path, 'root2')).create();
        await createDummySkill(
          root1,
          name: 'skill-a',
          skillContent: '${buildFrontmatter(name: 'skill-a')}Body\n',
        );
        await createDummySkill(
          root2,
          name: 'skill-b',
          skillContent: '${buildFrontmatter(name: 'skill-b')}Body\n',
        );
        // root2's ignore file references skill-a, which was only validated with root1's file.
        final String root2IgnorePath = p.join(root2.path, defaultIgnoreFileName);
        await File(root2IgnorePath).writeAsString(
          jsonEncode({
            SkillsIgnores.skillsKey: {
              'skill-a': [
                {IgnoreEntry.ruleIdKey: 'invalid-skill-name', IgnoreEntry.fileNameKey: 'SKILL.md'},
              ],
            },
          }),
        );

        final out = CapturedOutput();
        await IOOverrides.runZoned(() async {
          final ValidationSession session = createTestSession();
          await session.processSkillRoot(root1.path);
          await session.processSkillRoot(root2.path);
          session.reportStaleIgnores();
        }, stdout: () => out);

        final List<String> staleLines = out.buffer
            .toString()
            .split('\n')
            .where((line) => line.startsWith('Stale ignore entry'))
            .toList();
        expect(staleLines, [
          reportsStaleIgnore(
            ruleId: 'invalid-skill-name',
            skillName: 'skill-a',
            ignorePath: p.normalize(root2IgnorePath),
          ),
        ]);
      });

      test(
        'reports stale entries under the renamed ignore file path when --fix moves a skill ignore file',
        () async {
          final pkgDir = Directory(p.join(tempDir.path, 'test_pkg'))..createSync(recursive: true);
          File(p.join(pkgDir.path, 'pubspec.yaml')).writeAsStringSync('name: test_pkg\n');
          final skillsDir = Directory(p.join(pkgDir.path, 'skills'))..createSync(recursive: true);
          final Directory skillDir = await createDummySkill(
            skillsDir,
            name: 'dart-test-pkg-setup',
            skillContent:
                '${buildFrontmatter(name: 'dart-test-pkg-setup', description: 'Setup skill.')}\n'
                '# Setup\n',
          );
          await File(p.join(skillDir.path, defaultIgnoreFileName)).writeAsString(
            jsonEncode({
              SkillsIgnores.skillsKey: {
                'dart-test-pkg-setup': [
                  {
                    IgnoreEntry.ruleIdKey: 'check-relative-paths',
                    IgnoreEntry.fileNameKey: 'SKILL.md',
                  },
                ],
              },
            }),
          );

          final out = CapturedOutput();
          await IOOverrides.runZoned(() async {
            final ValidationSession session = createTestSession(
              fix: true,
              fixApply: true,
              resolvedRuleConfigs: {
                PublishedSkillNameRule.ruleName: const RuleConfigPatch(
                  severity: AnalysisSeverity.error,
                ),
              },
            );
            await session.processIndividualSkill(skillDir.path);
            session.reportStaleIgnores();
          }, stdout: () => out);

          final List<String> staleLines = out.buffer
              .toString()
              .split('\n')
              .where((line) => line.startsWith('Stale ignore entry'))
              .toList();
          final String expectedRenamedIgnorePath = p.normalize(
            p.join(skillsDir.path, 'test-pkg-setup', defaultIgnoreFileName),
          );
          expect(staleLines, [
            reportsStaleIgnore(
              ruleId: 'check-relative-paths',
              skillName: 'test-pkg-setup',
              ignorePath: expectedRenamedIgnorePath,
            ),
          ]);
        },
      );
    });
  });

  group('pub archive', () {
    late Directory skillsDir;

    setUp(() async {
      final Directory packageDir = await Directory.systemTemp.createTemp('session_pub_archive.');
      addTearDown(() => packageDir.delete(recursive: true));
      await File(p.join(packageDir.path, 'pubspec.yaml')).writeAsString('name: my_pkg\n');
      skillsDir = Directory(p.join(packageDir.path, 'skills'));
      for (final name in ['my-pkg-a', 'my-pkg-b']) {
        await createDummySkill(
          skillsDir,
          name: name,
          skillContent: buildFrontmatter(name: name),
        );
      }
    });

    test('is not built when pub-archive-includes-skill is disabled', () async {
      final pub = FakePub();
      final ValidationSession session = createTestSession(
        pubArchiveLoader: PubArchiveLoader(runProcess: pub.run),
      );

      await session.processSkillRoot(skillsDir.path);

      expect(session.anyFailed, isFalse);
      expect(pub.workingDirectories, isEmpty);
    });

    test('is built once for all skills in a package and reaches the rule', () async {
      final pub = FakePub(archiveFiles: ['skills/my-pkg-a/SKILL.md']);
      final ValidationSession session = createTestSession(
        resolvedRuleConfigs: {
          PubArchiveIncludesSkillRule.ruleName: const RuleConfigPatch(
            severity: AnalysisSeverity.error,
          ),
        },
        pubArchiveLoader: PubArchiveLoader(runProcess: pub.run),
      );

      await session.processSkillRoot(skillsDir.path);

      expect(pub.workingDirectories, hasLength(1));
      expect(session.results.expand((r) => r.validationErrors).map((e) => e.message), [
        startsWith('skills/my-pkg-b/SKILL.md is not in the package pub publishes'),
      ]);
    });
  });
}

/// Sets POSIX permission [mode] on [path].
void _chmod(String mode, String path) {
  final ProcessResult result = Process.runSync('chmod', [mode, path]);
  if (result.exitCode != 0) {
    throw StateError('chmod $mode $path failed: ${result.stderr}');
  }
}

/// A custom rule that reports two errors in `SKILL.md`, with the subjects
/// `first` and `second`.
class _TwoSubjectsRule extends SkillRule {
  static const String ruleName = 'two-subjects';

  @override
  String get name => ruleName;

  @override
  AnalysisSeverity get severity => AnalysisSeverity.error;

  @override
  Future<List<ValidationError>> validate(SkillContext context) async => [
    for (final subject in ['first', 'second'])
      ValidationError(
        ruleId: name,
        severity: severity,
        file: SkillContext.skillFileName,
        message: 'Error about $subject.',
        subject: subject,
      ),
  ];
}

/// Reports one error on `references/guide.md` inside the skill directory.
class _NestedFileRule extends SkillRule {
  static const String ruleName = 'nested-file';

  @override
  String get name => ruleName;

  @override
  AnalysisSeverity get severity => AnalysisSeverity.error;

  @override
  Future<List<ValidationError>> validate(SkillContext context) async => [
    ValidationError(
      ruleId: name,
      severity: severity,
      file: p.join(context.directory.path, 'references', 'guide.md'),
      message: 'Error in a nested file.',
    ),
  ];
}

/// A rule that throws for the skill named [failingSkill].
class _ThrowingRule extends SkillRule {
  _ThrowingRule(this.failingSkill);

  final String failingSkill;

  @override
  final String name = 'throwing-rule';

  @override
  final AnalysisSeverity severity = AnalysisSeverity.error;

  @override
  Future<List<ValidationError>> validate(SkillContext context) async {
    if (p.basename(context.directory.path) == failingSkill) {
      throw StateError('boom in $failingSkill');
    }
    return const [];
  }
}

/// A rule that reports one error on every skill.
class _ReportingRule extends SkillRule {
  static const String ruleName = 'reporting-rule';

  @override
  final String name = ruleName;

  @override
  final AnalysisSeverity severity = AnalysisSeverity.error;

  @override
  Future<List<ValidationError>> validate(SkillContext context) async => [
    ValidationError(
      ruleId: name,
      severity: severity,
      file: p.join(context.directory.path, SkillContext.skillFileName),
      message: 'Reported after the throwing rule.',
    ),
  ];
}
