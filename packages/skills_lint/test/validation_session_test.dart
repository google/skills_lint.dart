// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:skills_lint/src/config_parser.dart';
import 'package:skills_lint/src/config_source.dart';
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
import 'package:skills_lint/src/reporters/error_prefixes.dart';
import 'package:skills_lint/src/reporters/result_encoders.dart';
import 'package:skills_lint/src/rules/name_format_rule.dart';
import 'package:skills_lint/src/rules/pub_archive_includes_skill_rule.dart';
import 'package:skills_lint/src/rules/published_skill_name_rule.dart';
import 'package:skills_lint/src/rules/relative_paths_rule.dart';
import 'package:skills_lint/src/rules/trailing_whitespace_rule.dart';
import 'package:skills_lint/src/validation_session.dart';
import 'package:skills_lint/src/validator.dart';
import 'package:skills_lint/src/write/skills_ignores_storage.dart';
import 'package:test/test.dart';

import 'src/fake_skill_writers.dart';
import 'test_utils.dart';

void main() {
  _defineOverlappingTargetTests();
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

      await session.processIndividualSkill(skillDir.path);
      await session.processSkillRoot(skillsDir.path);
      await session.processIndividualSkill(newDir.path);
      expect(session.results, hasLength(1));
      expect(session.anyFailed, isFalse);
      final ValidationSession nextSession = createTestSession(
        resolvedRuleConfigs: {
          PublishedSkillNameRule.ruleName: const RuleConfigPatch(severity: AnalysisSeverity.error),
        },
      );
      await nextSession.processIndividualSkill(newDir.path);
      expect(nextSession.anyFailed, isFalse);
    });

    test('rechecks sibling links after fixing an overlapping target rename', () async {
      await File(p.join(tempDir.path, 'pubspec.yaml')).writeAsString('name: test_pkg\n');
      final Directory root = await Directory(p.join(tempDir.path, 'skills')).create();
      final Directory reader = await createDummySkill(
        root,
        name: 'test-pkg-reader',
        skillContent:
            '${buildFrontmatter(name: 'test-pkg-reader')}[setup](../dart-test-pkg-setup/SKILL.md)\n',
      );
      final Directory setup = await createDummySkill(
        root,
        name: 'dart-test-pkg-setup',
        skillContent: '${buildFrontmatter(name: 'dart-test-pkg-setup')}Body\n',
      );
      final ValidationSession session = createTestSession(
        fix: true,
        fixApply: true,
        resolvedRuleConfigs: {
          PublishedSkillNameRule.ruleName: const RuleConfigPatch(severity: AnalysisSeverity.error),
          RelativePathsRule.ruleName: const RuleConfigPatch(severity: AnalysisSeverity.error),
        },
      );
      await session.processIndividualSkill(reader.path);
      expect(session.anyFailed, isFalse);
      await session.processIndividualSkill(setup.path);
      await session.processSkillRoot(root.path);
      await session.processIndividualSkill(setup.path);

      expect(session.results, hasLength(2));
      expect(session.results.first.validationErrors.single.ruleId, RelativePathsRule.ruleName);
      expect(session.results.last.isValid, isTrue);
      expect(session.anyFailed, isTrue);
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

    test(
      'JSON and SARIF reporters emit the same output as session encoders plus newline',
      () async {
        final rootDir = Directory(p.join(tempDir.resolveSymbolicLinksSync(), 'skills'))
          ..createSync();
        await createDummySkill(
          rootDir,
          name: 'valid-skill',
          skillContent: '${buildFrontmatter(name: 'valid-skill')}\n# Valid\n',
        );
        await createDummySkill(
          rootDir,
          name: 'invalid-skill',
          skillContent: '${buildFrontmatter(name: 'wrong-name')}\n# Invalid\n',
        );

        final ValidationSession jsonSession = createTestSession(
          format: OutputFormat.json,
          customRules: [_ReportingRule()],
        );
        await jsonSession.processSkillRoot(rootDir.path);
        final jsonBuffer = StringBuffer();
        jsonSession.emitFormattedOutput(jsonBuffer);
        expect(jsonBuffer.toString(), equals('${jsonSession.toJsonOutput()}\n'));

        final ValidationSession sarifSession = createTestSession(
          format: OutputFormat.sarif,
          customRules: [_ReportingRule()],
        );
        await sarifSession.processSkillRoot(rootDir.path);
        final sarifBuffer = StringBuffer();
        sarifSession.emitFormattedOutput(sarifBuffer);
        expect(sarifBuffer.toString(), equals('${sarifSession.toSarifJson()}\n'));

        final String compactJson = encodeJsonResults(jsonSession.results, pretty: false);
        expect(compactJson, isNot(contains('\n')));
        expect(jsonDecode(compactJson), isA<List<Object?>>());
        expect(jsonSession.toJsonOutput(pretty: false), equals(compactJson));

        final String compactSarif = encodeSarifResults(
          sarifSession.results,
          customRules: sarifSession.customRules,
          pretty: false,
          toolVersion: '1.2.3',
          rootDirectory: rootDir.path,
        );
        expect(compactSarif, isNot(contains('\n')));
        final decodedSarif = jsonDecode(compactSarif) as Map<String, Object?>;
        final run = (decodedSarif['runs']! as List<Object?>).single! as Map<String, Object?>;
        final tool = run['tool']! as Map<String, Object?>;
        final driver = tool['driver']! as Map<String, Object?>;
        expect(driver['version'], equals('1.2.3'));
        final baseIds = run['originalUriBaseIds']! as Map<String, Object?>;
        final srcRoot = baseIds['%SRCROOT%']! as Map<String, Object?>;
        expect(srcRoot['uri'], equals(Uri.directory(rootDir.path).toString()));
        expect(
          sarifSession.toSarifJson(
            pretty: false,
            toolVersion: '1.2.3',
            rootDirectory: rootDir.path,
          ),
          equals(compactSarif),
        );
      },
    );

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
          contains(ErrorPrefixes.tool),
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

    test('marks the session failed when saving a baseline fails for a valid skill', () async {
      final Directory skillDir = await createDummySkill(
        tempDir,
        name: 'baseline-skill',
        skillContent: '${buildFrontmatter(name: 'baseline-skill')}\n# Skill\n',
      );
      // Placing a directory at the target ignore-file path fails
      // File.writeAsString with FileSystemException on POSIX and Windows.
      final String ignorePath = p.join(skillDir.path, defaultIgnoreFileName);
      Directory(ignorePath).createSync();

      final err = CapturedOutput();
      late final ValidationSession session;
      late final bool shouldContinue;
      await IOOverrides.runZoned(() async {
        session = createTestSession(generateBaseline: true);
        shouldContinue = await session.processIndividualSkill(skillDir.path);
      }, stderr: () => err);

      expect(shouldContinue, isTrue);
      expect(session.anySkillsValidated, isTrue);
      expect(session.results.single.isValid, isTrue);
      expect(
        session.anyFailed,
        isTrue,
        reason: 'Failed baseline save must mark the session failed.',
      );
      expect(err.buffer.toString(), contains("failed to generate baseline file at '$ignorePath'"));
    });

    test('marks the session failed when saving a rename-updated ignore file fails', () async {
      final pkgDir = Directory(p.join(tempDir.path, 'test_pkg'))..createSync(recursive: true);
      File(p.join(pkgDir.path, 'pubspec.yaml')).writeAsStringSync('name: test_pkg\n');
      final skillsDir = Directory(p.join(pkgDir.path, 'skills'))..createSync(recursive: true);
      await createDummySkill(
        skillsDir,
        name: 'dart-test-pkg-setup',
        skillContent:
            '${buildFrontmatter(name: 'dart-test-pkg-setup', description: 'Setup skill.')}\n# Setup\n',
      );
      final String ignorePath = p.join(skillsDir.path, defaultIgnoreFileName);
      final String originalIgnores = jsonEncode({
        SkillsIgnores.skillsKey: {
          'dart-test-pkg-setup': [
            {IgnoreEntry.ruleIdKey: 'check-relative-paths', IgnoreEntry.fileNameKey: 'SKILL.md'},
          ],
        },
      });
      File(ignorePath).writeAsStringSync(originalIgnores);
      makeFileReadOnly(ignorePath);

      final out = CapturedOutput();
      final err = CapturedOutput();
      late final ValidationSession session;
      await IOOverrides.runZoned(
        () async {
          session = createTestSession(
            fix: true,
            fixApply: true,
            resolvedRuleConfigs: {
              PublishedSkillNameRule.ruleName: const RuleConfigPatch(
                severity: AnalysisSeverity.error,
              ),
            },
          );
          await session.processSkillRoot(skillsDir.path);
        },
        stdout: () => out,
        stderr: () => err,
      );

      expect(
        session.results.single.isValid,
        isTrue,
        reason: 'Renamed skill should validate cleanly so only the ignore-file save fails.',
      );
      expect(
        session.anyFailed,
        isTrue,
        reason: 'Failed ignore-file save after rename must mark the session failed.',
      );
      expect(err.buffer.toString(), contains("failed to generate baseline file at '$ignorePath'"));
      expect(File(ignorePath).readAsStringSync(), equals(originalIgnores));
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

      test('are written to a baseline with each subject', () async {
        await unsuppressedSubjects(generateBaseline: true);

        final IgnoresLoad loaded = await SkillsIgnoresStorage().load(
          p.join(skillDir.path, defaultIgnoreFileName),
        );
        expect(loaded.problems, isEmpty);
        expect(loaded.ignores.skills['my-skill']!.map((entry) => entry.subject), [
          'first',
          'second',
        ]);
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

      test('are written to a baseline with forward slashes', () async {
        final ValidationSession session = createTestSession(
          customRules: [_NestedFileRule()],
          generateBaseline: true,
        );
        await session.processIndividualSkill(skillDir.path);

        final IgnoresLoad loaded = await SkillsIgnoresStorage().load(ignorePath());
        expect(loaded.problems, isEmpty);
        expect(loaded.ignores.skills['my-skill']!.map((entry) => entry.fileName), [
          'references/guide.md',
        ]);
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
    });

    test(
      'leaves a missing custom ignore file uncreated when building Validator fails for a single skill',
      () async {
        final Directory skillDir = await createDummySkill(
          tempDir,
          name: 'valid-skill',
          skillContent:
              '${buildFrontmatter(name: 'valid-skill', description: 'Valid skill.')}\n# Skill\n',
        );
        final ignoreFile = File(p.join(tempDir.path, 'missing_ignore.json'));
        final records = <LogRecord>[];
        final StreamSubscription<LogRecord> sub = Logger(
          'skills_lint',
        ).onRecord.listen(records.add);
        addTearDown(sub.cancel);

        final ValidationSession session = createTestSession(
          ignoreFileOverride: ignoreFile.path,
          customRules: [_DuplicateNameRule()],
        );

        await expectLater(session.processIndividualSkill(skillDir.path), throwsArgumentError);
        expect(
          ignoreFile.existsSync(),
          isFalse,
          reason: 'Expected ${ignoreFile.path} not to be created when Validator construction fails',
        );
        expect(
          records.map((r) => r.message).toList(),
          isEmpty,
          reason: 'Expected no ignore-file log line when Validator construction fails',
        );
      },
    );

    test(
      'leaves a missing custom ignore file uncreated when building Validator fails for a root',
      () async {
        final rootDir = Directory(p.join(tempDir.path, 'skills'))..createSync();
        await createDummySkill(
          rootDir,
          name: 'valid-skill',
          skillContent:
              '${buildFrontmatter(name: 'valid-skill', description: 'Valid skill.')}\n# Skill\n',
        );
        final ignoreFile = File(p.join(tempDir.path, 'missing_ignore.json'));
        final records = <LogRecord>[];
        final StreamSubscription<LogRecord> sub = Logger(
          'skills_lint',
        ).onRecord.listen(records.add);
        addTearDown(sub.cancel);

        final ValidationSession session = createTestSession(
          ignoreFileOverride: ignoreFile.path,
          customRules: [_DuplicateNameRule()],
        );

        await expectLater(session.processSkillRoot(rootDir.path), throwsArgumentError);
        expect(
          ignoreFile.existsSync(),
          isFalse,
          reason: 'Expected ${ignoreFile.path} not to be created when Validator construction fails',
        );
        expect(
          records.map((r) => r.message).toList(),
          isEmpty,
          reason: 'Expected no ignore-file log line when Validator construction fails',
        );
      },
    );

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

  _registerSessionStateTableTests();
}

typedef _SessionStateCase = ({
  String label,
  bool isRoot,
  String state,
  bool expectedContinue,
  bool expectedFailed,
  bool expectedValidated,
  int expectedResults,
});

List<_SessionStateCase> _sessionStateCases({required bool fastFail}) => [
  (
    label: 'processIndividualSkill valid',
    isRoot: false,
    state: 'valid',
    expectedContinue: true,
    expectedFailed: false,
    expectedValidated: true,
    expectedResults: 1,
  ),
  (
    label: 'processIndividualSkill invalid',
    isRoot: false,
    state: 'invalid',
    expectedContinue: !fastFail,
    expectedFailed: true,
    expectedValidated: true,
    expectedResults: 1,
  ),
  (
    label: 'processIndividualSkill missing',
    isRoot: false,
    state: 'missing',
    expectedContinue: true,
    expectedFailed: true,
    expectedValidated: false,
    expectedResults: 1,
  ),
  (
    label: 'processSkillRoot valid',
    isRoot: true,
    state: 'valid',
    expectedContinue: true,
    expectedFailed: false,
    expectedValidated: true,
    expectedResults: 2,
  ),
  (
    label: 'processSkillRoot invalid',
    isRoot: true,
    state: 'invalid',
    expectedContinue: !fastFail,
    expectedFailed: true,
    expectedValidated: true,
    expectedResults: fastFail ? 1 : 2,
  ),
  (
    label: 'processSkillRoot missing',
    isRoot: true,
    state: 'missing',
    expectedContinue: true,
    expectedFailed: true,
    expectedValidated: false,
    expectedResults: 1,
  ),
];

Future<String> _createStateTableTarget(Directory tempDir, _SessionStateCase testCase) async {
  if (!testCase.isRoot) {
    return switch (testCase.state) {
      'valid' => (await createDummySkill(
        tempDir,
        name: 'valid-skill',
        skillContent: '${buildFrontmatter(name: 'valid-skill')}\n# Valid\n',
      )).path,
      'invalid' => (await createDummySkill(
        tempDir,
        name: 'invalid-skill',
        skillContent: '${buildFrontmatter(name: 'wrong-name')}\n# Invalid\n',
      )).path,
      _ => p.join(tempDir.path, 'missing-skill'),
    };
  }
  return switch (testCase.state) {
    'valid' => await _createSkillRoot(tempDir, 'valid-root', [
      ('a-valid', 'a-valid'),
      ('b-valid', 'b-valid'),
    ]),
    'invalid' => await _createSkillRoot(tempDir, 'invalid-root', [
      ('a-invalid', 'wrong-name'),
      ('b-valid', 'b-valid'),
    ]),
    _ => p.join(tempDir.path, 'missing-root'),
  };
}

Future<String> _createSkillRoot(
  Directory parent,
  String rootName,
  List<(String dirName, String frontmatterName)> skills,
) async {
  final root = Directory(p.join(parent.path, rootName))..createSync();
  for (final (String dirName, String frontmatterName) in skills) {
    await createDummySkill(
      root,
      name: dirName,
      skillContent: '${buildFrontmatter(name: frontmatterName)}\n# Skill\n',
    );
  }
  return root.path;
}

void _registerSessionStateTableTests() {
  group('session state across target kinds, states, fastFail, and generateBaseline', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('session_state_table.');
    });

    tearDown(() async {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    for (final (bool fastFail, bool generateBaseline) in const [
      (false, false),
      (false, true),
      (true, false),
    ]) {
      final flags = 'fastFail=$fastFail, generateBaseline=$generateBaseline';

      for (final _SessionStateCase c in _sessionStateCases(fastFail: fastFail)) {
        test('${c.label} ($flags)', () async {
          final String targetPath = await _createStateTableTarget(tempDir, c);
          final ValidationSession session = createTestSession(
            fastFail: fastFail,
            generateBaseline: generateBaseline,
          );
          final bool shouldContinue = c.isRoot
              ? await session.processSkillRoot(targetPath)
              : await session.processIndividualSkill(targetPath);

          expect(shouldContinue, equals(c.expectedContinue), reason: 'shouldContinue for $c');
          expect(session.anyFailed, equals(c.expectedFailed), reason: 'anyFailed for $c');
          expect(
            session.anySkillsValidated,
            equals(c.expectedValidated),
            reason: 'anySkillsValidated for $c',
          );
          expect(session.results, hasLength(c.expectedResults), reason: 'results length for $c');
        });
      }

      test('processSkillRoot unreadable ($flags)', () async {
        final String rootPath = await _createSkillRoot(tempDir, 'unreadable-root', [
          ('some-skill', 'some-skill'),
        ]);
        _chmod('000', rootPath);
        addTearDown(() => _chmod('755', rootPath));

        final ValidationSession session = createTestSession(
          fastFail: fastFail,
          generateBaseline: generateBaseline,
        );
        final bool shouldContinue = await session.processSkillRoot(rootPath);

        expect(shouldContinue, isTrue);
        expect(session.anyFailed, isTrue);
        expect(session.anySkillsValidated, isFalse);
        expect(session.results, hasLength(1));
        // Skipped on Windows: the test removes permissions with the POSIX `chmod`
        // command (see `_chmod`), which Windows does not provide, and NTFS access
        // is controlled by ACLs rather than mode bits.
      }, testOn: '!windows');
    }

    test(
      'fix write failure on a warning-only skill fails session without stopping fastFail',
      () async {
        final root = Directory(p.join(tempDir.path, 'warn-root'))..createSync();
        await createDummySkill(
          root,
          name: 'warn-skill',
          skillContent: '${buildFrontmatter(name: 'warn-skill')}\nLine with spaces.   \n',
        );

        final ValidationSession session = createTestSession(
          fastFail: true,
          fix: true,
          fixApply: true,
          resolvedRuleConfigs: {
            TrailingWhitespaceRule.ruleName: const RuleConfigPatch(
              severity: AnalysisSeverity.warning,
            ),
          },
          skillWriter: WriteFailingWriter.new,
        );

        final bool shouldContinue = await session.processSkillRoot(root.path);

        expect(shouldContinue, isTrue);
        expect(session.anyFailed, isTrue);
        expect(session.anySkillsValidated, isTrue);
        expect(session.results, hasLength(1));
      },
    );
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

class _CountingRule extends SkillRule {
  int calls = 0;

  @override
  String get name => 'counting-rule';

  @override
  AnalysisSeverity get severity => AnalysisSeverity.error;

  @override
  Future<List<ValidationError>> validate(SkillContext context) async {
    calls++;
    return [
      ValidationError(
        ruleId: name,
        severity: severity,
        file: p.join(context.directory.path, SkillContext.skillFileName),
        message: 'Counted skill validation.',
      ),
    ];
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

/// A custom rule whose name collides with a built-in rule so [Validator]
/// throws [ArgumentError] during construction.
class _DuplicateNameRule extends SkillRule {
  @override
  String get name => NameFormatRule.ruleName;

  @override
  AnalysisSeverity get severity => AnalysisSeverity.error;

  @override
  Future<List<ValidationError>> validate(SkillContext context) async => const [];
}

Future<void> _checkRepeatedTargets(
  Directory tempDir, {
  required bool rootFirst,
  required bool fastFail,
}) async {
  final Directory skill = await createDummySkill(
    tempDir,
    name: 'sample-skill',
    skillContent: '${buildFrontmatter(name: 'sample-skill')}Body\n',
  );
  final rule = _CountingRule();
  final ValidationSession session = createTestSession(customRules: [rule], fastFail: fastFail);

  final bool first = rootFirst
      ? await session.processSkillRoot(tempDir.path)
      : await session.processIndividualSkill(skill.path);
  expect(first, !fastFail);
  expect(
    await session.processIndividualSkill(p.join(skill.path, '.', '..', 'sample-skill')),
    !fastFail,
  );
  expect(await session.processSkillRoot(tempDir.path), !fastFail);
  expect(await session.processSkillRoot(tempDir.path), !fastFail);
  expect(rule.calls, 1);
  expect(session.results, hasLength(1));
  expect(session.anyFailed, isTrue);

  final ValidationSession nextSession = createTestSession(customRules: [rule]);
  await nextSession.processIndividualSkill(skill.path);
  expect(rule.calls, 2);
  expect(nextSession.results, hasLength(1));
}

Future<void> _checkDefaultIgnores(Directory tempDir, {required bool rootFirst}) async {
  final Directory skill = await createDummySkill(
    tempDir,
    name: 'sample-skill',
    skillContent: '${buildFrontmatter(name: 'sample-skill')}Body \n',
  );
  final String ignorePath = p.join(rootFirst ? tempDir.path : skill.path, defaultIgnoreFileName);
  await File(ignorePath).writeAsString(
    jsonEncode(
      SkillsIgnores(
        skills: {
          'sample-skill': [
            IgnoreEntry(ruleId: TrailingWhitespaceRule.ruleName, fileName: 'SKILL.md'),
          ],
        },
      ).toJson(),
    ),
  );
  final ValidationSession session = createTestSession(
    resolvedRuleConfigs: {
      TrailingWhitespaceRule.ruleName: const RuleConfigPatch(severity: AnalysisSeverity.error),
    },
  );
  if (rootFirst) {
    await session.processSkillRoot(tempDir.path);
    await session.processIndividualSkill(skill.path);
  } else {
    await session.processIndividualSkill(skill.path);
    await session.processSkillRoot(tempDir.path);
  }
  expect(session.results, hasLength(1));
  expect(session.anyFailed, isFalse);
  expect(session.results.single.validationErrors.single.isIgnored, isTrue);
}

Future<void> _checkOverlappingBaseline(Directory tempDir, {required bool rootFirst}) async {
  final Directory skill = await createDummySkill(
    tempDir,
    name: 'sample-skill',
    skillContent: '${buildFrontmatter(name: 'sample-skill')}Body \n',
  );
  final Map<String, RuleConfigPatch> rules = {
    TrailingWhitespaceRule.ruleName: const RuleConfigPatch(severity: AnalysisSeverity.error),
  };
  final ValidationSession session = createTestSession(
    generateBaseline: true,
    resolvedRuleConfigs: rules,
  );
  if (rootFirst) {
    await session.processSkillRoot(tempDir.path);
    await session.processIndividualSkill(skill.path);
  } else {
    await session.processIndividualSkill(skill.path);
    await session.processSkillRoot(tempDir.path);
  }
  final String ignorePath = p.join(rootFirst ? tempDir.path : skill.path, defaultIgnoreFileName);
  final String unusedPath = p.join(rootFirst ? skill.path : tempDir.path, defaultIgnoreFileName);
  expect(File(unusedPath).existsSync(), isFalse);
  final IgnoresLoad loaded = await SkillsIgnoresStorage().load(ignorePath);
  expect(loaded.problems, isEmpty);
  expect(loaded.ignores.skills['sample-skill'], hasLength(1));
  final ValidationSession nextSession = createTestSession(
    resolvedRuleConfigs: rules,
    ignoreFileOverride: ignorePath,
  );
  await nextSession.processIndividualSkill(skill.path);
  expect(nextSession.anyFailed, isFalse);
}

void _defineOverlappingTargetTests() {
  group('overlapping targets', () {
    late Directory tempDir;
    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('overlapping_targets_test.');
    });
    tearDown(() async {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });
    for (final rootFirst in [false, true]) {
      test(
        'continues past a valid duplicate with fastFail (rootFirst=$rootFirst)',
        () => _checkValidDuplicate(tempDir, rootFirst: rootFirst),
      );
      test(
        'keeps the first target write boundary (rootFirst=$rootFirst)',
        () => _checkFirstWriteBoundary(tempDir, rootFirst: rootFirst),
      );
      for (final fastFail in [false, true]) {
        test(
          'processes overlapping targets once (rootFirst=$rootFirst, fastFail=$fastFail)',
          () => _checkRepeatedTargets(tempDir, rootFirst: rootFirst, fastFail: fastFail),
        );
      }

      test(
        'uses first target default ignores (rootFirst=$rootFirst)',
        () => _checkDefaultIgnores(tempDir, rootFirst: rootFirst),
      );

      test(
        'writes one baseline for overlapping targets (rootFirst=$rootFirst)',
        () => _checkOverlappingBaseline(tempDir, rootFirst: rootFirst),
      );
    }

    test(
      'checks distinct, nested, hidden and missing individual targets alongside a root',
      () async {
        final Directory root = await Directory(p.join(tempDir.path, 'skills')).create();
        final Directory direct = await createDummySkill(
          root,
          name: 'sample-skill',
          skillContent: '${buildFrontmatter(name: 'sample-skill')}Body\n',
        );
        final Directory nested = await createDummySkill(
          direct,
          name: 'sample-skill',
          skillContent: '${buildFrontmatter(name: 'sample-skill')}Body\n',
        );
        final Directory standalone = await createDummySkill(
          tempDir,
          name: 'sample-skill',
          skillContent: '${buildFrontmatter(name: 'sample-skill')}Body\n',
        );
        final Directory hidden = await createDummySkill(
          root,
          name: '.hidden',
          skillContent: '${buildFrontmatter(name: 'hidden')}Body\n',
        );
        final rule = _CountingRule();
        final ValidationSession session = createTestSession(customRules: [rule]);
        await session.processSkillRoot(root.path);
        for (final skill in [direct, nested, standalone, hidden]) {
          await session.processIndividualSkill(skill.path);
        }
        expect(rule.calls, 4);
        expect(session.results, hasLength(4));
        await session.processIndividualSkill(p.join(root.path, 'missing'));
        expect(session.results, hasLength(5));
        expect(session.results.last.validationErrors.single.ruleId, Validator.pathDoesNotExist);
      },
    );
  });
}

Future<void> _checkValidDuplicate(Directory root, {required bool rootFirst}) async {
  final Directory skill = await createDummySkill(
    root,
    name: 'a-valid',
    skillContent: '${buildFrontmatter(name: 'a-valid')}Body\n',
  );
  final ValidationSession session = createTestSession(fastFail: true);
  final bool first = rootFirst
      ? await session.processSkillRoot(root.path)
      : await session.processIndividualSkill(skill.path);
  expect(first, isTrue);
  expect(await session.processIndividualSkill(skill.path), isTrue);
  await createDummySkill(
    root,
    name: 'b-valid',
    skillContent: '${buildFrontmatter(name: 'b-valid')}Body\n',
  );
  expect(await session.processSkillRoot(root.path), isTrue);
  expect(session.results.map((result) => p.basename(result.context!.directory.path)), [
    'a-valid',
    'b-valid',
  ]);
  expect(session.anyFailed, isFalse);
}

Future<void> _checkFirstWriteBoundary(Directory tempDir, {required bool rootFirst}) async {
  await File(p.join(tempDir.path, 'pubspec.yaml')).writeAsString('name: test_pkg\n');
  final Directory root = await Directory(p.join(tempDir.path, 'skills')).create();
  final Directory skill = await createDummySkill(
    root,
    name: 'dart-test-pkg-setup',
    skillContent: '${buildFrontmatter(name: 'dart-test-pkg-setup')}Body\n',
  );
  // A configuration inside the skill confines its rename to that directory.
  final Configuration config = ConfigParser.parse(
    const Configuration(individualSkillConfigs: [LintTargetConfig(path: '.')]).toYamlString(),
    configSource: ConfigSource.directory(skill.path),
  );
  final Map<String, RuleConfigPatch> rules = {
    PublishedSkillNameRule.ruleName: const RuleConfigPatch(severity: AnalysisSeverity.error),
  };
  final ValidationSession session = createTestSession(
    config: config,
    resolvedRuleConfigs: rules,
    fix: true,
    fixApply: true,
  );
  if (rootFirst) {
    await session.processSkillRoot(root.path);
  } else {
    await session.processIndividualSkill(
      skill.path,
      declaredBy: config.individualSkillConfigs.single,
    );
  }
  final renamed = Directory(p.join(root.path, 'test-pkg-setup'));
  expect(renamed.existsSync(), rootFirst);
  expect(skill.existsSync(), !rootFirst);
  final effectiveSkill = rootFirst ? renamed : skill;
  final skillFile = File(p.join(effectiveSkill.path, 'SKILL.md'));
  final String content = await skillFile.readAsString();

  await session.processIndividualSkill(
    skill.path,
    declaredBy: config.individualSkillConfigs.single,
  );
  await session.processSkillRoot(root.path);

  expect(session.results, hasLength(1));
  expect(renamed.existsSync(), rootFirst);
  expect(skill.existsSync(), !rootFirst);
  expect(await skillFile.readAsString(), content);
  expect(session.anyFailed, !rootFirst);
  final ValidationSession nextSession = createTestSession(resolvedRuleConfigs: rules);
  await nextSession.processIndividualSkill(effectiveSkill.path);
  expect(nextSession.results.single.isValid, rootFirst);
}
