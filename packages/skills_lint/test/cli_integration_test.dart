// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';
import 'dart:io';

import 'package:io/io.dart' show ExitCode;
import 'package:path/path.dart' as p;
import 'package:skills_lint/src/config_parser.dart';
import 'package:skills_lint/src/entry_point.dart';
import 'package:skills_lint/src/models/analysis_severity.dart';
import 'package:skills_lint/src/models/check_type.dart';
import 'package:skills_lint/src/models/custom_rule_parameters.dart';
import 'package:skills_lint/src/models/ignore_entry.dart';
import 'package:skills_lint/src/models/rule_config.dart';
import 'package:skills_lint/src/models/skills_ignores.dart';
import 'package:skills_lint/src/reporters/reporters.dart';
import 'package:skills_lint/src/rule_registry.dart';
import 'package:skills_lint/src/rules/absolute_paths_rule.dart';
import 'package:skills_lint/src/rules/relative_paths_rule.dart';
import 'package:skills_lint/src/rules/trailing_whitespace_rule.dart';
import 'package:skills_lint/src/validator.dart';
import 'package:skills_lint/src/version.dart';
import 'package:skills_lint/src/write/skills_ignores_storage.dart';
import 'package:test/test.dart';
import 'package:test_process/test_process.dart';

import 'src/config_problem_test_helpers.dart';
import 'src/raw_config_yaml.dart';
import 'test_utils.dart';

void main() => defineCliTests();

void defineCliTests() {
  group('CLI Integration', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('cli_test.');
    });

    tearDown(() async {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('de-duplicates baseline entries for multiple identical rule failures', () async {
      final Directory skillDir = await Directory('${tempDir.path}/test-skill').create();
      // Two findings per link destination, and two trailing-whitespace
      // findings, which have no subject.
      await File('${skillDir.path}/SKILL.md').writeAsString(
        '${buildFrontmatter(name: 'test-skill')}'
        '[Link 1](missing1.md) \n[Link 1 again](missing1.md) \n[Link 2](missing2.md)\n',
      );
      const config = Configuration(
        ruleConfigs: {
          RelativePathsRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.error),
          TrailingWhitespaceRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.error),
        },
      );
      await File('${tempDir.path}/skills_lint.yaml').writeAsString(config.toYamlString());

      // Run with --generate-baseline
      final TestProcess process = await startCli([
        '-s',
        'test-skill',
        '--generate-baseline',
      ], workingDirectory: tempDir.path);
      await process.shouldExit(0);

      expect(_baselineSubjects(skillDir), unorderedEquals([null, 'missing1.md', 'missing2.md']));
    });

    test('individual skill baseline is loaded on subsequent runs', () async {
      final Directory skillDir = await Directory('${tempDir.path}/test-skill').create();
      final skillFile = File('${skillDir.path}/SKILL.md');
      // Subjects with a parent directory, an escape and a colon must read back
      // exactly as they were written.
      const links = '[Rules](../../RULES.md)\n[Spaced](my%20folder/a:b.md)\n';
      await skillFile.writeAsString('${buildFrontmatter(name: 'test-skill')}$links');
      final config = Configuration(
        ruleConfigs: {
          RelativePathsRule.ruleName: RuleConfigPatch(
            severity: AnalysisSeverity.error,
            parameters: CustomRuleParameters(const {RelativePathsRule.withinSkillParameter: true}),
          ),
        },
      );
      await File('${tempDir.path}/skills_lint.yaml').writeAsString(config.toYamlString());

      final TestProcess genProcess = await startCli([
        '-s',
        'test-skill',
        '--generate-baseline',
      ], workingDirectory: tempDir.path);
      await genProcess.shouldExit(0);
      expect(_baselineSubjects(skillDir), ['../../RULES.md', 'my%20folder/a:b.md']);

      final TestProcess runProcess = await startCli([
        '-s',
        'test-skill',
      ], workingDirectory: tempDir.path);
      await runProcess.shouldExit(0);

      // A link added after the baseline still fails the run.
      await skillFile.writeAsString(
        '${buildFrontmatter(name: 'test-skill')}$links[New](unignored.md)\n',
      );
      final TestProcess newLinkProcess = await startCli([
        '-s',
        'test-skill',
      ], workingDirectory: tempDir.path);
      expect(await newLinkProcess.stderrStream().join('\n'), contains('unignored.md'));
      await newLinkProcess.shouldExit(1);
    });

    test('a stale entry is reported with its subject', () async {
      final Directory skillsDir = await Directory('${tempDir.path}/skills').create();
      final Directory skillDir = await createDummySkill(
        skillsDir,
        name: 'valid-skill',
        skillContent: '${buildFrontmatter(name: 'valid-skill')}Body',
      );
      final Map<String, String> entry = {
        IgnoreEntry.ruleIdKey: 'check-relative-paths',
        IgnoreEntry.fileNameKey: 'SKILL.md',
        IgnoreEntry.subjectKey: '../../RULES.md',
      };
      // -s reads the ignore file in the skill, -d the one in the skills root.
      await _writeIgnoreFile(skillDir, 'valid-skill', [entry]);
      await _writeIgnoreFile(skillsDir, 'valid-skill', [entry]);
      final Matcher staleLine = allOf(
        startsWith('Stale ignore entry'),
        contains("'check-relative-paths'"),
        contains("(subject: '../../RULES.md')"),
      );

      for (final List<String> target in [
        ['-s', skillDir.path],
        ['-d', skillsDir.path],
      ]) {
        final TestProcess process = await startCli([...target, '--check-relative-paths']);
        expect(await process.stdoutStream().toList(), contains(staleLine), reason: '$target');
        await process.shouldExit(0);
      }
    });

    test('an entry with a subject is used before a whole-file entry', () async {
      final Directory skillDir = await createDummySkill(
        tempDir,
        name: 'test-skill',
        skillContent: '${buildFrontmatter(name: 'test-skill')}[Rules](../../RULES.md)\n',
      );
      // The whole-file entry comes first, so a first-match lookup would use it
      // and report the entry with the subject as stale.
      await _writeIgnoreFile(skillDir, 'test-skill', [
        {IgnoreEntry.ruleIdKey: 'check-relative-paths', IgnoreEntry.fileNameKey: 'SKILL.md'},
        {
          IgnoreEntry.ruleIdKey: 'check-relative-paths',
          IgnoreEntry.fileNameKey: 'SKILL.md',
          IgnoreEntry.subjectKey: '../../RULES.md',
        },
      ]);

      final TestProcess process = await startCli([
        '-s',
        skillDir.path,
        '--check-relative-paths',
        '--check-relative-paths-within-skill=true',
      ]);
      final Iterable<String> staleLines = (await process.stdoutStream().toList()).where(
        (line) => line.startsWith('Stale ignore entry'),
      );
      await process.shouldExit(0);

      // Only the whole-file entry is stale.
      expect(staleLines, [isNot(contains('../../RULES.md'))]);
    });

    _defineSharedIgnoreStaleTests(() => tempDir);

    test('baseline entries name files relative to the skill directory', () async {
      final Directory skillDir = await Directory('${tempDir.path}/test-skill').create();
      await File(
        '${skillDir.path}/SKILL.md',
      ).writeAsString('${buildFrontmatter(name: 'test-skill')}[Link](missing.md)\n');

      final TestProcess process = await startCli([
        '-s',
        skillDir.path,
        '--generate-baseline',
        '--check-relative-paths',
      ], workingDirectory: tempDir.path);
      await process.shouldExit(0);

      final json =
          jsonDecode(await File('${skillDir.path}/$defaultIgnoreFileName').readAsString())
              as Map<String, dynamic>;
      final skills = json[SkillsIgnores.skillsKey] as Map<String, dynamic>;
      final List<Map<String, dynamic>> entries = (skills['test-skill'] as List)
          .cast<Map<String, dynamic>>();

      // An absolute name would only match on the machine that generated it.
      expect(entries.single[IgnoreEntry.fileNameKey], equals('SKILL.md'));
    });

    test('a baseline names the skill directory itself relative to the skill', () async {
      // path-does-not-exist reports the skill directory rather than a file
      // inside it, so the recorded name has no file to be relative to.
      final Directory skillDir = await Directory('${tempDir.path}/test-skill').create();

      final TestProcess generate = await startCli([
        '-s',
        skillDir.path,
        '--generate-baseline',
      ], workingDirectory: tempDir.path);
      await generate.shouldExit(0);

      final json =
          jsonDecode(await File('${skillDir.path}/$defaultIgnoreFileName').readAsString())
              as Map<String, dynamic>;
      final skills = json[SkillsIgnores.skillsKey] as Map<String, dynamic>;
      final List<Map<String, dynamic>> entries = (skills['test-skill'] as List)
          .cast<Map<String, dynamic>>();

      expect(
        entries.map((Map<String, dynamic> entry) => entry[IgnoreEntry.fileNameKey]),
        everyElement(equals('.')),
        reason: 'An absolute name would only match on the machine that generated it.',
      );

      // The recorded name has to keep suppressing the error it was written for.
      final TestProcess validate = await startCli([
        '-s',
        skillDir.path,
      ], workingDirectory: Directory.systemTemp.path);
      await validate.shouldExit(0);
    });

    test('a baseline suppresses errors when validated from another directory', () async {
      final Directory skillDir = await Directory('${tempDir.path}/test-skill').create();
      await File(
        '${skillDir.path}/SKILL.md',
      ).writeAsString('${buildFrontmatter(name: 'test-skill')}[Link](missing.md)\n');

      final TestProcess generate = await startCli([
        '-s',
        'test-skill',
        '--generate-baseline',
        '--check-relative-paths',
      ], workingDirectory: tempDir.path);
      await generate.shouldExit(0);

      final TestProcess validate = await startCli([
        '-s',
        skillDir.path,
        '--check-relative-paths',
      ], workingDirectory: Directory.systemTemp.path);
      await validate.shouldExit(0);
    });

    test('a baseline written by an earlier version keeps suppressing errors', () async {
      final Directory skillDir = await Directory('${tempDir.path}/test-skill').create();
      await File(
        '${skillDir.path}/SKILL.md',
      ).writeAsString('${buildFrontmatter(name: 'test-skill')}[Link](missing.md)\n');
      // Names as spelled on the command line, the form written before baselines
      // stored names relative to the skill directory.
      await File('${skillDir.path}/$defaultIgnoreFileName').writeAsString(
        jsonEncode({
          SkillsIgnores.skillsKey: {
            'test-skill': [
              {
                IgnoreEntry.ruleIdKey: 'check-relative-paths',
                IgnoreEntry.fileNameKey: 'test-skill/SKILL.md',
              },
            ],
          },
        }),
      );

      final TestProcess process = await startCli([
        '-s',
        'test-skill',
        '--check-relative-paths',
      ], workingDirectory: tempDir.path);
      await process.shouldExit(0);
    });

    test(
      'cross-skill baseline de-duplicates and suppresses all errors across different skills',
      () async {
        final Directory skillsDir = await Directory('${tempDir.path}/skills').create();

        // Create skill-one with a broken link
        final Directory skill1Dir = await Directory('${skillsDir.path}/skill-one').create();
        await File('${skill1Dir.path}/SKILL.md').writeAsString(
          '${buildFrontmatter(name: 'skill-one', description: 'Skill one with a broken link')}[Link to nowhere](../nowhere/SKILL.md)\n',
        );

        // Create skill-two with a broken link
        final Directory skill2Dir = await Directory('${skillsDir.path}/skill-two').create();
        await File('${skill2Dir.path}/SKILL.md').writeAsString(
          '${buildFrontmatter(name: 'skill-two', description: 'Skill two with a broken link')}[Link to nowhere](../nowhere/SKILL.md)\n',
        );

        final configFile = File('${tempDir.path}/skills_lint.yaml');
        await configFile.writeAsString(
          const Configuration(
            directoryConfigs: [
              LintTargetConfig(
                path: 'skills',
                ruleConfigs: {
                  'check-relative-paths': RuleConfigPatch(severity: AnalysisSeverity.error),
                },
                ignoreFile: defaultIgnoreFileName,
              ),
            ],
          ).toYamlString(),
        );

        // 1. Run with --generate-baseline. It should evaluate all skills and write both to the baseline!
        final TestProcess genProcess = await startCli([
          '-d',
          'skills',
          '--generate-baseline',
        ], workingDirectory: tempDir.path);
        await genProcess.shouldExit(0); // Exits 0 if --generate-baseline is passed

        final ignoreFile = File('${tempDir.path}/$defaultIgnoreFileName');
        expect(ignoreFile.existsSync(), isTrue);

        final String content = await ignoreFile.readAsString();
        final json = jsonDecode(content) as Map<String, dynamic>;
        final skills = json[SkillsIgnores.skillsKey] as Map<String, dynamic>;

        expect(skills.containsKey('skill-one'), isTrue);
        expect(skills.containsKey('skill-two'), isTrue);

        // 2. Run again silently. It should succeed with exit 0 because all errors are ignored!
        final TestProcess runProcess = await startCli([
          '-d',
          'skills',
          '-q',
        ], workingDirectory: tempDir.path);
        await runProcess.shouldExit(0);
      },
    );

    test('exits with 0 and success message for valid skill', () async {
      final Directory skillDir = await Directory('${tempDir.path}/valid-skill').create();
      await File(
        '${skillDir.path}/SKILL.md',
      ).writeAsString('${buildFrontmatter(name: 'valid-skill', description: 'A valid skill')}Body');

      final TestProcess process = await startCli(['-s', skillDir.path]);

      final List<String> stdout = await process.stdout.rest.toList();
      expect(stdout.join('\n'), contains(TextReporter.skillIsValidMsg));
      await process.shouldExit(0);
    });

    test('exits with 1 and error message for invalid skill', () async {
      final Directory skillDir = await Directory('${tempDir.path}/invalid-skill').create();
      // SKILL.md is missing

      final TestProcess process = await startCli(['-s', skillDir.path]);

      final List<String> stderr = await process.stderr.rest.toList();
      final String stderrStr = stderr.join('\n');
      expect(stderrStr, contains(TextReporter.skillIsInvalidMsg));
      expect(stderrStr, contains('SKILL.md is missing'));
      await process.shouldExit(1);
    });

    test('exits with 0 and validates subdirectories if named "skills"', () async {
      final Directory skillsDir = await Directory('${tempDir.path}/skills').create();
      final Directory skill1 = await Directory('${skillsDir.path}/skill-a').create();
      await File(
        '${skill1.path}/SKILL.md',
      ).writeAsString('${buildFrontmatter(name: 'skill-a', description: 'Skill A')}Body');

      final Directory skill2 = await Directory('${skillsDir.path}/skill-b').create();
      await File(
        '${skill2.path}/SKILL.md',
      ).writeAsString('${buildFrontmatter(name: 'skill-b', description: 'Skill B')}Body');

      final TestProcess process = await startCli(['-d', skillsDir.path]);

      // Verify outputs for both skills (sorted order)
      final List<String> stdout = await process.stdout.rest.toList();
      final String stdoutStr = stdout.join('\n');
      expect(stdoutStr, contains(TextReporter.evaluatingDirMsg));
      expect(stdoutStr, contains('--- Validating skill: skill-a ---'));
      expect(stdoutStr, contains(TextReporter.skillIsValidMsg));

      expect(stdoutStr, contains('--- Validating skill: skill-b ---'));
      expect(stdoutStr, contains(TextReporter.skillIsValidMsg));

      await process.shouldExit(0);
    });

    test('ignores subdirectories starting with a dot "." in "skills" folder', () async {
      final Directory skillsDir = await Directory('${tempDir.path}/skills').create();
      final Directory skill1 = await Directory('${skillsDir.path}/skill-a').create();
      await File(
        '${skill1.path}/SKILL.md',
      ).writeAsString('${buildFrontmatter(name: 'skill-a', description: 'Skill A')}Body');

      await Directory('${skillsDir.path}/.dart_tool').create();

      final TestProcess process = await startCli(['-d', skillsDir.path]);

      final List<String> stdout = await process.stdout.rest.toList();
      final String stdoutStr = stdout.join('\n');
      expect(stdoutStr, contains('--- Validating skill: skill-a ---'));
      expect(stdoutStr, contains(TextReporter.skillIsValidMsg));
      expect(stdoutStr, isNot(contains('.dart_tool')));

      await process.shouldExit(0);
    });

    test('exits with 1 if any subdirectory skill fails in "skills" folder', () async {
      final Directory skillsDir = await Directory('${tempDir.path}/skills').create();
      final Directory skill1 = await Directory('${skillsDir.path}/skill-a').create();
      await File(
        '${skill1.path}/SKILL.md',
      ).writeAsString('${buildFrontmatter(name: 'skill-a', description: 'Skill A')}Body');

      await Directory('${skillsDir.path}/skill-b').create(); // No SKILL.md

      final TestProcess process = await startCli(['-d', skillsDir.path]);

      // Verify outputs
      final List<String> stdout = await process.stdout.rest.toList();
      expect(stdout.join('\n'), contains('--- Validating skill: skill-a ---'));
      expect(stdout.join('\n'), contains(TextReporter.skillIsValidMsg));

      expect(stdout.join('\n'), contains('--- Validating skill: skill-b ---'));
      final List<String> stderr = await process.stderr.rest.toList();
      expect(stderr.join('\n'), contains(TextReporter.skillIsInvalidMsg));
      await process.shouldExit(1);
    });

    test(
      'exits with 1 early and does not process subsequent skills if --fast-fail is passed',
      () async {
        final Directory skillsDir = await Directory('${tempDir.path}/skills').create();

        await Directory('${skillsDir.path}/skill-a').create();
        // skill-a does not create SKILL.md, so it is invalid and will fail first (sorted order)

        await Directory('${skillsDir.path}/skill-b').create();
        await File(
          '${p.join(tempDir.path, 'skills', 'skill-b')}/SKILL.md',
        ).writeAsString('${buildFrontmatter(name: 'skill-b', description: 'Skill B')}Body');

        final TestProcess process = await startCli(['-d', skillsDir.path, '--fast-fail']);

        // Verify outputs for skill-a
        final List<String> stdout = await process.stdout.rest.toList();
        final String stdoutStr = stdout.join('\n');
        expect(stdoutStr, contains(TextReporter.evaluatingDirMsg));
        expect(stdoutStr, contains('--- Validating skill: skill-a ---'));

        final List<String> stderr = await process.stderr.rest.toList();
        expect(stderr.join('\n'), contains(TextReporter.skillIsInvalidMsg));

        // Since process exits after skill-a, stdout should be closed and no further lines (like skill-b) should appear.
        await process.shouldExit(1);
      },
    );

    test('--fast-fail does not report ignore entries of unvalidated skills as stale', () async {
      final Directory skillsDir = await Directory(p.join(tempDir.path, 'skills')).create();
      Future<void> writeSkill(String dir, String name) async {
        await Directory(p.join(skillsDir.path, dir)).create();
        await File(
          p.join(skillsDir.path, dir, 'SKILL.md'),
        ).writeAsString('${buildFrontmatter(name: name, description: 'A skill.')}Body');
      }

      await writeSkill('a-skill', 'Wrong');
      await writeSkill('b-skill', 'Bad');
      await File(p.join(skillsDir.path, 'skills_lint_ignore.json')).writeAsString(
        jsonEncode({
          'skills': {
            'b-skill': [
              {'rule_id': 'invalid-skill-name', 'file_name': 'SKILL.md'},
            ],
          },
        }),
      );

      final TestProcess process = await startCli(['-d', skillsDir.path, '--fast-fail']);

      final String stdout = (await process.stdout.rest.toList()).join('\n');
      expect(stdout, isNot(contains('--- Validating skill: b-skill ---')));
      expect(stdout, isNot(contains('Stale ignore entry')));
      await process.shouldExit(1);
    });

    group('--generate-baseline with --fast-fail', () {
      late Directory rootDir;
      late Directory aSkillDir;

      setUp(() async {
        rootDir = await Directory(p.join(tempDir.path, 'root')).create();
        aSkillDir = await createDummySkill(
          rootDir,
          name: 'a-skill',
          skillContent:
              '${buildFrontmatter(name: 'Bad_A', description: 'A skill with an invalid name.')}\n# A\n',
        );
        await createDummySkill(
          rootDir,
          name: 'b-skill',
          skillContent:
              '${buildFrontmatter(name: 'Bad_B', description: 'A skill with an invalid name.')}\n# B\n',
        );
      });

      Future<void> expectBaselineCovers({
        required Directory baselineDir,
        required List<String> targetArgs,
        required List<String> expectedSkills,
      }) async {
        final TestProcess generate = await startCli([
          '--ignore-config',
          ...targetArgs,
          '--generate-baseline',
        ], workingDirectory: tempDir.path);
        await generate.shouldExit(0);

        final ignoreFile = File(p.join(baselineDir.path, defaultIgnoreFileName));
        expect(
          ignoreFile.existsSync(),
          isTrue,
          reason: 'Expected baseline file at ${ignoreFile.path}',
        );
        final String raw = await ignoreFile.readAsString();
        final IgnoresLoad loaded = await SkillsIgnoresStorage().load(ignoreFile.path);
        expect(
          loaded.problems,
          isEmpty,
          reason: 'Baseline at ${ignoreFile.path} had problems:\n$raw',
        );
        expect(
          loaded.ignores.skills.keys,
          unorderedEquals(expectedSkills),
          reason: 'Baseline at ${ignoreFile.path} should cover $expectedSkills; got:\n$raw',
        );

        final TestProcess recheck = await startCli([
          '--ignore-config',
          ...targetArgs,
        ], workingDirectory: tempDir.path);
        final String stderr = await recheck.stderrStream().join('\n');
        await recheck.shouldExit(0);
        expect(stderr, isEmpty, reason: 'Baseline did not suppress every error:\n$stderr');
      }

      Future<void> expectConflict({
        required Directory baselineDir,
        required List<String> args,
      }) async {
        final TestProcess process = await startCli(args, workingDirectory: tempDir.path);
        final String stdout = await process.stdoutStream().join('\n');
        final String stderr = await process.stderrStream().join('\n');
        await process.shouldExit(64);

        expect(stdout, isEmpty, reason: 'Expected empty stdout on usage error; got:\n$stdout');
        expect(
          stderr,
          contains('Cannot combine --fast-fail with --generate-baseline'),
          reason: 'Expected conflict message on stderr; got:\n$stderr',
        );
        expect(
          stderr,
          contains('generating a baseline must validate every skill'),
          reason: 'Expected reason for conflict on stderr; got:\n$stderr',
        );
        expect(
          stderr,
          contains('Drop --fast-fail to write a baseline'),
          reason: 'Expected next-step guidance on stderr; got:\n$stderr',
        );
        final ignoreFile = File(p.join(baselineDir.path, defaultIgnoreFileName));
        expect(
          ignoreFile.existsSync(),
          isFalse,
          reason: 'Baseline file should not be written when flags conflict: ${ignoreFile.path}',
        );
      }

      test(
        '-s with --generate-baseline --fast-fail exits with code 64 and writes no baseline',
        () async {
          await expectConflict(
            baselineDir: aSkillDir,
            args: ['--ignore-config', '-s', aSkillDir.path, '--generate-baseline', '--fast-fail'],
          );
        },
      );

      test('-s with --generate-baseline writes the baseline and exits 0', () async {
        await expectBaselineCovers(
          baselineDir: aSkillDir,
          targetArgs: ['-s', aSkillDir.path],
          expectedSkills: ['a-skill'],
        );
      });

      test(
        '-d with --generate-baseline --fast-fail exits with code 64 and writes no baseline',
        () async {
          await expectConflict(
            baselineDir: rootDir,
            args: ['--ignore-config', '-d', rootDir.path, '--generate-baseline', '--fast-fail'],
          );
        },
      );

      test('-d with --generate-baseline writes every skill to the baseline and exits 0', () async {
        await expectBaselineCovers(
          baselineDir: rootDir,
          targetArgs: ['-d', rootDir.path],
          expectedSkills: ['a-skill', 'b-skill'],
        );
      });

      test(
        '--generate-baseline --fast-fail with --format=json exits with code 64 and keeps stdout empty',
        () async {
          await expectConflict(
            baselineDir: rootDir,
            args: [
              '--ignore-config',
              '-d',
              rootDir.path,
              '--generate-baseline',
              '--fast-fail',
              '--format=json',
            ],
          );
        },
      );

      test(
        '--generate-baseline --fast-fail exits with code 64 before loading configuration',
        () async {
          await expectConflict(
            baselineDir: rootDir,
            args: [
              '--config',
              p.join(tempDir.path, 'missing.yaml'),
              '-d',
              rootDir.path,
              '--generate-baseline',
              '--fast-fail',
            ],
          );
        },
      );
    });

    _defineFailedIgnoreSaveTests(() => tempDir);

    test('exits with 0 and suppresses success messages if --quiet is passed', () async {
      final Directory skillDir = await Directory('${tempDir.path}/valid-skill').create();
      await File(
        '${skillDir.path}/SKILL.md',
      ).writeAsString('${buildFrontmatter(name: 'valid-skill', description: 'A valid skill')}Body');

      final TestProcess process = await startCli(['-s', skillDir.path, '--quiet']);

      await process.shouldExit(0);

      // Stdout should be empty for a valid skill in quiet mode
      final List<String> rest = await process.stdout.rest.toList();
      expect(rest, isEmpty);
    });
    test('prints a first-run guide to stdout and exits 64 when no defaults exist', () async {
      final TestProcess process = await startCli([], workingDirectory: tempDir.path);

      final List<String> stdout = await process.stdout.rest.toList();
      final String stdoutStr = stdout.join('\n');
      expect(stdoutStr, contains('skills_lint: a linter for Agent Skills'));
      expect(stdoutStr, contains('--skill ./path/to/my-skill'));
      expect(stdoutStr, contains('--skills-directory ./path/to/skills-root'));
      expect(stdoutStr, contains('.claude/skills/<my-skill>/SKILL.md'));
      expect(stdoutStr, contains('.agents/skills/<my-skill>/SKILL.md'));
      expect(stdoutStr, contains('agentskills.io/specification'));
      expect(stdoutStr, contains('--help'));
      await process.shouldExit(64);
    });

    test('picks up .claude/skills when no flags passed and it exists', () async {
      final Directory claudeDir = await Directory(
        '${tempDir.path}/.claude/skills',
      ).create(recursive: true);
      final Directory skillDir = await Directory('${claudeDir.path}/valid-skill').create();
      await File(
        '${skillDir.path}/SKILL.md',
      ).writeAsString('${buildFrontmatter(name: 'valid-skill', description: 'A valid skill')}Body');

      final TestProcess process = await startCli([], workingDirectory: tempDir.path);

      final List<String> stdout = await process.stdout.rest.toList();
      expect(stdout.join('\n'), contains('Skill is valid.'));
      await process.shouldExit(0);
    });
    test('expands ~/ to HOME environment variable', () async {
      final Directory skillDir = await Directory('${tempDir.path}/some-skill').create();
      await File(
        '${skillDir.path}/SKILL.md',
      ).writeAsString('${buildFrontmatter(name: 'some-skill')}Body');

      final TestProcess process = await startCli(
        ['-s', '~/some-skill'],
        environment: {'HOME': tempDir.path},
      );

      final List<String> stdout = await process.stdout.rest.toList();
      expect(stdout.join('\n'), contains('Skill is valid.'));
      await process.shouldExit(0);
    });

    test('overrides valid-yaml-metadata flag to disabled', () async {
      final Directory skillDir = await Directory('${tempDir.path}/invalid-yaml').create();
      await File('${skillDir.path}/SKILL.md').writeAsString('Invalid YAML No Frontmatter');

      // 1. Run normally. Should fail because valid-yaml-metadata defaults to true (error).
      final TestProcess process = await startCli(['-s', skillDir.path]);
      await process.shouldExit(1);

      // 2. Run with --no-valid-yaml-metadata. Should pass because the check is disabled!
      final TestProcess noYamlProcess = await startCli([
        '-s',
        skillDir.path,
        '--no-valid-yaml-metadata',
      ]);
      await noYamlProcess.shouldExit(0);
    });

    test('fails if -d specifies a directory with zero skills', () async {
      final Directory emptyDir = await Directory('${tempDir.path}/empty-root').create();

      final TestProcess process = await startCli(['-d', emptyDir.path]);

      await process.shouldExit(1);
      final List<String> stderr = await process.stderr.rest.toList();
      expect(
        stderr.join('\n'),
        contains('No skills found to validate in the specified directories.'),
      );
    });

    test('fails if -d specifies a single skill directory (no sub-folders found)', () async {
      final Directory skillAsRoot = await Directory('${tempDir.path}/single-skill-root').create();
      await File('${skillAsRoot.path}/SKILL.md').writeAsString(
        '${buildFrontmatter(name: 'single-skill-root', description: 'Not a root, but a skill folder.')}Body',
      );

      final TestProcess process = await startCli(['-d', skillAsRoot.path]);

      await process.shouldExit(1);
      final List<String> stderr = await process.stderr.rest.toList();
      expect(
        stderr.join('\n'),
        contains(
          'appears to be an individual skill. Use --skill / -s instead of -d / --skills-directory.',
        ),
      );
    });

    test('validates multiple skills with multiple -s flags', () async {
      final Directory skill1 = await Directory('${tempDir.path}/skill-1').create();
      await File(
        '${skill1.path}/SKILL.md',
      ).writeAsString('${buildFrontmatter(name: 'skill-1', description: 'Skill 1')}Body');

      final Directory skill2 = await Directory('${tempDir.path}/skill-2').create();
      await File(
        '${skill2.path}/SKILL.md',
      ).writeAsString('${buildFrontmatter(name: 'skill-2', description: 'Skill 2')}Body');

      final TestProcess process = await startCli(['-s', skill1.path, '-s', skill2.path]);

      await process.shouldExit(0);
      final List<String> stdout = await process.stdout.rest.toList();
      final String stdoutStr = stdout.join('\n');
      expect(stdoutStr, contains('--- Validating skill: skill-1 ---'));
      expect(stdoutStr, contains('--- Validating skill: skill-2 ---'));
    });

    test('handles malformed JSON ignore-file gracefully by falling back', () async {
      final malformedFile = File(p.join(tempDir.path, 'malformed.json'));
      await malformedFile.writeAsString('{ malformed json }');

      final Directory skillFolder = await Directory(p.join(tempDir.path, 'skill-x')).create();
      await File(
        p.join(skillFolder.path, 'SKILL.md'),
      ).writeAsString('${buildFrontmatter(name: 'skill-x', description: 'Valid skill')}Body');

      final TestProcess process = await startCli([
        '-s',
        skillFolder.path,
        '--ignore-file',
        malformedFile.path,
      ]);

      final String stderr = (await process.stderr.rest.toList()).join('\n');
      final String stdout = (await process.stdout.rest.toList()).join('\n');
      await process.shouldExit(0); // Valid skill should still pass
      expect(stdout, contains('Evaluating directory:'));
      expect(stderr, contains('Ignore file error: ${malformedFile.path} is not valid JSON'));
    });

    test('writes ignore file errors as SARIF configuration notifications', () async {
      final malformedFile = File(p.join(tempDir.path, 'malformed.json'));
      await malformedFile.writeAsString('{ malformed json }');
      final Directory skillFolder = await Directory(p.join(tempDir.path, 'skill-x')).create();
      await File(
        p.join(skillFolder.path, 'SKILL.md'),
      ).writeAsString('${buildFrontmatter(name: 'skill-x', description: 'Valid skill')}Body');

      final TestProcess process = await startCli([
        '-s',
        skillFolder.path,
        '--ignore-file',
        'malformed.json',
        '--format=sarif',
      ], workingDirectory: tempDir.path);

      final String stderr = await process.stderrStream().join('\n');
      final String stdout = await process.stdoutStream().join('\n');
      await process.shouldExit(0);
      final Map<String, Object?> invocation = sarifInvocation(stdout);
      expect(invocation['executionSuccessful'], isTrue, reason: stdout);
      expect(invocation['toolConfigurationNotifications'], [
        {
          'level': 'warning',
          'message': {'text': contains('malformed.json is not valid JSON')},
          'locations': [
            {
              'physicalLocation': {
                'artifactLocation': {'uri': 'malformed.json', 'uriBaseId': '%SRCROOT%'},
              },
            },
          ],
        },
      ], reason: stdout);
      expect(stderr, contains('Ignore file error: '));
    });

    test('CLI help displays all registered rules', () async {
      final TestProcess process = await startCli(['--help']);
      await process.shouldExit(0);
      final List<String> stdout = await process.stdout.rest.toList();
      final String stdoutStr = stdout.join('\n');

      for (final CheckType check in RuleRegistry.allChecks) {
        expect(stdoutStr, contains(check.name));
      }
    });

    test('CLI help displays path-does-not-exist', () async {
      final TestProcess process = await startCli(['--help']);
      await process.shouldExit(0);
      final List<String> stdout = await process.stdout.rest.toList();
      final String stdoutStr = stdout.join('\n');

      expect(stdoutStr, contains(Validator.pathDoesNotExist));
    });

    test('ignores directory missing SKILL.md if listed in ignore file', () async {
      final Directory skillsDir = await Directory('${tempDir.path}/skills').create();

      // Create a valid skill
      final Directory skillDir = await Directory('${skillsDir.path}/valid-skill').create();
      await File(
        '${skillDir.path}/SKILL.md',
      ).writeAsString('---\nname: valid-skill\ndescription: A valid skill\n---\nBody');

      // Create a non-skill directory
      await Directory('${skillsDir.path}/contributing').create();

      // Create ignore file
      final ignoreFile = File('${tempDir.path}/$defaultIgnoreFileName');
      await ignoreFile.writeAsString(
        jsonEncode({
          SkillsIgnores.skillsKey: {
            'contributing': [
              {
                IgnoreEntry.ruleIdKey: Validator.pathDoesNotExist,
                IgnoreEntry.fileNameKey: 'skills/contributing',
              },
            ],
          },
        }),
      );

      final configFile = File('${tempDir.path}/skills_lint.yaml');
      await configFile.writeAsString(
        const Configuration(
          directoryConfigs: [LintTargetConfig(path: 'skills', ignoreFile: defaultIgnoreFileName)],
        ).toYamlString(),
      );

      final TestProcess process = await startCli(['-d', 'skills'], workingDirectory: tempDir.path);

      await process.shouldExit(0);

      final List<String> stdout = await process.stdout.rest.toList();
      final String stdoutStr = stdout.join('\n');
      expect(stdoutStr, contains('--- Validating skill: valid-skill ---'));
      expect(stdoutStr, contains('--- Validating skill: contributing ---'));
    });

    test('CLI reports trailing whitespace as error when enabled via config', () async {
      final Directory skillDir = await Directory('${tempDir.path}/test-skill').create();
      await File(
        '${skillDir.path}/SKILL.md',
      ).writeAsString('${buildFrontmatter(name: 'test-skill')}Line with 1 space \n');

      final configFile = File('${tempDir.path}/skills_lint.yaml');
      await configFile.writeAsString(
        const Configuration(
          directoryConfigs: [
            LintTargetConfig(
              path: 'test-skill',
              ruleConfigs: {
                'check-trailing-whitespace': RuleConfigPatch(severity: AnalysisSeverity.error),
              },
            ),
          ],
        ).toYamlString(),
      );

      final TestProcess process = await startCli([
        '-s',
        'test-skill',
      ], workingDirectory: tempDir.path);

      final List<String> stderr = await process.stderr.rest.toList();
      final String stderrStr = stderr.join('\n');
      expect(stderrStr, contains('has 1 trailing space(s)'));
      await process.shouldExit(1);
    });

    test('--fix --dry-run shows diff but does not modify file', () async {
      final Directory skillDir = await Directory('${tempDir.path}/test-skill').create();
      await File(
        '${skillDir.path}/SKILL.md',
      ).writeAsString('${buildFrontmatter(name: 'test-skill')}Line with 1 space \n');

      final TestProcess process = await startCli([
        '-s',
        skillDir.path,
        '--fix',
        '--dry-run',
        '--check-trailing-whitespace',
      ]);

      final List<String> stdout = await process.stdout.rest.toList();
      final String stdoutStr = stdout.join('\n');
      expect(stdoutStr, contains('[Dry Run] Proposed changes for test-skill (SKILL.md):'));

      await process.shouldExit(1);

      // Verify file was not modified
      final String content = await File('${skillDir.path}/SKILL.md').readAsString();
      expect(content, contains('Line with 1 space \n'));
    });

    test('--fix without --dry-run writes fixes to disk', () async {
      final Directory skillDir = await Directory('${tempDir.path}/test-skill').create();
      await File(
        '${skillDir.path}/SKILL.md',
      ).writeAsString('${buildFrontmatter(name: 'test-skill')}Line with 1 space \n');

      final TestProcess process = await startCli([
        '-s',
        skillDir.path,
        '--fix',
        '--check-trailing-whitespace',
      ]);

      final List<String> stdout = await process.stdout.rest.toList();
      expect(stdout.join('\n'), contains('Applied fixes for test-skill'));

      await process.shouldExit(0);

      // Verify file was modified
      final String content = await File('${skillDir.path}/SKILL.md').readAsString();
      expect(content, isNot(contains('Line with 1 space \n')));
      expect(content, contains('Line with 1 space\n'));
    });

    test('--fix prints the diagnostics that remain after the fix', () async {
      // The trailing whitespace has a fix and the broken link has none.
      final Directory skillDir = await createDummySkill(
        tempDir,
        name: 'test-skill',
        skillContent: '${buildFrontmatter(name: 'test-skill')}See [doc](missing.md). \n',
      );

      final TestProcess process = await startCli([
        '-s',
        skillDir.path,
        '--check-trailing-whitespace',
        '--check-relative-paths',
        '--fix',
      ]);

      final String stdout = (await process.stdout.rest.toList()).join('\n');
      final String stderr = (await process.stderr.rest.toList()).join('\n');
      expect(stdout, contains('Applied fixes for test-skill'));
      // Only the result after the fix is printed.
      expect(stderr, isNot(contains('trailing space')));
      expect(stderr, contains('Linked file does not exist: missing.md'));
      await process.shouldExit(1);
    });

    test("--fix --no-<rule>-fix skips only that rule's fix and still reports it", () async {
      final String other = (await File(p.join(tempDir.path, 'other.md')).create()).path;
      final Directory skillDir = await createDummySkill(
        tempDir,
        name: 'test-skill',
        skillContent: '${buildFrontmatter(name: 'test-skill')}See [other]($other). \n',
      );

      final TestProcess process = await startCli([
        '-s',
        skillDir.path,
        '--check-trailing-whitespace',
        '--no-check-trailing-whitespace-fix',
        '--fix',
      ]);

      final String stderr = (await process.stderr.rest.toList()).join('\n');
      expect(stderr, contains('trailing space'));
      await process.shouldExit(1);
      // The check-absolute-paths fix still runs; the trailing space stays.
      expect(
        await File(p.join(skillDir.path, 'SKILL.md')).readAsString(),
        '${buildFrontmatter(name: 'test-skill')}See [other](../other.md). \n',
      );
    });

    test('fix: false in skills_lint.yaml skips the fix until --<rule>-fix overrides it', () async {
      final String other = (await File(p.join(tempDir.path, 'other.md')).create()).path;
      final Directory skillDir = await createDummySkill(
        tempDir,
        name: 'test-skill',
        skillContent: '${buildFrontmatter(name: 'test-skill')}See [other]($other). \n',
      );
      final skillFile = File(p.join(skillDir.path, 'SKILL.md'));
      const config = Configuration(
        ruleConfigs: {
          TrailingWhitespaceRule.ruleName: RuleConfigPatch(
            severity: AnalysisSeverity.error,
            mayFix: false,
          ),
        },
      );
      await File(p.join(tempDir.path, 'skills_lint.yaml')).writeAsString(config.toYamlString());

      // The CLI reads skills_lint.yaml from its working directory.
      final TestProcess yamlOnly = await startCli([
        '-s',
        skillDir.path,
        '--fix',
      ], workingDirectory: tempDir.path);

      expect((await yamlOnly.stderr.rest.toList()).join('\n'), contains('trailing space'));
      await yamlOnly.shouldExit(1);
      // The check-absolute-paths fix still runs; the trailing space stays.
      expect(
        await skillFile.readAsString(),
        '${buildFrontmatter(name: 'test-skill')}See [other](../other.md). \n',
      );

      final TestProcess cliOverride = await startCli([
        '-s',
        skillDir.path,
        '--fix',
        '--check-trailing-whitespace-fix',
      ], workingDirectory: tempDir.path);

      await cliOverride.shouldExit(0);
      expect(
        await skillFile.readAsString(),
        '${buildFrontmatter(name: 'test-skill')}See [other](../other.md).\n',
      );
    });

    test('--fix skips a fix that would add an error', () async {
      // Making the absolute link relative would make it leave the skill, which
      // within-skill reports as an error. The link is a warning as it is.
      final String root = tempDir.resolveSymbolicLinksSync();
      final String guidePath = p.join(root, 'shared', 'guide.md');
      await File(guidePath).create(recursive: true);
      final content = '${buildFrontmatter(name: 'my-skill')}See [guide]($guidePath).\n';
      final Directory skillDir = await createDummySkill(
        Directory(p.join(root, 'skills')),
        name: 'my-skill',
        skillContent: content,
      );

      final TestProcess process = await startCli([
        '--ignore-config',
        '-s',
        skillDir.path,
        '--check-relative-paths',
        '--check-relative-paths-within-skill=true',
        '--fix',
      ]);

      final String stdout = (await process.stdout.rest.toList()).join('\n');
      expect(
        stdout,
        contains(
          'Skipped the ${AbsolutePathsRule.ruleName} fix: '
          'it would add ${RelativePathsRule.ruleName} diagnostics.',
        ),
      );
      await process.shouldExit(0);
      expect(File(p.join(skillDir.path, 'SKILL.md')).readAsStringSync(), content);
    });

    test('--fix-apply alias still works but prints a deprecation notice', () async {
      final Directory skillDir = await Directory('${tempDir.path}/test-skill').create();
      await File(
        '${skillDir.path}/SKILL.md',
      ).writeAsString('${buildFrontmatter(name: 'test-skill')}Line with 1 space \n');

      final TestProcess process = await startCli([
        '-s',
        skillDir.path,
        '--fix-apply',
        '--check-trailing-whitespace',
      ]);

      final List<String> stdout = await process.stdout.rest.toList();
      final List<String> stderr = await process.stderr.rest.toList();
      expect(stderr.join('\n'), contains(fixApplyDeprecationMsg));
      expect(stdout.join('\n'), contains('Applied fixes for test-skill'));

      await process.shouldExit(0);

      // File still modified — alias preserves behavior.
      final String content = await File('${skillDir.path}/SKILL.md').readAsString();
      expect(content, contains('Line with 1 space\n'));
    });

    test('--fix does not modify file if lint is ignored', () async {
      final Directory skillDir = await Directory('${tempDir.path}/test-skill').create();
      await File(
        '${skillDir.path}/SKILL.md',
      ).writeAsString('${buildFrontmatter(name: 'test-skill')}Line with 1 space \n');

      final ignoreFile = File('${skillDir.path}/$defaultIgnoreFileName');
      await ignoreFile.writeAsString(
        jsonEncode({
          SkillsIgnores.skillsKey: {
            'test-skill': [
              {
                IgnoreEntry.ruleIdKey: 'check-trailing-whitespace',
                IgnoreEntry.fileNameKey: 'SKILL.md',
              },
            ],
          },
        }),
      );

      final TestProcess process = await startCli([
        '-s',
        skillDir.path,
        '--fix',
        '--check-trailing-whitespace',
      ]);

      await process.shouldExit(0);

      final String content = await File('${skillDir.path}/SKILL.md').readAsString();
      expect(content, contains('Line with 1 space \n'));
    });

    group('--fix with ignored check-absolute-paths findings', () {
      late Directory skillDir;
      late String kept;
      late String other;
      late String content;

      File skillFile() => File(p.join(skillDir.path, 'SKILL.md'));

      setUp(() async {
        skillDir = await Directory(p.join(tempDir.path, 'test-skill')).create();
        kept = (await File(p.join(tempDir.path, 'kept.md')).create()).path;
        other = (await File(p.join(tempDir.path, 'other.md')).create()).path;
        content =
            '${buildFrontmatter(name: 'test-skill')}'
            '[Kept 1]($kept)\n[Other 1]($other)\n[Kept 2]($kept)\n[Other 2]($other)\n';
        await skillFile().writeAsString(content);
      });

      Map<String, String> subjectEntry(String subject) => {
        IgnoreEntry.ruleIdKey: 'check-absolute-paths',
        IgnoreEntry.fileNameKey: 'SKILL.md',
        IgnoreEntry.subjectKey: subject,
      };

      test('rewrites the links that no entry covers and keeps the ignored one', () async {
        await _writeIgnoreFile(skillDir, 'test-skill', [subjectEntry(kept)]);

        final TestProcess fix = await startCli(['-s', skillDir.path, '--fix']);
        await fix.shouldExit(0);

        final String fixed = await skillFile().readAsString();
        expect(
          fixed,
          '${buildFrontmatter(name: 'test-skill')}'
          '[Kept 1]($kept)\n[Other 1](../other.md)\n[Kept 2]($kept)\n[Other 2](../other.md)\n',
        );
        // Validating again with the same ignores finds nothing un-ignored. The
        // kept entry matches a finding, so it isn't reported stale.
        final TestProcess check = await startCli(['-s', skillDir.path]);
        final String output = [
          ...await check.stdoutStream().toList(),
          ...await check.stderrStream().toList(),
        ].join('\n');
        await check.shouldExit(0);
        expect(output, isNot(contains('Absolute filepath found')));
        expect(output, isNot(contains('Stale ignore entry')));
      });

      test('leaves the file unchanged when an entry without a subject covers it', () async {
        await _writeIgnoreFile(skillDir, 'test-skill', [
          {IgnoreEntry.ruleIdKey: 'check-absolute-paths', IgnoreEntry.fileNameKey: 'SKILL.md'},
        ]);

        final TestProcess process = await startCli(['-s', skillDir.path, '--fix']);
        await process.shouldExit(0);

        expect(await skillFile().readAsString(), content);
      });

      test('leaves the file unchanged when entries cover every link', () async {
        await _writeIgnoreFile(skillDir, 'test-skill', [subjectEntry(kept), subjectEntry(other)]);

        final TestProcess process = await startCli(['-s', skillDir.path, '--fix']);
        await process.shouldExit(0);

        expect(await skillFile().readAsString(), content);
      });
    });

    test('--fix does not modify file if invalid-skill-name is ignored', () async {
      final Directory skillDir = await Directory('${tempDir.path}/my_skill').create();
      await File('${skillDir.path}/SKILL.md').writeAsString('''
---
name: wrong-name
description: A test skill
---
Body''');

      final ignoreFile = File('${skillDir.path}/$defaultIgnoreFileName');
      await ignoreFile.writeAsString(
        jsonEncode({
          SkillsIgnores.skillsKey: {
            'my_skill': [
              {IgnoreEntry.ruleIdKey: 'invalid-skill-name', IgnoreEntry.fileNameKey: 'SKILL.md'},
            ],
          },
        }),
      );

      final TestProcess process = await startCli(['-s', skillDir.path, '--fix']);

      await process.shouldExit(0);

      final String content = await File('${skillDir.path}/SKILL.md').readAsString();
      expect(content, contains('name: wrong-name'));
    });

    test('validates published-skill-name when enabled via CLI flag', () async {
      final pkgDir = Directory('${tempDir.path}/test_pkg');
      await pkgDir.create(recursive: true);
      await File('${pkgDir.path}/pubspec.yaml').writeAsString('name: test_pkg\n');
      final skillDir = Directory('${pkgDir.path}/skills/dart-test-pkg-setup');
      await skillDir.create(recursive: true);
      await File('${skillDir.path}/SKILL.md').writeAsString('''
---
name: dart-test-pkg-setup
description: Setup skill
---
Body''');

      final TestProcess process = await startCli(['-s', skillDir.path, '--published-skill-name']);

      await process.shouldExit(1);
      final List<String> stderr = await process.stderr.rest.toList();
      final String stderrStr = stderr.join('\n');
      expect(
        stderrStr,
        contains(
          'Skill "dart-test-pkg-setup" does not follow the Dart package published skill naming convention',
        ),
      );
      expect(stderrStr, contains('Suggested name: "test-pkg-setup"'));
      expect(stderrStr, contains('Fix by re-running your validation command with `--fix`'));
    });

    test('--fix on published-skill-name aligns frontmatter and renames directory', () async {
      final pkgDir = Directory('${tempDir.path}/test_pkg_fix');
      await pkgDir.create(recursive: true);
      await File('${pkgDir.path}/pubspec.yaml').writeAsString('name: test_pkg\n');
      final skillDir = Directory('${pkgDir.path}/skills/dart-test-pkg-setup');
      await skillDir.create(recursive: true);
      await File('${skillDir.path}/SKILL.md').writeAsString('''
---
name: dart-test-pkg-setup
description: Setup skill
---
Body''');

      final TestProcess process = await startCli([
        '-s',
        skillDir.path,
        '--published-skill-name',
        '--fix',
      ]);

      await process.shouldExit(0);
      final List<String> stdout = await process.stdout.rest.toList();
      final String stdoutStr = stdout.join('\n');
      expect(stdoutStr, contains('Renamed skill directory: dart-test-pkg-setup -> test-pkg-setup'));

      // Check that old directory is gone and new directory exists with updated SKILL.md
      expect(skillDir.existsSync(), isFalse);
      final newDir = Directory('${pkgDir.path}/skills/test-pkg-setup');
      expect(newDir.existsSync(), isTrue);
      final String content = await File('${newDir.path}/SKILL.md').readAsString();
      expect(content, contains('name: test-pkg-setup'));
    });

    test(
      '--fix --dry-run on published-skill-name previews proposed directory rename without renaming',
      () async {
        final pkgDir = Directory('${tempDir.path}/test_pkg_dry');
        await pkgDir.create(recursive: true);
        await File('${pkgDir.path}/pubspec.yaml').writeAsString('name: test_pkg\n');
        final skillDir = Directory('${pkgDir.path}/skills/dart-test-pkg-setup');
        await skillDir.create(recursive: true);
        await File('${skillDir.path}/SKILL.md').writeAsString('''
---
name: dart-test-pkg-setup
description: Setup skill
---
Body''');

        final TestProcess process = await startCli([
          '-s',
          skillDir.path,
          '--published-skill-name',
          '--fix',
          '--dry-run',
        ]);

        await process.shouldExit(1);
        final List<String> stdout = await process.stdout.rest.toList();
        final String stdoutStr = stdout.join('\n');
        expect(
          stdoutStr,
          contains('[Dry Run] Proposed directory rename: dart-test-pkg-setup -> test-pkg-setup'),
        );

        // Verify directory was NOT renamed on disk
        expect(skillDir.existsSync(), isTrue);
        final String content = await File('${skillDir.path}/SKILL.md').readAsString();
        expect(content, contains('name: dart-test-pkg-setup'));
      },
    );

    test(
      '--fix with trailing whitespace fix does not rename directory when invalid-skill-name is ignored',
      () async {
        final skillDir = Directory('${tempDir.path}/skill-dir-name');
        await skillDir.create(recursive: true);
        await File('${skillDir.path}/SKILL.md').writeAsString('''
---
name: ignored-frontmatter-name
description: A description
---
Body with trailing space   
''');
        final ignoreFile = File('${tempDir.path}/$defaultIgnoreFileName');
        await ignoreFile.writeAsString(
          jsonEncode({
            SkillsIgnores.skillsKey: {
              'skill-dir-name': [
                {IgnoreEntry.ruleIdKey: 'invalid-skill-name', IgnoreEntry.fileNameKey: 'SKILL.md'},
              ],
            },
          }),
        );

        final TestProcess process = await startCli([
          '-s',
          skillDir.path,
          '--check-trailing-whitespace',
          '--ignore-file',
          ignoreFile.path,
          '--fix',
        ]);

        await process.shouldExit(0);

        // Directory name must remain unchanged on disk
        expect(skillDir.existsSync(), isTrue);
        final String content = await File('${skillDir.path}/SKILL.md').readAsString();
        expect(content, contains('name: ignored-frontmatter-name'));
        expect(content, contains('Body with trailing space\n'));
      },
    );

    test('--format=sarif exits 0 and emits valid SARIF JSON for valid skill', () async {
      final Directory skillDir = await Directory('${tempDir.path}/valid-skill').create();
      await File(
        '${skillDir.path}/SKILL.md',
      ).writeAsString('${buildFrontmatter(name: 'valid-skill', description: 'A valid skill')}Body');

      final TestProcess process = await startCli(['-s', skillDir.path, '--format=sarif']);

      final Future<String> stdoutFuture = process.stdoutStream().join('\n');
      final Future<String> stderrFuture = process.stderrStream().join('\n');
      await process.shouldExit(0);
      final String output = await stdoutFuture;
      expect(await stderrFuture, isEmpty);
      final jsonMap = jsonDecode(output) as Map<String, dynamic>;

      expect(
        jsonMap[r'$schema'],
        equals(
          'https://docs.oasis-open.org/sarif/sarif/v2.1.0/errata01/os/schemas/sarif-schema-2.1.0.json',
        ),
      );
      expect(jsonMap['version'], equals('2.1.0'));
      final runs = jsonMap['runs'] as List<dynamic>;
      expect(runs.length, equals(1));
      final run = runs.first as Map<String, dynamic>;
      final tool = run['tool'] as Map<String, dynamic>;
      final driver = tool['driver'] as Map<String, dynamic>;
      expect(driver['name'], equals('skills_lint'));
      expect(run['results'], isEmpty);
      expect(output, isNot(contains('Evaluating directory:')));
      expect(output, isNot(contains('Validating skill:')));
      expect(output, isNot(contains('Skill is valid.')));
    });

    test(
      '--format=sarif exits 1 and emits SARIF findings to stdout and summary to stderr',
      () async {
        final Directory skillDir = await Directory('${tempDir.path}/invalid-skill').create();
        await File('${skillDir.path}/SKILL.md').writeAsString('No frontmatter here');

        final TestProcess process = await startCli(['-s', skillDir.path, '--format=sarif']);

        final Future<String> stdoutFuture = process.stdoutStream().join('\n');
        final Future<String> stderrFuture = process.stderrStream().join('\n');
        await process.shouldExit(1);
        final String output = await stdoutFuture;
        final String stderrOutput = await stderrFuture;
        final jsonMap = jsonDecode(output) as Map<String, dynamic>;

        expect(jsonMap['version'], equals('2.1.0'));
        final runs = jsonMap['runs'] as List<dynamic>;
        final run = runs.first as Map<String, dynamic>;
        final results = run['results'] as List<dynamic>;
        expect(results, isNotEmpty);
        final firstResult = results.first as Map<String, dynamic>;
        expect(firstResult['ruleId'], equals('valid-yaml-metadata'));
        expect(firstResult['level'], equals('error'));
        final locations = firstResult['locations'] as List<dynamic>;
        expect(locations, isNotEmpty);
        final artifactLocation =
            ((locations.first as Map<String, dynamic>)['physicalLocation']
                    as Map<String, dynamic>)['artifactLocation']
                as Map<String, dynamic>;
        expect(
          artifactLocation['uri'],
          equals('${p.basename(tempDir.path)}/invalid-skill/SKILL.md'),
          reason: output,
        );
        expect(artifactLocation['uriBaseId'], equals('%SRCROOT%'), reason: output);
        expect(output, isNot(contains('Evaluating directory:')));
        expect(output, isNot(contains('Validating skill:')));
        expect(output, isNot(contains('Skill is invalid:')));
        expect(stderrOutput, isNot(contains('Evaluating directory:')));
        expect(stderrOutput, contains('--- Validating skill: invalid-skill ---'));
        expect(stderrOutput, contains('Skill is invalid:'));
        expect(stderrOutput, contains('Missing YAML metadata in SKILL.md'));
      },
    );

    test(
      '--format=sarif relativizes results and notifications passed via a symlinked directory',
      () async {
        final sandbox = Directory(tempDir.resolveSymbolicLinksSync());
        final realRepo = Directory(p.join(sandbox.path, 'real-repo'))..createSync();
        final Directory skillDir = await Directory(
          p.join(realRepo.path, 'skills', 'bad-skill'),
        ).create(recursive: true);
        await File(p.join(skillDir.path, 'SKILL.md')).writeAsString('No frontmatter here');
        final String linkedRepo = p.join(sandbox.path, 'linked-repo');
        Link(linkedRepo).createSync(realRepo.path);

        final TestProcess lintProcess = await startCli([
          '-d',
          p.join(linkedRepo, 'skills'),
          '--format=sarif',
        ], workingDirectory: realRepo.path);
        final String lintStdout = await lintProcess.stdoutStream().join('\n');
        await lintProcess.shouldExit(1);

        final lintJson = jsonDecode(lintStdout) as Map<String, dynamic>;
        final lintRun = (lintJson['runs'] as List<dynamic>).single as Map<String, dynamic>;
        final lintResults = lintRun['results'] as List<dynamic>;
        expect(lintResults, isNotEmpty, reason: lintStdout);
        final resultLoc =
            ((((lintResults.first as Map<String, dynamic>)['locations'] as List<dynamic>).single
                        as Map<String, dynamic>)['physicalLocation']
                    as Map<String, dynamic>)['artifactLocation']
                as Map<String, dynamic>;
        expect(resultLoc['uri'], equals('skills/bad-skill/SKILL.md'), reason: lintStdout);
        expect(resultLoc['uriBaseId'], equals('%SRCROOT%'), reason: lintStdout);

        final TestProcess configProcess = await startCli([
          '--config',
          p.join(linkedRepo, 'missing.yaml'),
          '--format=sarif',
        ], workingDirectory: realRepo.path);
        final String configStdout = await configProcess.stdoutStream().join('\n');
        await configProcess.shouldExit(ExitCode.config.code);

        final Map<String, Object?> invocation = sarifInvocation(configStdout);
        expect(invocation['toolConfigurationNotifications'], [
          {
            'level': 'error',
            'message': {'text': 'Configuration file not found'},
            'locations': [
              {
                'physicalLocation': {
                  'artifactLocation': {'uri': 'missing.yaml', 'uriBaseId': '%SRCROOT%'},
                },
              },
            ],
          },
        ], reason: configStdout);
      },
    );

    test(
      '--format=sarif with --generate-baseline exits 0 and does not print errors to stderr',
      () async {
        final Directory skillDir = await Directory('${tempDir.path}/baseline-sarif-skill').create();
        await File('${skillDir.path}/SKILL.md').writeAsString('No frontmatter here');

        final TestProcess process = await startCli([
          '-s',
          skillDir.path,
          '--format=sarif',
          '--generate-baseline',
        ]);

        final Future<String> stdoutFuture = process.stdoutStream().join('\n');
        final Future<String> stderrFuture = process.stderrStream().join('\n');
        await process.shouldExit(0);
        final String output = await stdoutFuture;
        final String stderrOutput = await stderrFuture;

        expect(jsonDecode(output), isA<Map<String, dynamic>>());
        expect(stderrOutput, isNot(contains('Skill is invalid:')));
      },
    );

    test('--format=json exits 0 and emits JSON array for valid skill', () async {
      final Directory skillDir = await Directory('${tempDir.path}/valid-skill').create();
      await File(
        '${skillDir.path}/SKILL.md',
      ).writeAsString('${buildFrontmatter(name: 'valid-skill', description: 'A valid skill')}Body');

      final TestProcess process = await startCli(['-s', skillDir.path, '--format=json']);

      await process.shouldExit(0);
      final List<String> stdout = await process.stdout.rest.toList();
      final String output = stdout.join('\n');
      final jsonList = jsonDecode(output) as List<dynamic>;

      expect(jsonList.length, equals(1));
      final skillObj = jsonList.first as Map<String, dynamic>;
      expect(skillObj['skillName'], equals('valid-skill'));
      expect(skillObj['isValid'], isTrue);
      expect(skillObj['errors'], isEmpty);
      expect(output, isNot(contains('Evaluating directory:')));
      expect(output, isNot(contains('Validating skill:')));
      expect(output, isNot(contains('Skill is valid.')));
    });

    test('--format=json exits 1 and emits JSON array with errors for invalid skill', () async {
      final Directory skillDir = await Directory('${tempDir.path}/invalid-skill').create();
      await File('${skillDir.path}/SKILL.md').writeAsString('No frontmatter here');

      final TestProcess process = await startCli(['-s', skillDir.path, '--format=json']);

      await process.shouldExit(1);
      final List<String> stdout = await process.stdout.rest.toList();
      final String output = stdout.join('\n');
      final jsonList = jsonDecode(output) as List<dynamic>;

      expect(jsonList.length, equals(1));
      final skillObj = jsonList.first as Map<String, dynamic>;
      expect(skillObj['skillName'], equals('invalid-skill'));
      expect(skillObj['isValid'], isFalse);
      expect(skillObj['errors'], isNotEmpty);
    });

    test('--format with invalid option exits with code 64', () async {
      final TestProcess process = await startCli(['-s', 'foo', '--format=invalid_format']);

      await process.shouldExit(64);
    });

    test('--fix combined with --format=sarif exits with code 64 and explains conflict', () async {
      final TestProcess process = await startCli(['-s', 'foo', '--fix', '--format=sarif']);

      await process.shouldExit(64);
      final List<String> stderr = await process.stderr.rest.toList();
      final String output = stderr.join();
      expect(output, contains('Cannot combine --fix with --format=sarif'));
      expect(output, contains('applying fixes modifies files described by the report'));
    });

    test('--fix combined with --format=json exits with code 64 and explains conflict', () async {
      final TestProcess process = await startCli(['-s', 'foo', '--fix', '--format=json']);

      await process.shouldExit(64);
      final List<String> stderr = await process.stderr.rest.toList();
      final String output = stderr.join();
      expect(output, startsWith('Error: Cannot combine --fix with --format=json: '));
      expect(output, contains('applying fixes modifies files described by the report'));
    });

    test('--fix-apply combined with --format=sarif exits with code 64', () async {
      final TestProcess process = await startCli(['-s', 'foo', '--fix-apply', '--format=sarif']);

      await process.shouldExit(64);
      final List<String> stderr = await process.stderr.rest.toList();
      final String output = stderr.join();
      expect(output, contains('Cannot combine --fix with --format=sarif'));
    });
  });

  group('Missing configured targets', () {
    late Directory repo;

    setUp(() {
      repo = Directory.systemTemp.createTempSync('cli_missing_target_test.');
      Directory(p.join(repo.path, '.agents', 'skills', 'some-skill')).createSync(recursive: true);
      Directory(p.join(repo.path, 'tool')).createSync();
    });

    tearDown(() {
      if (repo.existsSync()) {
        repo.deleteSync(recursive: true);
      }
    });

    /// Writes `tool/skills_lint.yaml` declaring `.agents/skills` under [key] on
    /// line 3, as in issue #38.
    void writeToolConfig(String key) {
      File(p.join(repo.path, 'tool', 'skills_lint.yaml')).writeAsStringSync(
        rawConfigYaml(
          'skills_lint:\n  $key:\n    - path: ".agents/skills"\n',
          reason: 'Pins the declared path to line 3 to verify line-number reporting.',
        ),
      );
    }

    /// Runs the CLI from the repository root with [args].
    Future<({String stdout, String stderr})> run(List<String> args) async {
      final TestProcess process = await startCli([...args], workingDirectory: repo.path);
      final String stdout = await process.stdoutStream().join('\n');
      final String stderr = await process.stderrStream().join('\n');
      await process.shouldExit(1);
      return (stdout: stdout, stderr: stderr);
    }

    test('explains a directory anchored to the configuration file', () async {
      writeToolConfig('directories');

      final ({String stdout, String stderr}) result = await run([
        '--config',
        'tool/skills_lint.yaml',
      ]);

      expect(result.stderr, contains('Specified root directory does not exist:'));
      expect(result.stderr, contains('Declared as ".agents/skills"'));
      expect(result.stderr, contains('${p.join('tool', 'skills_lint.yaml')}:3'));
      expect(result.stderr, contains('Did you mean "../.agents/skills"?'));
    });

    test('locates the SARIF result at the declaring configuration line', () async {
      writeToolConfig('directories');

      final ({String stdout, String stderr}) result = await run([
        '--config',
        'tool/skills_lint.yaml',
        '--format',
        'sarif',
      ]);

      final sarif = jsonDecode(result.stdout) as Map<String, dynamic>;
      final results = ((sarif['runs'] as List).single as Map<String, dynamic>)['results'] as List;
      final Map<String, dynamic> missing = results.cast<Map<String, dynamic>>().firstWhere(
        (r) => ((r['message'] as Map)['text'] as String).contains('Declared as'),
      );
      final physical =
          ((missing['locations'] as List).single as Map)['physicalLocation']
              as Map<String, dynamic>;
      expect((physical['artifactLocation'] as Map)['uri'], 'tool/skills_lint.yaml');
      expect((physical['artifactLocation'] as Map)['uriBaseId'], '%SRCROOT%');
      expect((physical['region'] as Map)['startLine'], 3);
    });

    test('explains a missing individual skill the same way', () async {
      writeToolConfig('individual_skills');

      final ({String stdout, String stderr}) result = await run([
        '--config',
        'tool/skills_lint.yaml',
      ]);

      expect(result.stderr, contains('Specified skill directory does not exist:'));
      expect(result.stderr, contains('Declared as ".agents/skills"'));
    });

    test('suggests a near-miss for a directory typed on the command line', () async {
      Directory(p.join(repo.path, '.claude', 'skills')).createSync(recursive: true);

      final ({String stdout, String stderr}) result = await run(['-d', '.claude/skils']);

      expect(result.stderr, contains('Did you mean ".claude/skills"?'));
      expect(result.stderr, isNot(contains('Declared as')));
    });
  });

  group('Output Format Logging Hygiene', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('cli_format_test.');
      final Directory skillDir = await Directory('${tempDir.path}/test-skill').create();
      await File(
        '${skillDir.path}/SKILL.md',
      ).writeAsString('${buildFrontmatter(name: 'test-skill')}[Link](missing.md)\n');
    });

    tearDown(() async {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    Future<void> runAndAssertValidJson(List<String> args, int expectedExitCode) async {
      final TestProcess process = await startCli([...args], workingDirectory: tempDir.path);

      final String stdoutString = await process.stdoutStream().join('\n');
      final String stderrString = await process.stderrStream().join('\n');
      await process.shouldExit(expectedExitCode);

      try {
        jsonDecode(stdoutString);
      } catch (e) {
        fail(
          'Stdout was not valid JSON! Error: $e\nStdout contents: $stdoutString\nStderr contents: $stderrString',
        );
      }
    }

    test('--format=sarif with --ignore-config produces valid JSON', () async {
      await runAndAssertValidJson(['--ignore-config', '--format=sarif', '-d', tempDir.path], 0);
    });

    test('--format=json with --ignore-config produces valid JSON', () async {
      await runAndAssertValidJson(['--ignore-config', '--format=json', '-d', tempDir.path], 0);
    });

    test('--ignore-config with -q suppresses the ignoring configuration file notice', () async {
      final TestProcess process = await startCli([
        '--ignore-config',
        '-q',
        '-d',
        tempDir.path,
      ], workingDirectory: tempDir.path);
      final String stdoutText = await process.stdoutStream().join('\n');
      await process.shouldExit(0);

      expect(stdoutText, isNot(contains('Ignoring configuration file')));
    });

    test('--format=sarif with -s (single skill) produces valid JSON', () async {
      // Setup ignore config to trigger "Ignoring configuration file due to ignore-config flag"
      await runAndAssertValidJson([
        '--ignore-config',
        '--format=sarif',
        '-s',
        '${tempDir.path}/test-skill',
      ], 0);
    });

    test('configuration warning under --format=sarif produces valid JSON', () async {
      // Cause a configuration warning by providing an unknown rule
      final configFile = File('${tempDir.path}/skills_lint.yaml');
      await configFile.writeAsString(
        const Configuration(
          ruleConfigs: {'unknown-rule': RuleConfigPatch(severity: AnalysisSeverity.error)},
        ).toYamlString(),
      );

      await runAndAssertValidJson([
        '--format=sarif',
        '--allow-misconfigured-keys',
        '-d',
        tempDir.path,
      ], 0);
    });

    group('unknown rule name', () {
      late String configPath;

      setUp(() {
        configPath = p.join(tempDir.path, 'skills_lint.yaml');
        File(configPath).writeAsStringSync(
          const Configuration(
            ruleConfigs: {'check-relative-path': RuleConfigPatch(severity: AnalysisSeverity.error)},
          ).toYamlString(),
        );
      });

      Future<({String stdout, String stderr})> run(List<String> args, int exitCode) async {
        final TestProcess process = await startCli(args, workingDirectory: tempDir.path);
        final String out = await process.stdoutStream().join('\n');
        final String err = await process.stderrStream().join('\n');
        await process.shouldExit(exitCode);
        return (stdout: out, stderr: err);
      }

      void failsWithFormat(String format) {
        test('fails as a configuration error with --format=$format', () async {
          final ({String stdout, String stderr}) result = await run([
            '--format=$format',
            '-d',
            tempDir.path,
          ], ExitCode.config.code);

          expect(
            result.stderr,
            reportsConfigProblem(
              'unknown rule "check-relative-path". Did you mean "check-relative-paths"?',
            ),
          );
          expect(result.stderr, contains('"check-relative-paths"'));
          expect(result.stderr, contains('skills_lint did not run.'));
          expect(result.stdout, isNot(contains('"ruleId"')));
        });
      }

      failsWithFormat('text');
      failsWithFormat('sarif');

      test('fails as a configuration error on stdout with --format=json', () async {
        final ({String stdout, String stderr}) result = await run([
          '--format=json',
          '-d',
          tempDir.path,
        ], ExitCode.config.code);

        expect(result.stderr, isEmpty);
        expect(result.stdout, contains('"ruleId": "invalid-configuration"'));
        expect(
          result.stdout,
          contains(r'unknown rule \"check-relative-path\". Did you mean \"check-relative-paths\"?'),
        );
      });

      test('writes the error as a SARIF configuration notification', () async {
        final ({String stdout, String stderr}) result = await run([
          '--format=sarif',
          '-d',
          tempDir.path,
        ], ExitCode.config.code);

        final Map<String, Object?> invocation = sarifInvocation(result.stdout);
        expect(invocation['executionSuccessful'], isFalse, reason: result.stdout);
        expect(invocation['toolConfigurationNotifications'], [
          {
            'level': 'error',
            'message': {
              'text': 'unknown rule "check-relative-path". Did you mean "check-relative-paths"?',
            },
            'locations': [
              {
                'physicalLocation': {
                  'artifactLocation': {'uri': 'skills_lint.yaml', 'uriBaseId': '%SRCROOT%'},
                  'region': {'startLine': 3, 'startColumn': 5},
                },
              },
            ],
          },
        ]);
        expect(result.stderr, contains('skills_lint did not run.'));
      });

      test('writes a SARIF warning notification with --allow-misconfigured-keys', () async {
        final ({String stdout, String stderr}) result = await run([
          '--allow-misconfigured-keys',
          '--format=sarif',
          '-d',
          tempDir.path,
        ], 0);

        final Map<String, Object?> invocation = sarifInvocation(result.stdout);
        expect(invocation['executionSuccessful'], isTrue, reason: result.stdout);
        expect(invocation['toolConfigurationNotifications'], [
          containsPair('level', 'warning'),
        ], reason: result.stdout);
      });

      test('reports fix-and-format usage error before configuration error', () async {
        final ({String stdout, String stderr}) result = await run([
          '--config',
          configPath,
          '--fix',
          '--format=json',
          '-d',
          tempDir.path,
        ], ExitCode.usage.code);

        expect(result.stderr, contains('Cannot combine --fix with --format=json'));
        expect(result.stderr, isNot(contains('unknown rule')));
        expect(result.stdout, isNot(contains('invalid-configuration')));
      });

      test('is a warning with --allow-misconfigured-keys', () async {
        final ({String stdout, String stderr}) result = await run([
          '--allow-misconfigured-keys',
          '-d',
          tempDir.path,
        ], 0);

        expect(
          result.stderr,
          reportsConfigProblem(
            'unknown rule "check-relative-path". Did you mean "check-relative-paths"?',
            level: ConfigProblemLevel.warning,
          ),
        );
        expect('unknown rule'.allMatches(result.stderr), hasLength(1));
      });

      test('fails on an unknown rule in the file given to --config', () async {
        final String custom = p.join(tempDir.path, 'lint.yaml');
        File(configPath).renameSync(custom);

        final ({String stdout, String stderr}) result = await run([
          '--config',
          'lint.yaml',
          '-d',
          tempDir.path,
        ], ExitCode.config.code);

        expect(
          result.stderr,
          reportsConfigProblem(
            'unknown rule "check-relative-path". Did you mean "check-relative-paths"?',
          ),
        );
      });

      test('names the target entry a typo is in', () async {
        File(configPath).writeAsStringSync(
          const Configuration(
            directoryConfigs: [
              LintTargetConfig(
                path: '.',
                ruleConfigs: {
                  'valid-yaml-metadat': RuleConfigPatch(severity: AnalysisSeverity.error),
                },
              ),
            ],
          ).toYamlString(),
        );

        final ({String stdout, String stderr}) result = await run([], ExitCode.config.code);

        expect(
          result.stderr,
          reportsConfigProblem(
            'unknown rule "valid-yaml-metadat". Did you mean "valid-yaml-metadata"?',
          ),
        );
      });

      test('is not suppressed by a baseline or an ignore file', () async {
        final String ignorePath = p.join(tempDir.path, 'ignore.json');

        await run([
          '--generate-baseline',
          '--ignore-file',
          ignorePath,
          '-d',
          tempDir.path,
        ], ExitCode.config.code);
        expect(File(ignorePath).existsSync(), isFalse);

        File(ignorePath).writeAsStringSync('{"skills": {}}');
        await run(['--ignore-file', ignorePath, '-d', tempDir.path], ExitCode.config.code);
      });
    });

    group('unreadable and spanless configuration files in SARIF', () {
      Future<({String stdout, String stderr})> run(List<String> args, int exitCode) async {
        final TestProcess process = await startCli(args, workingDirectory: tempDir.path);
        final String out = await process.stdoutStream().join('\n');
        final String err = await process.stderrStream().join('\n');
        await process.shouldExit(exitCode);
        return (stdout: out, stderr: err);
      }

      test('writes a missing --config file as a SARIF error notification', () async {
        final ({String stdout, String stderr}) result = await run([
          '--config',
          'missing.yaml',
          '--format=sarif',
          '-d',
          tempDir.path,
        ], ExitCode.config.code);

        final Map<String, Object?> invocation = sarifInvocation(result.stdout);
        expect(invocation['executionSuccessful'], isFalse, reason: result.stdout);
        expect(invocation['toolConfigurationNotifications'], [
          {
            'level': 'error',
            'message': {'text': 'Configuration file not found'},
            'locations': [
              {
                'physicalLocation': {
                  'artifactLocation': {'uri': 'missing.yaml', 'uriBaseId': '%SRCROOT%'},
                },
              },
            ],
          },
        ]);
        expect(result.stderr, contains('Configuration file not found'));
      });

      test('writes a spanless YAML error with the config file location in SARIF', () async {
        // `!!float 1` triggers a wrapped RangeError with no SourceSpan in package:yaml.
        await File(p.join(tempDir.path, 'skills_lint.yaml')).writeAsString('!!float 1\n');

        final ({String stdout, String stderr}) fatal = await run([
          '--format=sarif',
          '-d',
          tempDir.path,
        ], ExitCode.config.code);
        final Map<String, Object?> fatalInvocation = sarifInvocation(fatal.stdout);
        expect(fatalInvocation['executionSuccessful'], isFalse, reason: fatal.stdout);
        expect(fatalInvocation['toolConfigurationNotifications'], [
          {
            'level': 'error',
            'message': {'text': contains('Invalid YAML')},
            'locations': [
              {
                'physicalLocation': {
                  'artifactLocation': {'uri': 'skills_lint.yaml', 'uriBaseId': '%SRCROOT%'},
                },
              },
            ],
          },
        ]);

        final ({String stdout, String stderr}) allowed = await run([
          '--allow-misconfigured-keys',
          '--format=sarif',
          '-d',
          tempDir.path,
        ], 0);
        final Map<String, Object?> allowedInvocation = sarifInvocation(allowed.stdout);
        expect(allowedInvocation['executionSuccessful'], isTrue, reason: allowed.stdout);
        expect(allowedInvocation['toolConfigurationNotifications'], [
          {
            'level': 'warning',
            'message': {'text': contains('Invalid YAML')},
            'locations': [
              {
                'physicalLocation': {
                  'artifactLocation': {'uri': 'skills_lint.yaml', 'uriBaseId': '%SRCROOT%'},
                },
              },
            ],
          },
        ]);
      });
    });

    test(
      '--format=sarif with --allow-misconfigured-keys routes warnings to stderr and emits valid JSON to stdout',
      () async {
        final configFile = File('${tempDir.path}/skills_lint.yaml');
        await configFile.writeAsString(
          rawConfigYaml('''
skills_lint:
  unrecognized_key: true
''', reason: 'Tests --allow-misconfigured-keys with an unrecognized top-level key.'),
        );

        final TestProcess process = await startCli([
          '--format=sarif',
          '--allow-misconfigured-keys',
          '-d',
          tempDir.path,
        ], workingDirectory: tempDir.path);

        final String stdoutString = await process.stdoutStream().join('\n');
        final String stderrString = await process.stderrStream().join('\n');
        await process.shouldExit(0);

        expect(
          stderrString,
          contains('DEPRECATION WARNING: --allow-misconfigured-keys is deprecated'),
        );
        expect(
          stderrString,
          reportsConfigProblem(
            'unknown key "unrecognized_key" in "skills_lint".',
            level: ConfigProblemLevel.warning,
          ),
        );
        expect(() => jsonDecode(stdoutString), returnsNormally);
        final jsonMap = jsonDecode(stdoutString) as Map<String, dynamic>;
        expect(jsonMap['version'], equals('2.1.0'));
      },
    );

    test(
      '--format=json with --allow-misconfigured-keys routes warnings to stderr and emits valid JSON to stdout',
      () async {
        final configFile = File('${tempDir.path}/skills_lint.yaml');
        await configFile.writeAsString(
          rawConfigYaml('''
skills_lint:
  unrecognized_key: true
''', reason: 'Tests --allow-misconfigured-keys with an unrecognized top-level key.'),
        );

        final TestProcess process = await startCli([
          '--format=json',
          '--allow-misconfigured-keys',
          '-d',
          tempDir.path,
        ], workingDirectory: tempDir.path);

        final String stdoutString = await process.stdoutStream().join('\n');
        final String stderrString = await process.stderrStream().join('\n');
        await process.shouldExit(0);

        expect(
          stderrString,
          contains('DEPRECATION WARNING: --allow-misconfigured-keys is deprecated'),
        );
        expect(() => jsonDecode(stdoutString), returnsNormally);
        final jsonList = jsonDecode(stdoutString) as List<dynamic>;
        expect(jsonList, isA<List<dynamic>>());
      },
    );

    test('--format=text still produces the expected human output and is NOT JSON', () async {
      final TestProcess process = await startCli([
        '--format=text',
        '-d',
        tempDir.path,
      ], workingDirectory: tempDir.path);

      final String stdoutString = await process.stdoutStream().join('\n');
      await process.shouldExit(0);

      expect(() => jsonDecode(stdoutString), throwsFormatException);
    });
  });

  group('CLI Usage Routing', () {
    test('invalid flag writes usage to stderr with empty stdout and exit 64', () async {
      final TestProcess process = await startCli(['--this-flag-does-not-exist']);

      final String stdoutString = await process.stdoutStream().join('\n');
      final String stderrString = await process.stderrStream().join('\n');
      await process.shouldExit(64);

      expect(stdoutString, isEmpty);
      expect(stderrString, isNotEmpty);
      expect(stderrString, contains('Usage: skills_lint'));
    });

    test('--help writes usage to stdout with empty stderr and exit 0', () async {
      final TestProcess process = await startCli(['--help']);

      final String stdoutString = await process.stdoutStream().join('\n');
      final String stderrString = await process.stderrStream().join('\n');
      await process.shouldExit(0);

      expect(stdoutString, isNotEmpty);
      expect(stdoutString, contains('Usage: skills_lint'));
      expect(stderrString, isEmpty);
    });

    test('--version writes the package version to stdout and exits 0', () async {
      final TestProcess process = await startCli(['--version']);

      final String stdoutString = await process.stdoutStream().join('\n');
      final String stderrString = await process.stderrStream().join('\n');
      await process.shouldExit(0);

      expect(stdoutString, equals(packageVersion));
      expect(stderrString, isEmpty);
    });

    test('--version --format sarif writes the bare version and exits 0', () async {
      final TestProcess process = await startCli(['--version', '--format', 'sarif']);

      final String stdoutString = await process.stdoutStream().join('\n');
      final String stderrString = await process.stderrStream().join('\n');
      await process.shouldExit(0);

      expect(
        stdoutString,
        equals(packageVersion),
        reason: '--version ignores --format, the way --help does.',
      );
      expect(stderrString, isEmpty);
    });

    test('--help --version writes the bare version and exits 0', () async {
      final TestProcess process = await startCli(['--help', '--version']);

      final String stdoutString = await process.stdoutStream().join('\n');
      final String stderrString = await process.stderrStream().join('\n');
      await process.shouldExit(0);

      expect(
        stdoutString,
        equals(packageVersion),
        reason: '--version ignores every other flag, including --help.',
      );
      expect(stderrString, isEmpty);
    });

    test('--version with an invalid --format value is a usage error', () async {
      final TestProcess process = await startCli(['--version', '--format', 'xml']);

      final String stdoutString = await process.stdoutStream().join('\n');
      await process.shouldExit(64);

      expect(stdoutString, isEmpty);
    });
  });
}

/// Defines CLI tests for exit codes and output when saving an ignore or
/// baseline file fails.
void _defineFailedIgnoreSaveTests(Directory Function() getTempDir) {
  group('failed ignore and baseline saves', () {
    test(
      '--generate-baseline exits 1 and keeps machine output valid when saving the baseline fails',
      () async {
        final Directory skillDir = await createDummySkill(
          getTempDir(),
          name: 'my-skill',
          skillContent: '${buildFrontmatter(name: 'Wrong_Name', description: 'A skill.')}\nBody\n',
        );
        // A directory at the target path causes File.writeAsString to throw
        // FileSystemException on POSIX and Windows.
        final String blockedIgnorePath = p.join(skillDir.path, defaultIgnoreFileName);
        Directory(blockedIgnorePath).createSync();

        for (final format in const ['text', 'json', 'sarif']) {
          final TestProcess process = await startCli([
            '--ignore-config',
            '-s',
            skillDir.path,
            '--generate-baseline',
            '--format=$format',
          ]);
          final Future<String> stdoutFuture = process.stdoutStream().join('\n');
          final Future<String> stderrFuture = process.stderrStream().join('\n');
          final String stdout = await stdoutFuture;
          final String stderr = await stderrFuture;
          printOnFailure('format=$format\nstdout:\n$stdout\nstderr:\n$stderr');

          await process.shouldExit(1);
          expect(
            stderr,
            contains("failed to generate baseline file at '$blockedIgnorePath'"),
            reason: 'stderr for --format=$format should report the failed baseline save.',
          );
          if (format == 'json') {
            expect(jsonDecode(stdout), isA<List<Object?>>(), reason: 'stdout:\n$stdout');
          } else if (format == 'sarif') {
            expect(sarifInvocation(stdout), isA<Map<String, Object?>>());
          }
        }
      },
    );

    test('--fix exits 1 when saving the ignore file after a skill rename fails', () async {
      final pkgDir = Directory(p.join(getTempDir().path, 'test_pkg'))..createSync(recursive: true);
      File(p.join(pkgDir.path, 'pubspec.yaml')).writeAsStringSync('name: test_pkg\n');
      final skillsDir = Directory(p.join(pkgDir.path, 'skills'))..createSync(recursive: true);
      await createDummySkill(
        skillsDir,
        name: 'dart-test-pkg-setup',
        skillContent:
            '${buildFrontmatter(name: 'dart-test-pkg-setup', description: 'Setup skill.')}\nBody\n',
      );
      final ignoreFile = File(p.join(skillsDir.path, defaultIgnoreFileName));
      final String originalIgnores = jsonEncode({
        SkillsIgnores.skillsKey: {
          'dart-test-pkg-setup': [
            {IgnoreEntry.ruleIdKey: 'check-relative-paths', IgnoreEntry.fileNameKey: 'SKILL.md'},
          ],
        },
      });
      ignoreFile.writeAsStringSync(originalIgnores);
      makeFileReadOnly(ignoreFile.path);

      final TestProcess process = await startCli([
        '--ignore-config',
        '-d',
        skillsDir.path,
        '--published-skill-name',
        '--fix',
      ]);
      final Future<String> stdoutFuture = process.stdoutStream().join('\n');
      final Future<String> stderrFuture = process.stderrStream().join('\n');
      final String stdout = await stdoutFuture;
      final String stderr = await stderrFuture;
      printOnFailure('stdout:\n$stdout\nstderr:\n$stderr');

      await process.shouldExit(1);
      expect(stdout, contains('Renamed skill directory: dart-test-pkg-setup -> test-pkg-setup'));
      expect(stdout, contains(TextReporter.skillIsValidMsg));
      expect(stderr, contains("failed to generate baseline file at '${ignoreFile.path}'"));
      expect(ignoreFile.readAsStringSync(), equals(originalIgnores));
    });
  });
}

/// Defines CLI tests for stale ignore reporting when targets share an ignore
/// file.
void _defineSharedIgnoreStaleTests(Directory Function() getTempDir) {
  group('shared ignore file stale reporting', () {
    String resolvedTempDir() => getTempDir().resolveSymbolicLinksSync();

    Future<Directory> createInvalidSkill(Directory parent, String dirName, String fmName) =>
        createDummySkill(
          parent,
          name: dirName,
          skillContent: '${buildFrontmatter(name: fmName, description: 'A skill.')}Body\n',
        );

    Future<List<String>> staleLinesFrom(List<String> args, {int expectedExitCode = 0}) async {
      final TestProcess process = await startCli(args, workingDirectory: resolvedTempDir());
      final List<String> stdoutLines = await process.stdoutStream().toList();
      await process.shouldExit(expectedExitCode);
      return stdoutLines.where((line) => line.startsWith('Stale ignore entry')).toList();
    }

    test('--ignore-file shared across two -d directories reports no stale entries', () async {
      final String workDir = resolvedTempDir();
      final Directory root1 = await Directory(p.join(workDir, 'root1')).create();
      final Directory root2 = await Directory(p.join(workDir, 'root2')).create();
      await createInvalidSkill(root1, 'skill-a', 'Skill_A');
      await createInvalidSkill(root2, 'skill-b', 'Skill_B');

      final baseArgs = [
        '--ignore-config',
        '-d',
        'root1',
        '-d',
        'root2',
        '--ignore-file',
        'shared.json',
      ];
      final TestProcess generate = await startCli([
        ...baseArgs,
        '--generate-baseline',
      ], workingDirectory: workDir);
      await generate.shouldExit(0);

      final List<String> staleLines = await staleLinesFrom(baseArgs);
      expect(staleLines, isEmpty, reason: 'Both entries are in use across root1 and root2.');
    });

    test('two config directories sharing ignore_file report no stale entries', () async {
      final String workDir = resolvedTempDir();
      final Directory root1 = await Directory(p.join(workDir, 'root1')).create();
      final Directory root2 = await Directory(p.join(workDir, 'root2')).create();
      await createInvalidSkill(root1, 'skill-a', 'Skill_A');
      await createInvalidSkill(root2, 'skill-b', 'Skill_B');
      const config = Configuration(
        directoryConfigs: [
          LintTargetConfig(path: 'root1', ignoreFile: 'shared.json'),
          LintTargetConfig(path: 'root2', ignoreFile: 'shared.json'),
        ],
      );
      await File(p.join(workDir, 'skills_lint.yaml')).writeAsString(config.toYamlString());

      final TestProcess generate = await startCli([
        '--generate-baseline',
      ], workingDirectory: workDir);
      await generate.shouldExit(0);

      final List<String> staleLines = await staleLinesFrom(const []);
      expect(staleLines, isEmpty, reason: 'Both entries are in use across configured roots.');
    });

    Future<void> expectSharedAliasRoundTrip(String workDir, String aliasIgnoreFile) async {
      final Directory root1 = await Directory(p.join(workDir, 'root1')).create();
      final Directory root2 = await Directory(p.join(workDir, 'root2')).create();
      final Directory root3 = await Directory(p.join(workDir, 'root3')).create();
      await createInvalidSkill(root1, 'skill-a', 'Skill_A');
      await createInvalidSkill(root2, 'skill-b', 'Skill_B');
      await createInvalidSkill(root3, 'skill-c', 'Skill_C');
      final config = Configuration(
        directoryConfigs: [
          const LintTargetConfig(path: 'root1', ignoreFile: 'shared.json'),
          LintTargetConfig(path: 'root2', ignoreFile: aliasIgnoreFile),
          const LintTargetConfig(path: 'root3', ignoreFile: 'shared.json'),
        ],
      );
      await File(p.join(workDir, 'skills_lint.yaml')).writeAsString(config.toYamlString());

      final TestProcess generate = await startCli([
        '--generate-baseline',
      ], workingDirectory: workDir);
      await generate.shouldExit(0);

      final baselineJson =
          jsonDecode(File(p.join(workDir, 'shared.json')).readAsStringSync())
              as Map<String, dynamic>;
      final skills = baselineJson[SkillsIgnores.skillsKey] as Map<String, dynamic>;
      expect(skills.keys, unorderedEquals(['skill-a', 'skill-b', 'skill-c']));

      final List<String> staleLines = await staleLinesFrom(const []);
      expect(
        staleLines,
        isEmpty,
        reason: 'All three roots share one ignore file even when named through "$aliasIgnoreFile".',
      );
    }

    test(
      'directory symlink alias for a shared ignore_file keeps all baseline entries and reports no stale lines',
      () async {
        final String workDir = resolvedTempDir();
        if (!_tryCreateLink(p.join(workDir, 'alias'), workDir)) {
          markTestSkipped('This platform cannot create a directory symlink here.');
          return;
        }
        await expectSharedAliasRoundTrip(workDir, p.join('alias', 'shared.json'));
      },
    );

    test(
      'file symlink alias for a shared ignore_file keeps all baseline entries and reports no stale lines',
      () async {
        final String workDir = resolvedTempDir();
        final String targetPath = p.join(workDir, 'shared.json');
        await File(targetPath).writeAsString('{}');
        if (!_tryCreateLink(p.join(workDir, 'alias.json'), targetPath)) {
          markTestSkipped('This platform cannot create a file symlink here.');
          return;
        }
        await expectSharedAliasRoundTrip(workDir, 'alias.json');
      },
    );

    test('-s skill and -d directory sharing --ignore-file report no stale entries', () async {
      final String workDir = resolvedTempDir();
      final Directory solo = await Directory(p.join(workDir, 'solo')).create();
      final Directory root1 = await Directory(p.join(workDir, 'root1')).create();
      await createInvalidSkill(solo, 'skill-c', 'Skill_C');
      await createInvalidSkill(root1, 'skill-a', 'Skill_A');

      final List<String> baseArgs = [
        '--ignore-config',
        '-s',
        p.join('solo', 'skill-c'),
        '-d',
        'root1',
        '--ignore-file',
        'shared.json',
      ];
      final TestProcess generate = await startCli([
        ...baseArgs,
        '--generate-baseline',
      ], workingDirectory: workDir);
      await generate.shouldExit(0);

      final List<String> staleLines = await staleLinesFrom(baseArgs);
      expect(staleLines, isEmpty, reason: 'Both entries are in use across -s and -d.');
    });

    test(
      'reports truly stale entries in a shared ignore file once with the ignore file path',
      () async {
        final String workDir = resolvedTempDir();
        final Directory root1 = await Directory(p.join(workDir, 'root1')).create();
        final Directory root2 = await Directory(p.join(workDir, 'root2')).create();
        // skill-a is valid so its ignore entry is truly stale; skill-b uses its entry.
        await createDummySkill(
          root1,
          name: 'skill-a',
          skillContent: '${buildFrontmatter(name: 'skill-a', description: 'A skill.')}Body\n',
        );
        await createInvalidSkill(root2, 'skill-b', 'Skill_B');
        final String sharedIgnorePath = p.join(workDir, 'shared.json');
        await File(sharedIgnorePath).writeAsString(
          jsonEncode({
            SkillsIgnores.skillsKey: {
              'skill-a': [
                {IgnoreEntry.ruleIdKey: 'invalid-skill-name', IgnoreEntry.fileNameKey: 'SKILL.md'},
              ],
              'skill-b': [
                {IgnoreEntry.ruleIdKey: 'invalid-skill-name', IgnoreEntry.fileNameKey: 'SKILL.md'},
              ],
              'removed-skill': [
                {IgnoreEntry.ruleIdKey: 'invalid-skill-name', IgnoreEntry.fileNameKey: 'SKILL.md'},
              ],
            },
          }),
        );

        final List<String> staleLines = await staleLinesFrom([
          '--ignore-config',
          '-d',
          'root1',
          '-d',
          'root2',
          '--ignore-file',
          'shared.json',
        ]);

        final String expectedIgnorePath = p.normalize(sharedIgnorePath);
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
              skillName: 'removed-skill',
              ignorePath: expectedIgnorePath,
            ),
          ]),
        );
      },
    );

    test('-s with --ignore-file does not report entries for non-target skills', () async {
      final String workDir = resolvedTempDir();
      final Directory solo = await Directory(p.join(workDir, 'solo')).create();
      await createInvalidSkill(solo, 'skill-c', 'Skill_C');
      await File(p.join(workDir, 'shared.json')).writeAsString(
        jsonEncode({
          SkillsIgnores.skillsKey: {
            'skill-c': [
              {IgnoreEntry.ruleIdKey: 'invalid-skill-name', IgnoreEntry.fileNameKey: 'SKILL.md'},
            ],
            'other-skill': [
              {IgnoreEntry.ruleIdKey: 'invalid-skill-name', IgnoreEntry.fileNameKey: 'SKILL.md'},
            ],
          },
        }),
      );

      final List<String> staleLines = await staleLinesFrom([
        '--ignore-config',
        '-s',
        p.join('solo', 'skill-c'),
        '--ignore-file',
        'shared.json',
      ]);
      expect(
        staleLines,
        isEmpty,
        reason: 'Entries for skills outside the -s target should not be reported stale.',
      );
    });

    test('--fast-fail across two -d targets sharing --ignore-file does not report '
        'entries for the unreached target', () async {
      final String workDir = resolvedTempDir();
      final Directory root1 = await Directory(p.join(workDir, 'root1')).create();
      final Directory root2 = await Directory(p.join(workDir, 'root2')).create();
      await createInvalidSkill(root1, 'skill-a', 'Skill_A');
      await createInvalidSkill(root2, 'skill-b', 'Skill_B');
      await File(p.join(workDir, 'shared.json')).writeAsString(
        jsonEncode({
          SkillsIgnores.skillsKey: {
            'skill-b': [
              {IgnoreEntry.ruleIdKey: 'invalid-skill-name', IgnoreEntry.fileNameKey: 'SKILL.md'},
            ],
          },
        }),
      );

      final List<String> staleLines = await staleLinesFrom([
        '--ignore-config',
        '-d',
        'root1',
        '-d',
        'root2',
        '--ignore-file',
        'shared.json',
        '--fast-fail',
      ], expectedExitCode: 1);
      expect(
        staleLines,
        isEmpty,
        reason: 'root2 was never validated after --fast-fail stopped on root1.',
      );
    });

    test('--fast-fail across -s targets reports stale entries only for validated skills', () async {
      final String workDir = resolvedTempDir();
      final Directory solo = await Directory(p.join(workDir, 'solo')).create();
      await createDummySkill(
        solo,
        name: 'a-valid',
        skillContent: '${buildFrontmatter(name: 'a-valid', description: 'A skill.')}Body\n',
      );
      await createInvalidSkill(solo, 'b-broken', 'Skill_B');
      final String sharedIgnorePath = p.join(workDir, 'shared.json');
      await File(sharedIgnorePath).writeAsString(
        jsonEncode({
          SkillsIgnores.skillsKey: {
            'a-valid': [
              {IgnoreEntry.ruleIdKey: 'invalid-skill-name', IgnoreEntry.fileNameKey: 'SKILL.md'},
            ],
            'c-other': [
              {IgnoreEntry.ruleIdKey: 'invalid-skill-name', IgnoreEntry.fileNameKey: 'SKILL.md'},
            ],
          },
        }),
      );

      final List<String> staleLines = await staleLinesFrom([
        '--ignore-config',
        '-s',
        p.join('solo', 'a-valid'),
        '-s',
        p.join('solo', 'b-broken'),
        '--ignore-file',
        'shared.json',
        '--fast-fail',
      ], expectedExitCode: 1);

      expect(staleLines, [
        reportsStaleIgnore(
          ruleId: 'invalid-skill-name',
          skillName: 'a-valid',
          ignorePath: p.normalize(sharedIgnorePath),
        ),
      ]);
    });

    test(
      '--fast-fail after a missing -d target omits unvalidated entries in later roots',
      () async {
        final String workDir = resolvedTempDir();
        final Directory root2 = await Directory(p.join(workDir, 'root2')).create();
        await createDummySkill(
          root2,
          name: 'c-valid',
          skillContent: '${buildFrontmatter(name: 'c-valid', description: 'A skill.')}Body\n',
        );
        await File(p.join(root2.path, defaultIgnoreFileName)).writeAsString(
          jsonEncode({
            SkillsIgnores.skillsKey: {
              'ghost': [
                {IgnoreEntry.ruleIdKey: 'invalid-skill-name', IgnoreEntry.fileNameKey: 'SKILL.md'},
              ],
            },
          }),
        );

        final List<String> staleLines = await staleLinesFrom([
          '--ignore-config',
          '-d',
          'missing-root',
          '-d',
          'root2',
          '--fast-fail',
        ], expectedExitCode: 1);
        expect(
          staleLines,
          isEmpty,
          reason: 'After a --fast-fail stop, unvalidated skill entries are not reported.',
        );
      },
    );
  });
}

/// Creates a symlink at [link] pointing to [target], returning `false` when
/// this platform cannot create one here.
bool _tryCreateLink(String link, String target) {
  try {
    Link(link).createSync(target);
    return true;
  } on FileSystemException {
    return false;
  }
}

/// Writes an ignore file into [directory] that lists [entries] for [skillName].
Future<void> _writeIgnoreFile(
  Directory directory,
  String skillName,
  List<Map<String, String>> entries,
) => File(p.join(directory.path, defaultIgnoreFileName)).writeAsString(
  jsonEncode({
    SkillsIgnores.skillsKey: {skillName: entries},
  }),
);

/// The subjects of the baseline entries in [skillDir], in file order.
List<Object?> _baselineSubjects(Directory skillDir) {
  final json =
      jsonDecode(File(p.join(skillDir.path, defaultIgnoreFileName)).readAsStringSync())
          as Map<String, dynamic>;
  final skills = json[SkillsIgnores.skillsKey] as Map<String, dynamic>;
  final entries = skills[p.basename(skillDir.path)] as List<dynamic>;
  return [for (final entry in entries) (entry as Map<String, dynamic>)[IgnoreEntry.subjectKey]];
}
