// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';
import 'dart:io';

import 'package:io/io.dart' show ExitCode;
import 'package:path/path.dart' as p;
import 'package:skills_lint/skills_lint.dart';
import 'package:skills_lint/src/config_parser.dart' show configProblemsOf;
import 'package:skills_lint/src/feature/yaml/yaml_limits.dart';
import 'package:skills_lint/src/models/check_type.dart';
import 'package:skills_lint/src/models/config_problem.dart';
import 'package:skills_lint/src/models/rule_parameter_type.dart';
import 'package:skills_lint/src/rule_registry.dart';
import 'package:skills_lint/src/rules/absolute_paths_rule.dart';
import 'package:skills_lint/src/rules/description_length_rule.dart';
import 'package:skills_lint/src/rules/name_format_rule.dart';
import 'package:skills_lint/src/rules/path_does_not_exist_rule.dart';
import 'package:skills_lint/src/rules/prevent_skills_sh_publishing_rule.dart';
import 'package:skills_lint/src/rules/published_skill_name_rule.dart';
import 'package:skills_lint/src/rules/relative_paths_rule.dart';
import 'package:skills_lint/src/rules/skill_naming_rule.dart';
import 'package:skills_lint/src/rules/trailing_whitespace_rule.dart';
import 'package:test/test.dart';
import 'package:test_process/test_process.dart';
import 'package:yaml/yaml.dart';

import 'src/config_problem_test_helpers.dart';
import 'src/raw_config_yaml.dart';
import 'test_utils.dart';

/// Creates a subpackage under [parent] holding one skill and a configuration
/// file that targets the skill directory with a relative path.
///
/// The relative `skills` target only resolves when the configuration file
/// anchors it to its own directory.
Future<Directory> createSubpackage(
  Directory parent, {
  required String skillName,
  required String skillBody,
  Map<String, RuleConfigPatch> targetRules = const <String, RuleConfigPatch>{},
}) async {
  final Directory subpackage = await Directory(p.join(parent.path, 'subpkg')).create();
  await createDummySkill(
    await Directory(p.join(subpackage.path, 'skills')).create(),
    name: skillName,
    skillContent:
        '${buildFrontmatter(name: skillName, description: 'A skill in subpkg')}$skillBody',
  );

  final configuration = Configuration(
    directoryConfigs: <LintTargetConfig>[
      LintTargetConfig(path: 'skills', ruleConfigs: targetRules),
    ],
  );
  await File(
    p.join(subpackage.path, 'skills_lint.yaml'),
  ).writeAsString(configuration.toYamlString());
  return subpackage;
}

/// Asserts that [configuration] survives a serialize and parse cycle unchanged.
///
/// Parsing anchors authored paths to a directory, so identity holds for any
/// configuration that has already been parsed once.
void expectStableSerialization(Configuration configuration) {
  final String serialized = configuration.toYamlString();
  expect(ConfigParser.parse(serialized).toYamlString(), equals(serialized));
}

/// The `rules` section of [configuration] as plain YAML data.
///
/// [RuleConfigPatch] compares by identity, so rule expectations are asserted
/// against the serialized form.
Object? serializedRules(Configuration configuration) {
  final yaml = configuration.toYaml()['skills_lint']! as Map<String, Object?>;
  return yaml['rules'];
}

/// Defines the tests that start the CLI. [main] calls this, and
/// `compiled_test/cli_test.dart` calls it again to run the same tests
/// against the compiled binary.
void defineCliTests() {
  group('Configuration File Integration', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('config_test.');
    });

    tearDown(() async {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('obeys disabled relative paths in config', () async {
      final Directory skillDir = await Directory('${tempDir.path}/test-skill').create();
      await File('${skillDir.path}/SKILL.md').writeAsString('''
---
name: test-skill
description: A test skill
---
[broken](missing.md)''');

      await File('${tempDir.path}/skills_lint.yaml').writeAsString(
        const Configuration(
          ruleConfigs: {
            RelativePathsRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.disabled),
          },
        ).toYamlString(),
      );

      final TestProcess process = await startCli([
        '-s',
        'test-skill',
      ], workingDirectory: tempDir.path);

      final List<String> stdout = await process.stdout.rest.toList();
      expect(stdout.join('\n'), contains('Skill is valid.'));
      await process.shouldExit(0);
    });

    test('obeys warning absolute paths in config', () async {
      final Directory skillDir = await Directory('${tempDir.path}/test-skill').create();
      await File('${skillDir.path}/SKILL.md').writeAsString('''
---
name: test-skill
description: A test skill
---
[absolute](/absolute/path.md)''');

      await File('${tempDir.path}/skills_lint.yaml').writeAsString(
        const Configuration(
          ruleConfigs: {
            AbsolutePathsRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.warning),
          },
        ).toYamlString(),
      );

      final TestProcess process = await startCli([
        '-s',
        'test-skill',
      ], workingDirectory: tempDir.path);

      final List<String> stdout = await process.stdout.rest.toList();
      expect(stdout.join('\n'), contains('Warnings:'));
      await process.shouldExit(0);
    });

    test('obeys path-specific rules with tilde in config', () async {
      final Directory skillDir = await Directory('${tempDir.path}/test-skill').create();
      await File('${skillDir.path}/SKILL.md').writeAsString('''
---
name: test-skill
description: A test skill
---
Line with 1 space 
'''); // Trailing space

      await File('${tempDir.path}/skills_lint.yaml').writeAsString(
        const Configuration(
          directoryConfigs: [
            LintTargetConfig(
              path: '~/test-skill',
              ruleConfigs: {
                TrailingWhitespaceRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.error),
              },
            ),
          ],
        ).toYamlString(),
      );

      final TestProcess process = await startCli(
        ['-s', '~/test-skill'],
        environment: {'HOME': tempDir.path},
        workingDirectory: tempDir.path,
      );

      final List<String> stderr = await process.stderr.rest.toList();
      expect(stderr.join('\n'), contains('has 1 trailing space(s)'));
      await process.shouldExit(1);
    });

    test('CLI flags override path-specific config', () async {
      final Directory skillDir = await Directory('${tempDir.path}/test-skill').create();
      await File('${skillDir.path}/SKILL.md').writeAsString('''
---
name: test-skill
description: A test skill
---
Line with 1 space 
'''); // Trailing space

      await File('${tempDir.path}/skills_lint.yaml').writeAsString(
        const Configuration(
          directoryConfigs: [
            LintTargetConfig(
              path: 'test-skill',
              ruleConfigs: {
                TrailingWhitespaceRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.error),
              },
            ),
          ],
        ).toYamlString(),
      );

      final TestProcess process = await startCli([
        '-s',
        'test-skill',
        '--no-check-trailing-whitespace',
      ], workingDirectory: tempDir.path);

      await process.shouldExit(0);
    });

    test('obeys individual_skills block in config', () async {
      final Directory skillDir = await Directory('${tempDir.path}/test-skill').create();
      await File('${skillDir.path}/SKILL.md').writeAsString('''
---
name: test-skill
description: A test skill
---
Line with 1 space 
'''); // Trailing space

      // Create a second skill not listed in the config to act as a negative test.
      // This ensures the rule is applied strictly to `test-skill` and hasn't accidentally bled globally.
      final Directory otherSkillDir = await Directory('${tempDir.path}/other-skill').create();
      await File('${otherSkillDir.path}/SKILL.md').writeAsString('''
---
name: other-skill
description: Another test skill
---
Line with 1 space 
'''); // Trailing space

      await File('${tempDir.path}/skills_lint.yaml').writeAsString(
        const Configuration(
          individualSkillConfigs: [
            LintTargetConfig(
              path: 'test-skill',
              ruleConfigs: {
                TrailingWhitespaceRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.error),
              },
            ),
          ],
        ).toYamlString(),
      );

      final TestProcess process = await startCli([
        '-s',
        'test-skill',
        '-s',
        'other-skill',
      ], workingDirectory: tempDir.path);

      final List<String> stderr = await process.stderr.rest.toList();
      final String output = stderr.join('\n');
      expect(output, contains('has 1 trailing space(s)'));
      expect(output, isNot(contains('other-skill')));
      await process.shouldExit(1);
    });

    for (final format in ['text', 'json', 'sarif']) {
      for (final ignoreWhitespace in [false, true]) {
        test(
          'validates overlapping targets once ($format, ignore=$ignoreWhitespace)',
          () => _checkOverlappingTargets(tempDir, format, ignoreWhitespace: ignoreWhitespace),
        );
      }
    }

    test('succeeds on non-overlapping individual_skills and directories paths', () async {
      await Directory('${tempDir.path}/dir1').create();
      await File('${tempDir.path}/dir1/SKILL.md').writeAsString('''
---
name: dir1
description: A test skill
---
Body''');

      await Directory('${tempDir.path}/dir2').create();
      await File('${tempDir.path}/dir2/SKILL.md').writeAsString('''
---
name: dir2
description: A test skill
---
Body''');

      await File('${tempDir.path}/skills_lint.yaml').writeAsString(
        const Configuration(
          directoryConfigs: [LintTargetConfig(path: 'dir1')],
          individualSkillConfigs: [LintTargetConfig(path: 'dir2')],
        ).toYamlString(),
      );

      final TestProcess process = await startCli([], workingDirectory: tempDir.path);

      await process.shouldExit(0);
    });

    test('CLI flags override config', () async {
      final Directory skillDir = await Directory('${tempDir.path}/test-skill').create();
      await File('${skillDir.path}/SKILL.md').writeAsString('''
---
name: test-skill
description: A test skill
---
[broken](missing.md)''');

      await File('${tempDir.path}/skills_lint.yaml').writeAsString(
        const Configuration(
          ruleConfigs: {
            RelativePathsRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.disabled),
          },
        ).toYamlString(),
      );

      final TestProcess process = await startCli([
        '-s',
        'test-skill',
        '--check-relative-paths',
      ], workingDirectory: tempDir.path);

      final List<String> stderr = await process.stderr.rest.toList();
      expect(stderr.join('\n'), contains('Skill is invalid:'));
      await process.shouldExit(1);
    });

    test('does not create a missing ignore-file named in config', () async {
      await Directory('${tempDir.path}/test-skill').create();
      await File('${tempDir.path}/test-skill/SKILL.md').writeAsString('''
---
name: test-skill
description: A test skill
---
Body''');

      const ignorePath = 'custom_ignore.json';
      await File('${tempDir.path}/skills_lint.yaml').writeAsString(
        const Configuration(
          directoryConfigs: [LintTargetConfig(path: 'test-skill', ignoreFile: ignorePath)],
        ).toYamlString(),
      );

      final TestProcess process = await startCli([
        '-s',
        'test-skill',
      ], workingDirectory: tempDir.path);

      await process.shouldExit(0);

      expect(File('${tempDir.path}/$ignorePath').existsSync(), isFalse);
    });

    test('ignores config when --ignore-config is passed', () async {
      final Directory skillDir = await Directory('${tempDir.path}/TEST-SKILL').create();
      await File('${skillDir.path}/SKILL.md').writeAsString('''
---
name: TEST-SKILL
description: A test skill
license: MIT
---
Body''');

      await File('${tempDir.path}/skills_lint.yaml').writeAsString(
        const Configuration(
          ruleConfigs: {
            NameFormatRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.disabled),
          },
        ).toYamlString(),
      );

      // 1. Run without --ignore-config. Should pass because config disables the check.
      final TestProcess passProcess = await startCli([
        '-s',
        'TEST-SKILL',
      ], workingDirectory: tempDir.path);
      await passProcess.shouldExit(0);

      // 2. Run with --ignore-config. Should fail because config is ignored and default is used.
      final TestProcess failProcess = await startCli([
        '-s',
        'TEST-SKILL',
        '--ignore-config',
      ], workingDirectory: tempDir.path);
      await failProcess.shouldExit(1);
    });

    test('ignores config when generating baseline with --ignore-config', () async {
      final Directory skillDir = await Directory('${tempDir.path}/TEST-SKILL').create();
      await File('${skillDir.path}/SKILL.md').writeAsString('''
---
name: TEST-SKILL
description: A test skill
license: MIT
---
Body''');

      await File('${tempDir.path}/skills_lint.yaml').writeAsString(
        const Configuration(
          ruleConfigs: {
            NameFormatRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.disabled),
          },
        ).toYamlString(),
      );

      // 1. Generate baseline with --ignore-config. It should ignore config (so the rule is enabled) and find violations to generate baseline for!
      final TestProcess genProcess = await startCli([
        '-s',
        'TEST-SKILL',
        '--generate-baseline',
        '--ignore-config',
      ], workingDirectory: tempDir.path);
      await genProcess.shouldExit(0); // Exits 0 if --generate-baseline passed

      final ignoreFile = File('${skillDir.path}/$defaultIgnoreFileName');
      expect(ignoreFile.existsSync(), isTrue);

      final String content = await ignoreFile.readAsString();
      expect(content, contains(NameFormatRule.ruleName)); // It should generate baseline for it!
    });

    test('fails on invalid top-level key in config by default', () async {
      await Directory('${tempDir.path}/test-skill').create();
      await File('${tempDir.path}/test-skill/SKILL.md').writeAsString('''
---
name: test-skill
description: A test skill
---
Body''');

      await File('${tempDir.path}/skills_lint.yaml').writeAsString(
        rawConfigYaml('''
skills_lint:
  invalid-key: value
''', reason: 'Tests unrecognized top-level key error.'),
      );

      final TestProcess process = await startCli([
        '-s',
        'test-skill',
      ], workingDirectory: tempDir.path);

      final List<String> stderr = await process.stderr.rest.toList();
      expect(
        stderr.join('\n'),
        reportsConfigProblem('unknown key "invalid-key" in "skills_lint".'),
      );
      await process.shouldExit(ExitCode.config.code);
    });

    test('bad path: type emits parsing error and lets later entries through', () async {
      // First entry has path: 123 (not a string). Second entry is well-formed.
      // The bad-type entry should produce a parsingErrors line but must not
      // prevent the second entry from being parsed.
      await Directory('${tempDir.path}/good-skill').create();
      await File('${tempDir.path}/good-skill/SKILL.md').writeAsString('''
---
name: good-skill
description: A valid skill
---
Body''');

      await File('${tempDir.path}/skills_lint.yaml').writeAsString(
        rawConfigYaml('''
skills_lint:
  directories:
    - path: 123
    - path: "good-skill"
''', reason: 'Tests non-string path type error in directory entry.'),
      );

      final TestProcess process = await startCli([], workingDirectory: tempDir.path);

      final List<String> stderr = await process.stderr.rest.toList();
      final String stderrStr = stderr.join('\n');
      expect(
        stderrStr,
        reportsConfigProblem(
          'Directory entry "path" must be a string; got "123" (int). Skipping entry.',
        ),
      );
      // Without the fix, the unchecked cast would throw inside the
      // top-level try/catch and 'good-skill' would never run.
      await process.shouldExit(ExitCode.config.code); // configuration error
    });

    test('fails on invalid directory key in config by default', () async {
      await Directory('${tempDir.path}/test-skill').create();
      await File('${tempDir.path}/test-skill/SKILL.md').writeAsString('''
---
name: test-skill
description: A test skill
---
Body''');

      await File('${tempDir.path}/skills_lint.yaml').writeAsString(
        rawConfigYaml('''
skills_lint:
  directories:
    - path: "test-skill"
      invalid-dir-key: value
''', reason: 'Tests unrecognized key in directory entry.'),
      );

      final TestProcess process = await startCli([
        '-s',
        'test-skill',
      ], workingDirectory: tempDir.path);

      final List<String> stderr = await process.stderr.rest.toList();
      expect(
        stderr.join('\n'),
        reportsConfigProblem('unknown key "invalid-dir-key" in a directory entry.'),
      );
      await process.shouldExit(ExitCode.config.code);
    });

    test('--format=json writes configuration errors to stdout with their location', () async {
      await File('${tempDir.path}/skills_lint.yaml').writeAsString(
        rawConfigYaml('''
skills_lint:
  directories:
    - path: "test-skill"
      invalid-dir-key: value
''', reason: 'Tests JSON output for an unrecognized key in a directory entry.'),
      );

      final TestProcess process = await startCli([
        '--format=json',
        '-s',
        'test-skill',
      ], workingDirectory: tempDir.path);

      final String stdout = (await process.stdout.rest.toList()).join('\n');
      final List<String> stderr = await process.stderr.rest.toList();
      await process.shouldExit(ExitCode.config.code);

      expect(stderr, isEmpty);
      final List<ValidationResult> results = [
        for (final Object? json in jsonDecode(stdout) as List<Object?>)
          ValidationResult.fromJson(json! as Map<String, Object?>),
      ];
      final ValidationError error = results.single.validationErrors.single;
      expect(error.ruleId, 'invalid-configuration');
      expect(error.severity, AnalysisSeverity.error);
      expect(p.basename(error.file), 'skills_lint.yaml');
      expect(error.message, 'unknown key "invalid-dir-key" in a directory entry.');
      expect(error.region?.startLine, 4);
      expect(error.region?.startColumn, 7);
    });

    test(
      '--format=json locates a scalar configuration on line 1 of the absolute config path',
      () async {
        await File('${tempDir.path}/c.yaml').writeAsString('hello\n');

        final TestProcess process = await startCli([
          '--format=json',
          '--config',
          './c.yaml',
        ], workingDirectory: tempDir.path);

        final String stdout = (await process.stdout.rest.toList()).join('\n');
        await process.shouldExit(ExitCode.config.code);

        final ValidationError error = ValidationResult.fromJson(
          (jsonDecode(stdout) as List<Object?>).single! as Map<String, Object?>,
        ).validationErrors.single;
        expect(error.ruleId, 'invalid-configuration');
        expect(p.isAbsolute(error.file), isTrue, reason: error.file);
        expect(p.basename(error.file), 'c.yaml');
        expect(error.region?.startLine, 1);
        expect(error.region?.startColumn, isNull);
      },
    );

    test(
      '--format=json reports a problem without a location against the absolute config path',
      () async {
        // YamlLimits rejects a file over its size limit without a span, so
        // the problem has no location.
        await File('${tempDir.path}/c.yaml').writeAsString('# ${'x' * YamlLimits.maxBytes}\n');

        final TestProcess process = await startCli([
          '--format=json',
          '--config',
          './c.yaml',
        ], workingDirectory: tempDir.path);

        final String stdout = (await process.stdout.rest.toList()).join('\n');
        await process.shouldExit(ExitCode.config.code);

        final ValidationError error = ValidationResult.fromJson(
          (jsonDecode(stdout) as List<Object?>).single! as Map<String, Object?>,
        ).validationErrors.single;
        expect(error.ruleId, 'invalid-configuration');
        expect(p.isAbsolute(error.file), isTrue, reason: error.file);
        expect(p.basename(error.file), 'c.yaml');
        expect(error.region, isNull);
      },
    );

    test('--format=json writes a missing --config file to stdout', () async {
      final TestProcess process = await startCli([
        '--format=json',
        '--config',
        'missing.yaml',
      ], workingDirectory: tempDir.path);

      final String stdout = (await process.stdout.rest.toList()).join('\n');
      final List<String> stderr = await process.stderr.rest.toList();
      await process.shouldExit(ExitCode.config.code);

      expect(stderr, isEmpty);
      final ValidationError error = ValidationResult.fromJson(
        (jsonDecode(stdout) as List<Object?>).single! as Map<String, Object?>,
      ).validationErrors.single;
      expect(error.ruleId, 'invalid-configuration');
      expect(error.file, endsWith('missing.yaml'));
      expect(error.region, isNull);
    });

    test(
      'fails with exit 78 on malformed rules, directories, and target entries without falling back to default discovery',
      () async {
        // Place a valid skill in a default discovery directory so a silent
        // fallback would validate it and exit 0 instead of failing with 78.
        await createDummySkill(
          await Directory(p.join(tempDir.path, '.agents', 'skills')).create(recursive: true),
          name: 'demo-skill',
          skillContent: '${buildFrontmatter(name: 'demo-skill', description: 'A demo skill')}Body',
        );
        await File(p.join(tempDir.path, 'skills_lint.yaml')).writeAsString(
          rawConfigYaml(
            '''
skills_lint:
  rules:
  directories:
    path: .agents/skills
  individual_skills:
    - .agents/skills/demo-skill
    - rules:
        check-relative-paths: error
''',
            reason:
                'Tests empty rules, map directories, and non-map or pathless target entries in the CLI.',
          ),
        );

        final TestProcess process = await startCli([], workingDirectory: tempDir.path);
        final String stdout = (await process.stdout.rest.toList()).join('\n');
        final String stderr = (await process.stderr.rest.toList()).join('\n');
        await process.shouldExit(ExitCode.config.code);

        expect(stdout, isEmpty, reason: 'Malformed config must not fall back to default scan.');
        expect(
          configProblemsIn(
            stderr,
          ).map((ReportedConfigProblem p) => (level: p.level, file: p.file, line: p.line)),
          [
            for (final int line in [2, 4, 6, 7])
              (level: ConfigProblemLevel.error, file: 'skills_lint.yaml', line: line),
          ],
          reason: stderr,
        );
        expect(stderr, contains('"rules" must be a map of rule names to settings; got null.'));
        expect(stderr, contains('Prefix each entry with "- ".'));
        expect(stderr, contains('- .agents/skills/demo-skill'));
        expect(stderr, contains('missing required "path" key'));
      },
    );

    test(
      'skips malformed target entries and validates valid siblings under --allow-misconfigured-keys',
      () async {
        await createDummySkill(
          await Directory(p.join(tempDir.path, 'skills')).create(),
          name: 'good-skill',
          skillContent: '${buildFrontmatter(name: 'good-skill', description: 'A valid skill')}Body',
        );
        await File(p.join(tempDir.path, 'skills_lint.yaml')).writeAsString(
          rawConfigYaml('''
skills_lint:
  directories:
    - not-a-map
    - rules:
        check-relative-paths: error
    - path: "skills"
''', reason: 'Tests skipping malformed target entries while keeping valid siblings.'),
        );

        final TestProcess process = await startCli([
          '--allow-misconfigured-keys',
        ], workingDirectory: tempDir.path);
        final String stdout = (await process.stdout.rest.toList()).join('\n');
        final String stderr = (await process.stderr.rest.toList()).join('\n');
        await process.shouldExit(0);

        expect(stdout, contains('Validating skill: good-skill'));
        expect(
          configProblemsIn(stderr).map((ReportedConfigProblem p) => (level: p.level, line: p.line)),
          [
            (level: ConfigProblemLevel.warning, line: 3),
            (level: ConfigProblemLevel.warning, line: 4),
          ],
          reason: stderr,
        );
      },
    );

    test('fails on unrecognized parameter key in YAML rule definition by default', () async {
      await Directory('${tempDir.path}/test-skill').create();
      await File('${tempDir.path}/test-skill/SKILL.md').writeAsString('''
---
name: test-skill
description: A test skill
---
Body''');

      await File('${tempDir.path}/skills_lint.yaml').writeAsString(
        Configuration(
          ruleConfigs: {
            PathDoesNotExistRule.ruleName: RuleConfigPatch(
              severity: AnalysisSeverity.error,
              parameters: CustomRuleParameters(const {'invalid-parameter-key': 'value'}),
            ),
          },
        ).toYamlString(),
      );

      final TestProcess process = await startCli([
        '-s',
        'test-skill',
      ], workingDirectory: tempDir.path);

      final List<String> stderr = await process.stderr.rest.toList();
      expect(
        stderr.join('\n'),
        reportsConfigProblem(
          'unknown parameter "invalid-parameter-key" for "path-does-not-exist".',
        ),
      );
      await process.shouldExit(ExitCode.config.code);
    });

    test('fails on invalid parameter value type in YAML rule definition by default', () async {
      await Directory('${tempDir.path}/test-skill').create();
      await File('${tempDir.path}/test-skill/SKILL.md').writeAsString('''
---
name: test-skill
description: A test skill
---
Body''');

      await File('${tempDir.path}/skills_lint.yaml').writeAsString(
        Configuration(
          ruleConfigs: {
            PathDoesNotExistRule.ruleName: RuleConfigPatch(
              severity: AnalysisSeverity.error,
              parameters: CustomRuleParameters(const {'exclude': 123}),
            ),
          },
        ).toYamlString(),
      );

      final TestProcess process = await startCli([
        '-s',
        'test-skill',
      ], workingDirectory: tempDir.path);

      final List<String> stderr = await process.stderr.rest.toList();
      expect(
        stderr.join('\n'),
        reportsConfigProblem(
          'Invalid value/type for parameter "exclude" in rule "path-does-not-exist". Expected RegExp (valid regular expression string), got "123".',
        ),
      );
      await process.shouldExit(ExitCode.config.code);
    });

    test(
      'succeeds with warning on invalid key and prints deprecation when --allow-misconfigured-keys passed',
      () async {
        await Directory('${tempDir.path}/test-skill').create();
        await File('${tempDir.path}/test-skill/SKILL.md').writeAsString('''
---
name: test-skill
description: A test skill
---
Body''');

        await File('${tempDir.path}/skills_lint.yaml').writeAsString(
          rawConfigYaml('''
skills_lint:
  invalid-key: value
''', reason: 'Tests unrecognized top-level key error.'),
        );

        final TestProcess process = await startCli([
          '-s',
          'test-skill',
          '--allow-misconfigured-keys',
        ], workingDirectory: tempDir.path);

        final List<String> stderr = await process.stderr.rest.toList();
        final String output = stderr.join('\n');
        expect(
          output,
          reportsConfigProblem(
            'unknown key "invalid-key" in "skills_lint".',
            level: ConfigProblemLevel.warning,
          ),
        );
        expect(output, contains('DEPRECATION WARNING: --allow-misconfigured-keys is deprecated'));
        await process.shouldExit(0);
      },
    );

    test(
      'falls back to default with warning on invalid parameter values when --allow-misconfigured-keys passed',
      () async {
        await Directory(p.join(tempDir.path, 'test-skill')).create();
        await File(p.join(tempDir.path, 'test-skill', 'SKILL.md')).writeAsString('''
---
name: test-skill
description: A test skill
---
Body''');

        await File(p.join(tempDir.path, 'skills_lint.yaml')).writeAsString(
          Configuration(
            ruleConfigs: {
              DescriptionLengthRule.ruleName: RuleConfigPatch(
                severity: AnalysisSeverity.error,
                parameters: CustomRuleParameters(const {
                  DescriptionLengthRule.maxLengthParameter: 0,
                }),
              ),
              PathDoesNotExistRule.ruleName: RuleConfigPatch(
                severity: AnalysisSeverity.error,
                parameters: CustomRuleParameters(const {
                  PathDoesNotExistRule.excludeParameter: '[',
                }),
              ),
            },
          ).toYamlString(),
        );

        final TestProcess process = await startCli([
          '-s',
          'test-skill',
          '--allow-misconfigured-keys',
        ], workingDirectory: tempDir.path);

        final String stderrOutput = (await process.stderr.rest.toList()).join('\n');
        expect(
          stderrOutput,
          reportsConfigProblem(
            'Invalid value for parameter "max-length" in rule "description-too-long". '
            'Expected a positive integer, got "0".',
            level: ConfigProblemLevel.warning,
          ),
        );
        expect(
          stderrOutput,
          reportsConfigProblem(
            'Invalid value/type for parameter "exclude" in rule "path-does-not-exist". '
            'Expected RegExp (valid regular expression string), got "[".',
            level: ConfigProblemLevel.warning,
          ),
        );
        expect(stderrOutput, isNot(contains('Unhandled exception')));
        await process.shouldExit(0);
      },
    );

    test(
      'keeps valid sibling parameters when dropping an invalid parameter under --allow-misconfigured-keys',
      () async {
        await Directory(p.join(tempDir.path, 'test-skill')).create();
        await File(p.join(tempDir.path, 'test-skill', 'SKILL.md')).writeAsString('''
---
name: test-skill
description: A test skill
---
Body''');

        await File(p.join(tempDir.path, 'skills_lint.yaml')).writeAsString(
          Configuration(
            ruleConfigs: {
              SkillNamingRule.ruleName: RuleConfigPatch(
                severity: AnalysisSeverity.error,
                parameters: CustomRuleParameters(const {
                  SkillNamingRule.maxLengthParameter: 0,
                  SkillNamingRule.prefixParameter: 'req',
                }),
              ),
            },
          ).toYamlString(),
        );

        final TestProcess process = await startCli([
          '-s',
          'test-skill',
          '--allow-misconfigured-keys',
        ], workingDirectory: tempDir.path);

        final String stderrOutput = (await process.stderr.rest.toList()).join('\n');
        expect(
          stderrOutput,
          reportsConfigProblem(
            'Invalid value for parameter "max-length" in rule "skill-naming". '
            'Expected a positive integer, got "0".',
            level: ConfigProblemLevel.warning,
          ),
        );
        expect(stderrOutput, isNot(contains('Unhandled exception')));
        expect(stderrOutput, contains('must be "req" or start with "req-"'));
        await process.shouldExit(1);
      },
    );

    test('exits with usage error for invalid regular expression CLI flag', () async {
      await Directory(p.join(tempDir.path, 'test-skill')).create();
      await File(p.join(tempDir.path, 'test-skill', 'SKILL.md')).writeAsString('''
---
name: test-skill
description: A test skill
---
Body''');

      final TestProcess process = await startCli([
        '-s',
        'test-skill',
        '--${PathDoesNotExistRule.ruleName}-${PathDoesNotExistRule.excludeParameter}=[',
      ], workingDirectory: tempDir.path);

      final String stderrOutput = (await process.stderr.rest.toList()).join('\n');
      expect(stderrOutput, contains('Expected RegExp (valid regular expression string)'));
      expect(stderrOutput, isNot(contains('Unhandled exception')));
      await process.shouldExit(ExitCode.usage.code);
    });

    test('obeys custom configuration file path via --config', () async {
      final Directory skillDir = await Directory('${tempDir.path}/test-skill').create();
      await File('${skillDir.path}/SKILL.md').writeAsString('''
---
name: test-skill
description: A test skill
---
[broken](missing.md)''');

      await File('${tempDir.path}/custom_config.yaml').writeAsString(
        const Configuration(
          ruleConfigs: {
            RelativePathsRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.disabled),
          },
        ).toYamlString(),
      );

      final TestProcess process = await startCli([
        '-s',
        'test-skill',
        '--config',
        'custom_config.yaml',
      ], workingDirectory: tempDir.path);

      final List<String> stdout = await process.stdout.rest.toList();
      expect(stdout.join('\n'), contains('Skill is valid.'));
      await process.shouldExit(0);
    });

    test(
      'exits with the configuration error code and prints a message if --config points to a missing file',
      () async {
        await Directory('${tempDir.path}/test-skill').create();
        await File('${tempDir.path}/test-skill/SKILL.md').writeAsString('''
---
name: test-skill
description: A test skill
---
Body''');

        final TestProcess process = await startCli([
          '-s',
          'test-skill',
          '--config',
          'non_existent_config.yaml',
        ], workingDirectory: tempDir.path);

        final List<String> stderr = await process.stderr.rest.toList();
        expect(stderr.join('\n'), startsWith('Error: Configuration file not found ('));
        expect(stderr.join('\n'), contains('non_existent_config.yaml'));
        await process.shouldExit(ExitCode.config.code);
      },
    );

    test('ignores config when both --config and --ignore-config are passed', () async {
      final Directory skillDir = await Directory('${tempDir.path}/TEST-SKILL').create();
      await File('${skillDir.path}/SKILL.md').writeAsString('''
---
name: TEST-SKILL
description: A test skill
license: MIT
---
Body''');

      await File('${tempDir.path}/custom_config.yaml').writeAsString(
        const Configuration(
          ruleConfigs: {
            NameFormatRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.disabled),
          },
        ).toYamlString(),
      );

      final TestProcess process = await startCli([
        '-s',
        'TEST-SKILL',
        '--config',
        'custom_config.yaml',
        '--ignore-config',
      ], workingDirectory: tempDir.path);

      await process.shouldExit(1);
    });

    test('fails on invalid individual_skills key in config by default', () async {
      await Directory('${tempDir.path}/test-skill').create();
      await File('${tempDir.path}/test-skill/SKILL.md').writeAsString('''
---
name: test-skill
description: A test skill
---
Body''');

      await File('${tempDir.path}/skills_lint.yaml').writeAsString(
        rawConfigYaml('''
skills_lint:
  individual_skills:
    - path: "test-skill"
      invalid-ind-key: value
''', reason: 'Tests unrecognized key in individual skill entry.'),
      );

      final TestProcess process = await startCli([
        '-s',
        'test-skill',
      ], workingDirectory: tempDir.path);

      final List<String> stderr = await process.stderr.rest.toList();
      expect(
        stderr.join('\n'),
        reportsConfigProblem('unknown key "invalid-ind-key" in an individual skill entry.'),
      );
      await process.shouldExit(ExitCode.config.code);
    });

    test(
      'processes both configured directories and individual skills when no arguments are passed',
      () async {
        // 1. Create a directory target with a nested skill
        await Directory('${tempDir.path}/dir-target/dir-skill').create(recursive: true);
        await File('${tempDir.path}/dir-target/dir-skill/SKILL.md').writeAsString('''
---
name: dir-skill
description: A directory skill
---
Body''');

        // 2. Create an individual skill target
        await Directory('${tempDir.path}/ind-skill').create();
        await File('${tempDir.path}/ind-skill/SKILL.md').writeAsString('''
---
name: ind-skill
description: An individual skill
---
Body''');

        await File('${tempDir.path}/skills_lint.yaml').writeAsString(
          const Configuration(
            directoryConfigs: [LintTargetConfig(path: 'dir-target')],
            individualSkillConfigs: [LintTargetConfig(path: 'ind-skill')],
          ).toYamlString(),
        );

        // Run with NO arguments (no -s or -d)
        final TestProcess process = await startCli([], workingDirectory: tempDir.path);

        final List<String> stdout = await process.stdout.rest.toList();
        final String output = stdout.join('\n');

        // Should validate both exactly once
        expect('Validating skill: dir-skill'.allMatches(output).length, 1);
        expect('Validating skill: ind-skill'.allMatches(output).length, 1);
        await process.shouldExit(0);
      },
    );

    test('CLI targets override configured individual_skills', () async {
      final Directory cliSkillDir = await Directory('${tempDir.path}/cli-skill').create();
      await File('${cliSkillDir.path}/SKILL.md').writeAsString('''
---
name: cli-skill
description: A test skill passed via CLI
---
Body''');

      final Directory configSkillDir = await Directory('${tempDir.path}/config-skill').create();
      await File('${configSkillDir.path}/SKILL.md').writeAsString('''
---
name: config-skill
description: A test skill in config
---
Body''');

      await File('${tempDir.path}/skills_lint.yaml').writeAsString(
        const Configuration(
          individualSkillConfigs: [LintTargetConfig(path: 'config-skill')],
        ).toYamlString(),
      );

      final TestProcess process = await startCli([
        '-s',
        'cli-skill',
      ], workingDirectory: tempDir.path);

      final List<String> stdout = await process.stdout.rest.toList();
      final String output = stdout.join('\n');

      // The CLI target should be validated
      expect(output, contains('Validating skill: cli-skill'));
      // The config target should NOT be validated because the CLI target overrides it
      expect(output, isNot(contains('Validating skill: config-skill')));

      await process.shouldExit(0);
    });

    test('later config entries override earlier ones for overlapping paths', () async {
      await Directory('${tempDir.path}/dir1').create();
      await Directory('${tempDir.path}/dir1/test-skill').create();
      // Add trailing whitespace to trigger a lint rule
      await File(
        '${tempDir.path}/dir1/test-skill/SKILL.md',
      ).writeAsString('---\nname: test-skill\ndescription: A test skill\n---\nBody \n');

      await File('${tempDir.path}/skills_lint.yaml').writeAsString(
        const Configuration(
          directoryConfigs: [
            LintTargetConfig(
              path: 'dir1',
              ruleConfigs: {
                TrailingWhitespaceRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.error),
              },
            ),
          ],
          individualSkillConfigs: [
            LintTargetConfig(
              path: 'dir1/test-skill',
              ruleConfigs: {
                TrailingWhitespaceRule.ruleName: RuleConfigPatch(
                  severity: AnalysisSeverity.warning,
                ),
              },
            ),
          ],
        ).toYamlString(),
      );

      final TestProcess process = await startCli(['-d', 'dir1'], workingDirectory: tempDir.path);

      final List<String> stdout = await process.stdout.rest.toList();
      final String output = stdout.join('\n');

      // Should show a warning, not an error. Exit code 0 for warnings.
      expect(output, contains('Warnings:'));
      expect(output, contains('Line 5 has 1 trailing space(s)'));
      await process.shouldExit(0);
    });

    test('obeys map-based rule parameters configuration', () async {
      await Directory('${tempDir.path}/skills-root').create();
      await Directory('${tempDir.path}/skills-root/definition-of-done-workspace').create();
      final Directory validSkill = await Directory(
        '${tempDir.path}/skills-root/valid-skill',
      ).create();
      await File(
        '${validSkill.path}/SKILL.md',
      ).writeAsString('---\nname: valid-skill\ndescription: Valid\n---\nBody');

      await File('${tempDir.path}/skills_lint.yaml').writeAsString(
        Configuration(
          directoryConfigs: [
            LintTargetConfig(
              path: 'skills-root',
              ruleConfigs: {
                PathDoesNotExistRule.ruleName: RuleConfigPatch(
                  severity: AnalysisSeverity.error,
                  parameters: CustomRuleParameters(const {'exclude': '.*-workspace'}),
                ),
              },
            ),
          ],
        ).toYamlString(),
      );

      final TestProcess process = await startCli([
        '-d',
        'skills-root',
      ], workingDirectory: tempDir.path);

      await process.shouldExit(0);
    });

    test('preserves global rule parameters when target overrides only severity', () async {
      await Directory('${tempDir.path}/skills-root').create();
      await Directory('${tempDir.path}/skills-root/definition-of-done-workspace').create();
      final Directory validSkill = await Directory(
        '${tempDir.path}/skills-root/valid-skill',
      ).create();
      await File(
        '${validSkill.path}/SKILL.md',
      ).writeAsString('---\nname: valid-skill\ndescription: Valid\n---\nBody');

      await File('${tempDir.path}/skills_lint.yaml').writeAsString(
        Configuration(
          ruleConfigs: {
            PathDoesNotExistRule.ruleName: RuleConfigPatch(
              severity: AnalysisSeverity.warning,
              parameters: CustomRuleParameters(const {'exclude': '.*-workspace'}),
            ),
          },
          directoryConfigs: const [
            LintTargetConfig(
              path: 'skills-root',
              ruleConfigs: {
                PathDoesNotExistRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.error),
              },
            ),
          ],
        ).toYamlString(),
      );

      final TestProcess process = await startCli([
        '-d',
        'skills-root',
      ], workingDirectory: tempDir.path);

      // Exits with 0 because definition-of-done-workspace is still excluded (inherited global parameters)
      await process.shouldExit(0);
    });

    test(
      'clears inherited rule parameters when target overrides key with tilde (~) null value',
      () async {
        await Directory('${tempDir.path}/skills-root').create();
        await Directory('${tempDir.path}/skills-root/definition-of-done-workspace').create();
        final Directory validSkill = await Directory(
          '${tempDir.path}/skills-root/valid-skill',
        ).create();
        await File(
          '${validSkill.path}/SKILL.md',
        ).writeAsString('---\nname: valid-skill\ndescription: Valid\n---\nBody');

        await File('${tempDir.path}/skills_lint.yaml').writeAsString(
          rawConfigYaml('''
skills_lint:
  rules:
    path-does-not-exist:
      severity: error
      exclude: ".*-workspace"
  directories:
    - path: "skills-root"
      rules:
        path-does-not-exist:
          exclude: ~
''', reason: 'Tests YAML tilde (~) nullification syntax.'),
        );

        final TestProcess process = await startCli([
          '-d',
          'skills-root',
        ], workingDirectory: tempDir.path);

        // Exits with 1 because exclude was nullified by ~, so definition-of-done-workspace is evaluated
        // and fails due to missing SKILL.md.
        await process.shouldExit(1);
      },
    );

    test('yields RuleParameterType schema validation error for nested collections', () async {
      await Directory('${tempDir.path}/test-skill').create();
      await File('${tempDir.path}/test-skill/SKILL.md').writeAsString('''
---
name: test-skill
description: A test skill
---
Body''');

      await File('${tempDir.path}/skills_lint.yaml').writeAsString(
        Configuration(
          ruleConfigs: {
            PathDoesNotExistRule.ruleName: RuleConfigPatch(
              severity: AnalysisSeverity.error,
              parameters: CustomRuleParameters(const {
                'exclude': ['.*-workspace'],
              }),
            ),
          },
        ).toYamlString(),
      );

      final TestProcess process = await startCli([
        '-s',
        'test-skill',
      ], workingDirectory: tempDir.path);

      final List<String> stderr = await process.stderr.rest.toList();
      expect(
        stderr.join('\n'),
        reportsConfigProblem(
          'Invalid value/type for parameter "exclude" in rule "path-does-not-exist". Expected RegExp (valid regular expression string), got "[.*-workspace]".',
        ),
      );
      await process.shouldExit(ExitCode.config.code);
    });

    test(
      'yields RuleParameterType schema validation error for malformed regular expression',
      () async {
        await Directory('${tempDir.path}/test-skill').create();
        await File('${tempDir.path}/test-skill/SKILL.md').writeAsString('''
---
name: test-skill
description: A test skill
---
Body''');

        await File('${tempDir.path}/skills_lint.yaml').writeAsString(
          Configuration(
            ruleConfigs: {
              PathDoesNotExistRule.ruleName: RuleConfigPatch(
                severity: AnalysisSeverity.error,
                parameters: CustomRuleParameters(const {'exclude': '[a-z'}),
              ),
            },
          ).toYamlString(),
        );

        final TestProcess process = await startCli([
          '-s',
          'test-skill',
        ], workingDirectory: tempDir.path);

        final List<String> stderr = await process.stderr.rest.toList();
        expect(
          stderr.join('\n'),
          reportsConfigProblem(
            'Invalid value/type for parameter "exclude" in rule "path-does-not-exist". Expected RegExp (valid regular expression string), got "[a-z".',
          ),
        );
        expect(stderr.join('\n'), contains('Expected RegExp (valid regular expression string)'));
        await process.shouldExit(ExitCode.config.code);
      },
    );

    test('resolves a subdirectory config target against the config file', () async {
      final Directory subpackage = await createSubpackage(
        tempDir,
        skillName: 'my-skill',
        skillBody: 'Line with 1 space \n',
        targetRules: const <String, RuleConfigPatch>{
          TrailingWhitespaceRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.error),
        },
      );

      final TestProcess process = await startCli([
        '--config',
        p.join(p.basename(subpackage.path), 'skills_lint.yaml'),
        '-d',
        p.join(p.basename(subpackage.path), 'skills'),
      ], workingDirectory: tempDir.path);

      final List<String> stderr = await process.stderr.rest.toList();
      expect(stderr.join('\n'), contains('has 1 trailing space(s)'));
      await process.shouldExit(1);
    });

    test('validates subdirectory config targets without CLI target flags', () async {
      final Directory subpackage = await createSubpackage(
        tempDir,
        skillName: 'valid-skill',
        skillBody: 'Valid content\n',
      );

      final TestProcess process = await startCli([
        '--config',
        p.join(p.basename(subpackage.path), 'skills_lint.yaml'),
      ], workingDirectory: tempDir.path);

      final List<String> stdout = await process.stdout.rest.toList();
      expect(stdout.join('\n'), contains('Validating skill: valid-skill'));
      await process.shouldExit(0);
    });
  });
}

void main() {
  defineCliTests();

  group('Configuration YAML Round-trip Serialization', () {
    test('round-trips empty configuration', () {
      const config = Configuration();
      final String yamlString = config.toYamlString();

      expect(yamlString, contains('skills_lint:'));
      final Configuration parsed = ConfigParser.parse(yamlString);

      expect(parsed.toYamlString(), equals(config.toYamlString()));
    });

    test('round-trips global rules with scalar severities', () {
      const config = Configuration(
        ruleConfigs: {
          RelativePathsRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.error),
          AbsolutePathsRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.warning),
          TrailingWhitespaceRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.disabled),
        },
      );

      final String yamlString = config.toYamlString();
      final Configuration parsed = ConfigParser.parse(yamlString);

      expect(
        parsed.ruleConfigs[AbsolutePathsRule.ruleName]?.severity,
        equals(AnalysisSeverity.warning),
      );
      expect(
        parsed.ruleConfigs[TrailingWhitespaceRule.ruleName]?.severity,
        equals(AnalysisSeverity.disabled),
      );
      expect(parsed.toYamlString(), equals(config.toYamlString()));
    });

    test('parses rule configuration regardless of severity key position in YAML map', () {
      final Configuration parsed = ConfigParser.parse(
        rawConfigYaml('''
skills_lint:
  rules:
    path-does-not-exist:
      exclude: ".*-workspace"
      severity: warning
''', reason: 'Tests key ordering with parameter before severity.'),
      );

      final RuleConfigPatch? patch = parsed.ruleConfigs[PathDoesNotExistRule.ruleName];
      expect(patch, isNotNull);
      expect(patch!.severity, equals(AnalysisSeverity.warning));
      expect(patch.parameters?['exclude'], equals('.*-workspace'));
    });

    test('round-trips global rules with custom parameters', () {
      final config = Configuration(
        ruleConfigs: {
          PathDoesNotExistRule.ruleName: RuleConfigPatch(
            severity: AnalysisSeverity.error,
            parameters: CustomRuleParameters(const {'exclude': '.*-workspace'}),
          ),
          PublishedSkillNameRule.ruleName: RuleConfigPatch(
            parameters: CustomRuleParameters(const {'package_name': 'my_package'}),
          ),
        },
      );

      final String yamlString = config.toYamlString();
      final Configuration parsed = ConfigParser.parse(yamlString);

      expect(parsed.toYamlString(), equals(config.toYamlString()));
    });

    test('round-trips directory target configurations', () {
      final config = Configuration(
        directoryConfigs: [
          const LintTargetConfig(
            path: 'skills',
            ruleConfigs: {
              TrailingWhitespaceRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.error),
              PublishedSkillNameRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.warning),
            },
            ignoreFile: 'skills/.skillsignore',
          ),
          LintTargetConfig(
            path: '../../.agents/skills',
            ruleConfigs: {
              PathDoesNotExistRule.ruleName: RuleConfigPatch(
                severity: AnalysisSeverity.error,
                parameters: CustomRuleParameters(const {'exclude': '.*-workspace'}),
              ),
            },
          ),
        ],
      );

      final String yamlString = config.toYamlString();
      final Configuration parsed = ConfigParser.parse(yamlString);

      final LintTargetConfig dir1 = parsed.directoryConfigs[0];
      expect(
        dir1.ruleConfigs[TrailingWhitespaceRule.ruleName]?.severity,
        equals(AnalysisSeverity.error),
      );

      final LintTargetConfig dir2 = parsed.directoryConfigs[1];
      expect(
        dir2.ruleConfigs[PathDoesNotExistRule.ruleName]?.parameters?['exclude'],
        equals('.*-workspace'),
      );

      // Parsing anchors the authored paths, so serialization is stable from
      // the parsed configuration onward.
      expect(dir1.path, equals(p.normalize(p.absolute('skills'))));
      expect(dir2.path, equals(p.normalize(p.absolute('../../.agents/skills'))));
      expectStableSerialization(parsed);
    });

    test('round-trips individual skill target configurations', () {
      const config = Configuration(
        individualSkillConfigs: [
          LintTargetConfig(
            path: '.agents/skills/add-dart-lint-validation-rule',
            ruleConfigs: {
              PreventSkillsShPublishingRule.ruleName: RuleConfigPatch(
                severity: AnalysisSeverity.error,
              ),
            },
            ignoreFile: 'custom_ignore.json',
          ),
          LintTargetConfig(
            path: '~/my-custom-skill',
            ruleConfigs: {
              RelativePathsRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.disabled),
            },
          ),
        ],
      );

      final String yamlString = config.toYamlString();
      final Configuration parsed = ConfigParser.parse(yamlString);

      final LintTargetConfig skill1 = parsed.individualSkillConfigs[0];
      expect(
        skill1.ruleConfigs[PreventSkillsShPublishingRule.ruleName]?.severity,
        equals(AnalysisSeverity.error),
      );

      final LintTargetConfig skill2 = parsed.individualSkillConfigs[1];
      expect(
        skill2.ruleConfigs[RelativePathsRule.ruleName]?.severity,
        equals(AnalysisSeverity.disabled),
      );

      expect(
        skill1.path,
        equals(p.normalize(p.absolute('.agents/skills/add-dart-lint-validation-rule'))),
      );
      expect(p.isAbsolute(skill2.path), isTrue, reason: 'tilde paths expand to the home directory');
      expectStableSerialization(parsed);
    });

    test('round-trips full composite configuration with all sections', () {
      final config = Configuration(
        ruleConfigs: const {
          RelativePathsRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.error),
          AbsolutePathsRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.error),
        },
        directoryConfigs: [
          LintTargetConfig(
            path: '../../.agents/skills',
            ruleConfigs: {
              TrailingWhitespaceRule.ruleName: const RuleConfigPatch(
                severity: AnalysisSeverity.error,
              ),
              PathDoesNotExistRule.ruleName: RuleConfigPatch(
                severity: AnalysisSeverity.error,
                parameters: CustomRuleParameters(const {'exclude': '.*-workspace'}),
              ),
            },
            ignoreFile: '../../.agents/skills/ignore.json',
          ),
          const LintTargetConfig(
            path: 'skills',
            ruleConfigs: {
              TrailingWhitespaceRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.error),
              PublishedSkillNameRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.error),
            },
          ),
        ],
        individualSkillConfigs: const [
          LintTargetConfig(
            path: '../../.agents/skills/add-dart-lint-validation-rule',
            ruleConfigs: {
              PreventSkillsShPublishingRule.ruleName: RuleConfigPatch(
                severity: AnalysisSeverity.error,
              ),
            },
          ),
        ],
      );

      final String yamlString = config.toYamlString();
      final Configuration parsed = ConfigParser.parse(yamlString);

      expect(serializedRules(parsed), equals(serializedRules(config)));
      expectStableSerialization(parsed);
    });

    test('rewriting a loaded configuration preserves the authored paths', () async {
      await withTempDir((Directory tempDir) async {
        final Directory packageDir = await Directory(
          p.join(tempDir.path, 'packages', 'thing'),
        ).create(recursive: true);
        const authored = Configuration(
          directoryConfigs: [
            LintTargetConfig(
              path: 'skills',
              ruleConfigs: {
                TrailingWhitespaceRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.error),
              },
              ignoreFile: 'skills/ignores.json',
            ),
            // A subpackage configuration reaching up at a shared skills
            // directory and a shared ignore file.
            LintTargetConfig(path: '../../.agents/skills', ignoreFile: '../../shared/ignores.json'),
          ],
          individualSkillConfigs: [LintTargetConfig(path: 'skills/one-skill')],
        );
        final String originalText = authored.toYamlString();
        final configFile = File(p.join(packageDir.path, 'skills_lint.yaml'));
        await configFile.writeAsString(originalText);

        final Configuration loaded = await ConfigParser.loadConfig(path: configFile.path);

        // Each target carries the text it was declared with, so a tool that
        // reads a configuration, edits it, and writes it back needs no argument
        // to keep the file portable.
        expect(loaded.toYamlString(), equals(originalText));
      });
    });

    test('a directly constructed target serializes its paths as held', () {
      const authored = Configuration(
        directoryConfigs: [LintTargetConfig(path: 'skills', ignoreFile: '../shared/ignores.json')],
      );

      expect(authored.toYamlString(), contains('path: skills'));
      expect(authored.toYamlString(), contains('ignore_file: "../shared/ignores.json"'));
    });

    test('a target serialized on its own emits the text it was declared with', () {
      final Configuration parsed = ConfigParser.parse(
        const Configuration(
          directoryConfigs: [LintTargetConfig(path: '../sibling/skills')],
        ).toYamlString(),
        baseDirectory: p.normalize(p.absolute('project')),
      );

      expect(
        parsed.directoryConfigs.single.toYamlString().trim(),
        equals('path: "../sibling/skills"'),
      );
    });
  });

  group('Configuration & LintTargetConfig Model Methods', () {
    test('Configuration methods produce valid maps and strings', () {
      const config = Configuration(
        ruleConfigs: {
          RelativePathsRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.error),
        },
        directoryConfigs: [
          LintTargetConfig(
            path: 'skills',
            ruleConfigs: {
              TrailingWhitespaceRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.warning),
            },
          ),
        ],
      );

      final Map<String, Object?> yamlMap = config.toYaml();
      expect(yamlMap.containsKey('skills_lint'), isTrue);

      final String yamlStr = config.toYamlString();
      final Object? loaded = loadYaml(yamlStr);
      expect(loaded, isA<YamlMap>());
      final Configuration parsedConfig = ConfigParser.parse(yamlStr);
      expect(serializedRules(parsedConfig), equals(serializedRules(config)));
      expect(parsedConfig.directoryConfigs.single.path, equals(p.normalize(p.absolute('skills'))));
    });

    test('LintTargetConfig methods serialize correctly', () {
      const target = LintTargetConfig(
        path: 'skills/my_skill',
        ruleConfigs: {
          PublishedSkillNameRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.error),
        },
        ignoreFile: 'ignore.json',
      );

      final Map<String, Object?> map = target.toYaml();
      expect(map['path'], equals('skills/my_skill'));
      expect(map['ignore_file'], equals('ignore.json'));
      expect(map['rules'], equals({PublishedSkillNameRule.ruleName: 'error'}));

      final String yamlStr = target.toYamlString();
      final Object? loaded = loadYaml(yamlStr);
      expect(loaded, isA<YamlMap>());
      final loadedMap = loaded! as YamlMap;
      expect(loadedMap['path'], equals('skills/my_skill'));
      expect(loadedMap['ignore_file'], equals('ignore.json'));
      expect(loadedMap['rules'], equals({PublishedSkillNameRule.ruleName: 'error'}));
    });

    test('serialized YAML string parses to equivalent configuration AST', () {
      final config = Configuration(
        ruleConfigs: {
          RelativePathsRule.ruleName: const RuleConfigPatch(severity: AnalysisSeverity.error),
          PathDoesNotExistRule.ruleName: RuleConfigPatch(
            severity: AnalysisSeverity.warning,
            parameters: CustomRuleParameters(const {'exclude': '.*-workspace', 'limit': 100}),
          ),
        },
        directoryConfigs: const [
          LintTargetConfig(
            path: 'skills',
            ignoreFile: 'custom_ignore.json',
            ruleConfigs: {
              TrailingWhitespaceRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.error),
            },
          ),
        ],
      );

      final String yamlString = config.toYamlString();
      final Object? rawYaml = loadYaml(yamlString);
      expect(rawYaml, isA<YamlMap>());

      final Configuration parsed = ConfigParser.parse(yamlString);
      expect(serializedRules(parsed), equals(serializedRules(config)));
      expect(parsed.directoryConfigs.single.path, equals(p.normalize(p.absolute('skills'))));
      expect(
        parsed.directoryConfigs.single.ignoreFile,
        equals(p.normalize(p.absolute('custom_ignore.json'))),
      );
      expectStableSerialization(parsed);
    });

    test('round-trips rule configurations with rich parameter types', () {
      final CheckType check = mockCheckType(
        name: 'custom-rule',
        parameterSchema: const {
          'count': RuleParameterType.integer,
          'enabled': RuleParameterType.boolean,
          'pattern': RuleParameterType.regExp,
        },
      );
      RuleRegistry.allChecks.add(check);
      addTearDown(() => RuleRegistry.allChecks.remove(check));

      final config = Configuration(
        ruleConfigs: {
          'custom-rule': RuleConfigPatch(
            severity: AnalysisSeverity.error,
            parameters: CustomRuleParameters(const {
              'count': 42,
              'enabled': true,
              'tags': ['a', 'b', 'c'],
              'pattern': '.*-workspace',
              'numbers': [1, 2, 3],
              'nested': {'k1': 'v1', 'k2': 10},
            }),
          ),
        },
      );

      final String yamlString = config.toYamlString();
      final Configuration parsed = ConfigParser.parse(yamlString);

      // No RuleParameterType describes a list or a nested map, so the parser
      // reports those three parameters but still keeps their values.
      expect(parsed.parsingErrors, [
        'Global rules: unknown parameter "tags" for "custom-rule".',
        'Global rules: unknown parameter "numbers" for "custom-rule".',
        'Global rules: unknown parameter "nested" for "custom-rule".',
      ]);
      expect(parsed.toYamlString(), equals(config.toYamlString()));
    });
  });

  group('ConfigParser parsing error locations', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('config_error_location.');
    });

    tearDown(() async {
      await tempDir.delete(recursive: true);
    });

    /// Writes [yaml] to a configuration file and loads it.
    Future<Configuration> load(String yaml) async {
      final configFile = File(p.join(tempDir.path, 'skills_lint.yaml'));
      await configFile.writeAsString(yaml);
      return ConfigParser.loadConfig(path: configFile.path);
    }

    /// The region of [problem], which must have one.
    SourceRegion locationOf(ConfigProblem problem) {
      expect(problem.region, isNotNull, reason: 'No location for: ${problem.text}');
      return problem.region!;
    }

    /// Reads the location of [problem] back from disk and returns the text
    /// from that line and column to the end of the line, so a test can check
    /// that the location points at the offending YAML.
    String textAt(ConfigProblem problem) {
      final SourceRegion region = locationOf(problem);
      final int? column = region.startColumn;
      expect(column, isNotNull, reason: 'No column for: ${problem.text}');
      final List<String> lines = File(problem.file!).readAsLinesSync();
      return lines[region.startLine - 1].substring(column! - 1);
    }

    test('point each top-level error at its line in the file', () async {
      final Configuration config = await load(
        rawConfigYaml('''
skills_lint:
  unknown_key: value
  rules:
    check-relative-paths: eror
    nope-rule: error
    description-too-long:
      unknown_param: 1
''', reason: 'Tests error locations for invalid keys, severities, rules, and parameters.'),
      );

      expect(configProblemsOf(config).map(textAt), [
        startsWith('unknown_key'),
        startsWith('eror'),
        startsWith('nope-rule'),
        startsWith('unknown_param'),
      ], reason: config.parsingErrors.join('\n'));
    });

    test('report a scalar top level on line 1 without a column', () async {
      final Configuration config = await load(
        rawConfigYaml('just text\n', reason: 'Tests a configuration that is not a YAML map.'),
      );

      final ConfigProblem problem = configProblemsOf(config).single;
      expect(p.basename(problem.file!), 'skills_lint.yaml');
      expect(locationOf(problem).startLine, 1);
      expect(
        problem.region?.startColumn,
        isNull,
        reason: 'The problem is about the whole document.',
      );
      expect(problem.span, isNull);
    });

    test('point each parameter error at its own key, not the rule', () async {
      final Configuration config = await load(
        rawConfigYaml('''
skills_lint:
  rules:
    description-too-long:
      severity: error
      first_bad: 1
      second_bad: 2
''', reason: 'Tests error locations for multiple unknown rule parameters.'),
      );

      expect(configProblemsOf(config).map(textAt), [
        startsWith('first_bad'),
        startsWith('second_bad'),
      ], reason: config.parsingErrors.join('\n'));
    });

    test('point each directory entry error at its line in the file', () async {
      final Configuration config = await load(
        rawConfigYaml('''
skills_lint:
  directories:
    - path: skills
      extra: true
      ignore_file: 7
      rules:
        valid-yaml-metadat: error
    - path: other
      rules: not-a-map
      write_allow: [ok, 8]
    - path: 5
''', reason: 'Tests error locations for invalid directory entry keys and types.'),
      );

      expect(configProblemsOf(config).map(textAt), [
        startsWith('extra'),
        startsWith('7'),
        startsWith('valid-yaml-metadat'),
        startsWith('not-a-map'),
        startsWith('8]'),
        startsWith('5'),
      ], reason: config.parsingErrors.join('\n'));
    });

    test('point each individual skill entry error at its line in the file', () async {
      final Configuration config = await load(
        rawConfigYaml('''
skills_lint:
  individual_skills:
    - path: one/skill
      rules:
        check-trailing-whitespace: loud
    - {path: two/skill, oops: 1}
''', reason: 'Tests error locations for invalid individual skill entries.'),
      );

      expect(configProblemsOf(config).map(textAt), [
        startsWith('loud'),
        startsWith('oops'),
      ], reason: config.parsingErrors.join('\n'));
    });

    test('list errors in line order, not in the order of config sections', () async {
      final Configuration config = await load(
        rawConfigYaml('''
skills_lint:
  directorys: []
  directories:
    - path: skills
      ignorefile: x.json
  rules:
    check-relative-path: error
    description-too-long: loud
''', reason: 'Tests line-order sorting of invalid keys across config sections.'),
      );

      // ConfigParser validates top-level keys, rules, and directories in
      // separate passes, yet parsingErrors must come back in source line order.
      expect(configProblemsOf(config).map(textAt), [
        startsWith('directorys'),
        startsWith('ignorefile'),
        startsWith('check-relative-path'),
        startsWith('loud'),
      ], reason: config.parsingErrors.join('\n'));
      final List<int> lines = [
        for (final ConfigProblem problem in configProblemsOf(config)) locationOf(problem).startLine,
      ];
      for (var i = 1; i < lines.length; i++) {
        expect(lines[i], greaterThan(lines[i - 1]), reason: config.parsingErrors.join('\n'));
      }
    });

    test('keep errors on one line in the order they were found', () async {
      final Configuration config = await load(
        rawConfigYaml('''
skills_lint:
  directories:
    - {path: skills, zeta: 1, alpha: 2}
''', reason: 'Tests ordering of multiple unknown keys on the same flow-map line.'),
      );

      expect({
        for (final ConfigProblem problem in configProblemsOf(config)) locationOf(problem).startLine,
      }, hasLength(1));
      expect(config.parsingErrors, [contains('"zeta"'), contains('"alpha"')]);
    });

    test('point a non-map skills_lint value at its line in the file', () async {
      final Configuration config = await load(
        rawConfigYaml(
          '# comment\nskills_lint: [a]\n',
          reason: 'Tests error location when skills_lint is a list instead of a map.',
        ),
      );

      expect(textAt(configProblemsOf(config).single), startsWith('[a]'));
    });

    test(
      'point malformed top-level rules, directories, and individual_skills sections at their values',
      () async {
        final cases = <({String yaml, int line, Matcher text, Matcher message})>[
          (
            yaml: rawConfigYaml(
              'skills_lint:\n  rules: []\n',
              reason: 'Tests list value for top-level rules.',
            ),
            line: 2,
            text: startsWith('[]'),
            message: allOf(contains('"rules"'), contains('a list')),
          ),
          (
            yaml: rawConfigYaml(
              'skills_lint:\n  rules: error\n',
              reason: 'Tests scalar string value for top-level rules.',
            ),
            line: 2,
            text: startsWith('error'),
            message: allOf(contains('"rules"'), contains('a string')),
          ),
          (
            yaml: rawConfigYaml(
              'skills_lint:\n  rules:\n',
              reason: 'Tests empty/null value for top-level rules.',
            ),
            line: 2,
            text: startsWith(':'),
            message: allOf(contains('"rules"'), contains('null')),
          ),
          (
            yaml: rawConfigYaml(
              'skills_lint:\n  directories: skills\n',
              reason: 'Tests scalar string value for top-level directories.',
            ),
            line: 2,
            text: startsWith('skills'),
            message: allOf(
              contains('"directories"'),
              contains('a string'),
              contains('Use "- path: <path>" entries.'),
            ),
          ),
          (
            yaml: rawConfigYaml(
              'skills_lint:\n  directories:\n    path: skills\n',
              reason: 'Tests map value for top-level directories when leading dash is omitted.',
            ),
            line: 3,
            text: startsWith('path: skills'),
            message: allOf(
              contains('"directories"'),
              contains('a map'),
              contains('Prefix each entry with "- ".'),
            ),
          ),
          (
            yaml: rawConfigYaml(
              'skills_lint:\n  directories:\n',
              reason: 'Tests empty/null value for top-level directories.',
            ),
            line: 2,
            text: startsWith(':'),
            message: allOf(
              contains('"directories"'),
              contains('null'),
              contains('Use "- path: <path>" entries.'),
            ),
          ),
          (
            yaml: rawConfigYaml(
              'skills_lint:\n  individual_skills: 42\n',
              reason: 'Tests numeric value for top-level individual_skills.',
            ),
            line: 2,
            text: startsWith('42'),
            message: allOf(contains('"individual_skills"'), contains('a number')),
          ),
          (
            yaml: rawConfigYaml(
              'skills_lint:\n  individual_skills: true\n',
              reason: 'Tests boolean value for top-level individual_skills.',
            ),
            line: 2,
            text: startsWith('true'),
            message: allOf(contains('"individual_skills"'), contains('a boolean')),
          ),
          (
            yaml: rawConfigYaml(
              'skills_lint:\n  individual_skills: {path: my-skill}\n',
              reason: 'Tests flow map value for top-level individual_skills.',
            ),
            line: 2,
            text: startsWith('{path: my-skill}'),
            message: allOf(
              contains('"individual_skills"'),
              contains('a map'),
              contains('Prefix each entry with "- ".'),
            ),
          ),
          (
            yaml: rawConfigYaml(
              'skills_lint:\n  individual_skills:\n',
              reason: 'Tests empty/null value for top-level individual_skills.',
            ),
            line: 2,
            text: startsWith(':'),
            message: allOf(
              contains('"individual_skills"'),
              contains('null'),
              contains('Use "- path: <path>" entries.'),
            ),
          ),
        ];

        for (final testCase in cases) {
          final Configuration config = await load(testCase.yaml);
          final List<ConfigProblem> problems = configProblemsOf(config);
          expect(problems, hasLength(1), reason: 'Input:\n${testCase.yaml}');
          expect(
            locationOf(problems.single).startLine,
            testCase.line,
            reason: 'Input:\n${testCase.yaml}',
          );
          expect(textAt(problems.single), testCase.text, reason: 'Input:\n${testCase.yaml}');
          expect(problems.single.message, testCase.message, reason: 'Input:\n${testCase.yaml}');
        }
      },
    );

    test(
      'point non-map and pathless target entries at each entry and keep valid siblings',
      () async {
        final Configuration config = await load(
          rawConfigYaml('''
skills_lint:
  directories:
    - skills
    -
    - [a, b]
    - rules:
        check-relative-paths: error
    - {}
    - path: valid/dir
  individual_skills:
    - my-skill
    - rules:
        check-trailing-whitespace: warning
    - path: valid/skill
''', reason: 'Tests non-map and path-less entries in directories and individual_skills.'),
        );

        final List<ConfigProblem> problems = configProblemsOf(config);
        expect(problems.map((ConfigProblem p) => locationOf(p).startLine), [
          3,
          4,
          5,
          6,
          8,
          11,
          12,
        ], reason: config.parsingErrors.join('\n'));
        expect(problems.map(textAt), [
          startsWith('skills'),
          startsWith('-'),
          startsWith('[a, b]'),
          startsWith('rules:'),
          startsWith('{}'),
          startsWith('my-skill'),
          startsWith('rules:'),
        ], reason: config.parsingErrors.join('\n'));
        expect(problems.map((ConfigProblem p) => p.message), [
          allOf(startsWith('Directory entry'), contains('a string')),
          allOf(startsWith('Directory entry'), contains('null')),
          allOf(startsWith('Directory entry'), contains('a list')),
          allOf(startsWith('Directory entry'), contains('missing required "path" key')),
          allOf(startsWith('Directory entry'), contains('missing required "path" key')),
          allOf(startsWith('Individual skill entry'), contains('a string')),
          allOf(startsWith('Individual skill entry'), contains('missing required "path" key')),
        ]);
        expect(config.directoryConfigs.single.path, p.join(tempDir.path, 'valid', 'dir'));
        expect(config.individualSkillConfigs.single.path, p.join(tempDir.path, 'valid', 'skill'));
      },
    );

    test('accept empty rules map and empty target lists without errors', () async {
      final Configuration config = await load(
        rawConfigYaml('''
skills_lint:
  rules: {}
  directories: []
  individual_skills: []
''', reason: 'Tests that explicit empty map/list collections are valid.'),
      );

      expect(config.parsingErrors, isEmpty);
      expect(config.ruleConfigs, isEmpty);
      expect(config.directoryConfigs, isEmpty);
      expect(config.individualSkillConfigs, isEmpty);
    });

    test('point a YAML syntax error at its line and column', () async {
      final Configuration config = await load(
        rawConfigYaml(
          'skills_lint:\n  rules: [\n',
          reason: 'Tests error location for unclosed YAML syntax.',
        ),
      );

      expect(config.parsingErrors.single, contains('invalid YAML'));
      expect(locationOf(configProblemsOf(config).single).startLine, greaterThan(1));
    });

    test('suggest the closest name for a mistyped key, parameter or severity', () async {
      final Configuration config = await load(
        rawConfigYaml('''
skills_lint:
  directorys: []
  directories:
    - path: skills
      ignorefile: x.json
  rules:
    check-absolute-paths: eror
    path-does-not-exist:
      exclud: x
''', reason: 'Tests typo suggestions for mistyped keys, parameters, and severities.'),
      );

      expect(config.parsingErrors, [
        endsWith('Did you mean "directories"?'),
        endsWith('Did you mean "ignore_file"?'),
        endsWith('Did you mean "error"?'),
        endsWith('Did you mean "exclude"?'),
      ]);
    });

    test('list the allowed severities when none is close', () async {
      final Configuration config = await load(
        rawConfigYaml(
          'skills_lint:\n  rules:\n    check-absolute-paths: loud\n',
          reason: 'Tests allowed-severities hint for an unrecognized severity.',
        ),
      );

      expect(config.parsingErrors.single, endsWith('Expected one of: disabled, warning, error.'));
    });

    test('show the file relative to a working directory that contains it', () async {
      final Configuration config = await IOOverrides.runZoned(
        () => load(
          rawConfigYaml(
            'skills_lint:\n  unknown_key: value\n',
            reason: 'Tests relative file path formatting in config error locations.',
          ),
        ),
        getCurrentDirectory: () => tempDir,
      );

      expect(config.parsingErrors.single, startsWith('skills_lint.yaml:2: '));
    });

    test('leave errors from content without a file unprefixed', () {
      final Configuration config = ConfigParser.parse(
        rawConfigYaml(
          'skills_lint:\n  unknown_key: value\n',
          reason: 'Tests unprefixed error message when parsing in-memory config YAML.',
        ),
        configSource: ConfigSource.directory(Directory.systemTemp.path),
      );

      expect(config.parsingErrors, ['unknown key "unknown_key" in "skills_lint".']);
    });
  });

  group('ConfigParser.parse Error Handling', () {
    test('records parsing errors on malformed YAML syntax', () {
      final Configuration config = ConfigParser.parse(': invalid: [');
      expect(config.parsingErrors, isNotEmpty);
      expect(config.parsingErrors.first, contains('Failed to parse content'));
    });

    test('records error on unrecognized top-level key', () {
      final Configuration config = ConfigParser.parse(
        rawConfigYaml('''
skills_lint:
  unknown_key: value
''', reason: 'Tests unrecognized top-level key error.'),
      );
      expect(config.parsingErrors, isNotEmpty);
      expect(config.parsingErrors.first, contains('unknown key "unknown_key"'));
    });

    test('records parsing error on unknown rule severity', () {
      final Configuration config = ConfigParser.parse(
        rawConfigYaml('''
skills_lint:
  rules:
    check-relative-paths: eror
''', reason: 'Tests invalid rule severity string error.'),
      );
      expect(config.parsingErrors, isNotEmpty);
      expect(
        config.parsingErrors.first,
        contains('invalid severity "eror" for "check-relative-paths". Did you mean "error"?'),
      );
    });

    test('reports each kind of typo in the top-level rules and leaves it out', () {
      final Configuration config = ConfigParser.parse(
        const Configuration(
          ruleConfigs: {
            'check-relative-path': RuleConfigPatch(severity: AnalysisSeverity.error),
            'check_absolute_paths': RuleConfigPatch(severity: AnalysisSeverity.error),
            'valid-ymal-metadata': RuleConfigPatch(severity: AnalysisSeverity.error),
            'invalid-skil-name': RuleConfigPatch(severity: AnalysisSeverity.error),
            'zzz': RuleConfigPatch(severity: AnalysisSeverity.error),
            'description-too-long': RuleConfigPatch(severity: AnalysisSeverity.warning),
          },
        ).toYamlString(),
      );

      expect(config.parsingErrors, [
        // A dropped character.
        reportsUnknownRule('check-relative-path', suggestions: ['check-relative-paths']),
        // Underscores instead of hyphens.
        reportsUnknownRule('check_absolute_paths', suggestions: ['check-absolute-paths']),
        // Two letters swapped.
        reportsUnknownRule('valid-ymal-metadata', suggestions: ['valid-yaml-metadata']),
        // A dropped letter in the middle.
        reportsUnknownRule('invalid-skil-name', suggestions: ['invalid-skill-name']),
        // Nothing close: may be a rule from a newer skills_lint.
        reportsUnknownRule('zzz'),
      ]);
      expect(config.ruleConfigs.keys, ['description-too-long']);
    });

    test('reports typos in target entries', () {
      final Configuration config = ConfigParser.parse(
        rawConfigYaml('''
skills_lint:
  directories:
    - path: .agents/skills
      rules:
        valid-yaml-metadat: error
    - {path: a, rules: {nope-rule: error}}
  individual_skills:
    - path: one/skill
      rules:
        check-trailing-whitespace-: error
''', reason: 'Tests flow-style and block-style target entries with typos.'),
      );

      expect(config.parsingErrors, [
        reportsUnknownRule(
          'valid-yaml-metadat',
          section: '".agents/skills"',
          suggestions: ['valid-yaml-metadata'],
        ),
        reportsUnknownRule('nope-rule', section: '"a"'),
        reportsUnknownRule(
          'check-trailing-whitespace-',
          section: '"one/skill"',
          suggestions: ['check-trailing-whitespace'],
        ),
      ]);
    });

    test('accepts skill-file-inaccessible and rejects unrecognized parameters on it', () {
      final Configuration valid = ConfigParser.parse(
        const Configuration(
          ruleConfigs: {
            'skill-file-inaccessible': RuleConfigPatch(severity: AnalysisSeverity.warning),
          },
        ).toYamlString(),
      );
      expect(valid.parsingErrors, isEmpty);
      expect(valid.ruleConfigs.keys, ['skill-file-inaccessible']);

      final Configuration withParam = ConfigParser.parse(
        Configuration(
          ruleConfigs: {
            'skill-file-inaccessible': RuleConfigPatch(
              severity: AnalysisSeverity.warning,
              parameters: CustomRuleParameters(const {'bogus-param': 123}),
            ),
          },
        ).toYamlString(),
      );
      expect(withParam.parsingErrors, [
        'Global rules: unknown parameter "bogus-param" for "skill-file-inaccessible".',
      ]);
    });

    test('reports a custom rule name, because configuration does not affect custom rules', () {
      final rule = QuietRule();
      final Configuration config = ConfigParser.parse(
        Configuration(
          ruleConfigs: {rule.name: const RuleConfigPatch(severity: AnalysisSeverity.error)},
        ).toYamlString(),
      );

      expect(config.parsingErrors.single, contains('unknown rule "${rule.name}"'));
    });

    test('explains a plain YAML merge key, and treats a quoted one as a name', () {
      final Configuration config = ConfigParser.parse(
        rawConfigYaml('''
skills_lint:
  rules:
    base: &base
      severity: error
    <<: *base
  directories:
    - path: a
      rules:
        "<<": error
''', reason: 'Tests YAML merge key (<<) and anchor syntax.'),
      );

      expect(config.parsingErrors, [
        reportsUnknownRule('base'),
        allOf(
          contains('YAML merge keys ("<<") are not supported'),
          isNot(contains('Did you mean')),
        ),
        reportsUnknownRule('<<', section: '"a"'),
      ]);
    });

    test('records parsing error on non-map top-level YAML', () {
      final Configuration config = ConfigParser.parse('"scalar string"');
      expect(config.parsingErrors, isNotEmpty);
      expect(config.parsingErrors.first, contains('Top-level configuration must be a YAML map'));
    });

    test('records parsing error on non-map skills_lint block', () {
      final Configuration config = ConfigParser.parse(
        rawConfigYaml('''
skills_lint: "not a map"
''', reason: 'Tests non-map skills_lint: block error.'),
      );
      expect(config.parsingErrors, isNotEmpty);
      expect(config.parsingErrors.first, contains('Expected "skills_lint" to be a YAML map'));
    });

    test('records self-contained unprefixed errors for malformed sections without a backing file', () {
      final Configuration config = ConfigParser.parse(
        rawConfigYaml(
          '''
skills_lint:
  rules: []
  directories: skills
  individual_skills:
    - my-skill
    - {}
''',
          reason:
              'Tests fileless parsing errors for malformed rules, directories, and target entries.',
        ),
      );

      final List<ConfigProblem> problems = configProblemsOf(config);
      expect(problems.map((ConfigProblem p) => p.file), everyElement(isNull));
      expect(problems.map((ConfigProblem p) => p.region), everyElement(isNull));
      expect(config.parsingErrors, [
        '"rules" must be a map of rule names to settings; got a list.',
        '"directories" must be a list of entries; got a string. Use "- path: <path>" entries.',
        'Individual skill entry must be a map with a "path" key; got a string. Write "- path: <path>".',
        'Individual skill entry is missing required "path" key. Add "path: <path>".',
      ]);
    });

    test('returns empty configuration on content without skills_lint map', () {
      final Configuration config = ConfigParser.parse('other_tool: 123');
      expect(config.directoryConfigs, isEmpty);
      expect(config.individualSkillConfigs, isEmpty);
      expect(config.ruleConfigs, isEmpty);
      expect(config.parsingErrors, isEmpty);
    });

    test('returns empty configuration on empty or whitespace string without error', () {
      final Configuration emptyConfig = ConfigParser.parse('');
      expect(emptyConfig.directoryConfigs, isEmpty);
      expect(emptyConfig.individualSkillConfigs, isEmpty);
      expect(emptyConfig.ruleConfigs, isEmpty);
      expect(emptyConfig.parsingErrors, isEmpty);

      final Configuration whitespaceConfig = ConfigParser.parse('   \n  \n');
      expect(whitespaceConfig.directoryConfigs, isEmpty);
      expect(whitespaceConfig.individualSkillConfigs, isEmpty);
      expect(whitespaceConfig.ruleConfigs, isEmpty);
      expect(whitespaceConfig.parsingErrors, isEmpty);
    });
  });
}

Future<void> _checkOverlappingTargets(
  Directory tempDir,
  String format, {
  required bool ignoreWhitespace,
}) async {
  final Directory root = await Directory(p.join(tempDir.path, 'skills')).create();
  await createDummySkill(
    root,
    name: 'my-skill',
    skillContent: '${buildFrontmatter(name: 'my-skill')}[missing](missing.md) \n',
  );
  if (ignoreWhitespace) {
    await File(p.join(tempDir.path, 'ignores.json')).writeAsString(
      jsonEncode({
        'skills': {
          'my-skill': [
            {'rule_id': TrailingWhitespaceRule.ruleName, 'file_name': 'SKILL.md'},
          ],
        },
      }),
    );
  }
  await File(p.join(tempDir.path, 'skills_lint.yaml')).writeAsString(
    Configuration(
      directoryConfigs: const [
        LintTargetConfig(
          path: 'skills',
          ruleConfigs: {
            RelativePathsRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.error),
            TrailingWhitespaceRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.error),
          },
        ),
      ],
      individualSkillConfigs: [
        LintTargetConfig(
          path: p.join('skills', 'my-skill'),
          ignoreFile: ignoreWhitespace ? 'ignores.json' : null,
          ruleConfigs: const {
            TrailingWhitespaceRule.ruleName: RuleConfigPatch(severity: AnalysisSeverity.warning),
          },
        ),
      ],
    ).toYamlString(),
  );

  final TestProcess process = await startCli(['--format=$format'], workingDirectory: tempDir.path);
  final String output = (await process.stdout.rest.toList()).join('\n');
  final String errorsOutput = (await process.stderr.rest.toList()).join('\n');
  await process.shouldExit(1);

  if (format == 'text') {
    expect(
      'Linked file does not exist: missing.md'.allMatches(errorsOutput),
      hasLength(1),
      reason: errorsOutput,
    );
    expect('--- Validating skill: my-skill ---'.allMatches(output), hasLength(1), reason: output);
    expect(
      'has 1 trailing space(s)'.allMatches(output),
      hasLength(ignoreWhitespace ? 0 : 1),
      reason: output,
    );
    if (!ignoreWhitespace) {
      expect(output, contains('Warnings:'));
    }
  } else if (format == 'json') {
    final List<Map<String, Object?>> results = (jsonDecode(output) as List<Object?>)
        .cast<Map<String, Object?>>();
    expect(results, hasLength(1), reason: output);
    final result = ValidationResult.fromJson(results.single);
    final List<ValidationError> errors = result.validationErrors
        .where((error) => !error.isIgnored)
        .toList();
    expect(
      errors.map((error) => error.ruleId),
      unorderedEquals([
        RelativePathsRule.ruleName,
        if (!ignoreWhitespace) TrailingWhitespaceRule.ruleName,
      ]),
      reason: output,
    );
    if (!ignoreWhitespace) {
      expect(
        errors.singleWhere((error) => error.ruleId == TrailingWhitespaceRule.ruleName).severity,
        AnalysisSeverity.warning,
      );
    }
  } else {
    final document = jsonDecode(output) as Map<String, Object?>;
    final run = (document['runs']! as List<Object?>).single! as Map<String, Object?>;
    final List<Map<String, Object?>> results = (run['results']! as List<Object?>)
        .cast<Map<String, Object?>>()
        .where((result) => result['suppressions'] == null)
        .toList();
    expect(
      results.map((result) => result['ruleId']),
      unorderedEquals([
        RelativePathsRule.ruleName,
        if (!ignoreWhitespace) TrailingWhitespaceRule.ruleName,
      ]),
      reason: output,
    );
    if (!ignoreWhitespace) {
      expect(
        results.singleWhere(
          (result) => result['ruleId'] == TrailingWhitespaceRule.ruleName,
        )['level'],
        'warning',
      );
    }
  }
}
