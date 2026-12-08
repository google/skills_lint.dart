// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:args/args.dart';
import 'package:io/io.dart' show ExitCode;
import 'package:path/path.dart' as p;
import 'package:skills_lint/src/config_parser.dart';
import 'package:skills_lint/src/entry_point.dart';
import 'package:skills_lint/src/models/analysis_severity.dart';
import 'package:skills_lint/src/models/check_type.dart';
import 'package:skills_lint/src/models/custom_rule_parameters.dart';
import 'package:skills_lint/src/models/parameter_constraint.dart';
import 'package:skills_lint/src/models/rule_config.dart';
import 'package:skills_lint/src/models/skill_context.dart';
import 'package:skills_lint/src/models/skill_rule.dart';
import 'package:skills_lint/src/models/validation_error.dart';
import 'package:skills_lint/src/rule_registry.dart';
import 'package:skills_lint/src/rules/description_length_rule.dart';
import 'package:skills_lint/src/rules/path_does_not_exist_rule.dart';
import 'package:test/test.dart';
import 'package:test_process/test_process.dart';
import 'package:yaml/yaml.dart';

import 'test_utils.dart';

const _specUrl = 'https://agentskills.io/specification#description-field';
const String _param = DescriptionLengthRule.maxLengthParameter;
const String _flag = '--description-too-long-$_param';

SkillContext _contextWithDescription(String description) {
  final content = '${buildFrontmatter(name: 'skill-name', description: description)}Body\n';
  final RegExpMatch? match = SkillContext.skillStartRegex.firstMatch(content);
  return SkillContext(
    directory: Directory('skill-name'),
    rawContent: content,
    parsedYaml: loadYaml(match!.group(1)!) as YamlMap?,
  );
}

Future<List<ValidationError>> _validate(DescriptionLengthRule rule, int length) {
  return rule.validate(_contextWithDescription('a' * length));
}

void main() {
  test('parameter key is max-length because the CLI flag already carries the rule name', () {
    expect(_param, 'max-length');
    expect(_flag, '--description-too-long-max-length');
  });

  group('DescriptionLengthRule limit', () {
    test('defaults to the 1024 character specification limit', () async {
      final rule = DescriptionLengthRule();

      expect(rule.maxLength, DescriptionLengthRule.maxDescriptionLength);
      expect(DescriptionLengthRule.maxDescriptionLength, 1024);
      expect(await _validate(rule, 1024), isEmpty);
      expect(await _validate(rule, 1025), hasLength(1));
    });

    test('a description of exactly maxLength passes and maxLength + 1 fails', () async {
      final rule = DescriptionLengthRule(maxLength: 500);

      expect(await _validate(rule, 500), isEmpty);
      expect(await _validate(rule, 501), hasLength(1));
    });
  });

  group('diagnostic when the limit equals the specification maximum', () {
    test('uses the specification wording and link', () async {
      final ValidationError error = (await _validate(DescriptionLengthRule(), 1120)).single;

      expect(
        error.message,
        startsWith('Description field is 1120 characters; maximum is 1024. Cutoff: ...'),
      );
      expect(error.message, endsWith('(see $_specUrl)'));
      expect(error.message, isNot(contains('configured')));
      expect(
        error.markdownMessage,
        startsWith(
          '**Frontmatter `description` exceeds maximum allowed length.**\n\n'
          '**1120** characters (**96** characters over the **1024** limit).\n\n'
          '**Cutoff excerpt:**\n> ...',
        ),
      );
      expect(error.markdownMessage, endsWith('*(See [Agent Skills Specification]($_specUrl))*'));
      expect(error.markdownMessage, isNot(contains('configured')));
    });
  });

  group('diagnostic when the limit is below the specification maximum', () {
    test('reports the configured maximum without the spec link', () async {
      final ValidationError error = (await _validate(
        DescriptionLengthRule(maxLength: 500),
        620,
      )).single;

      expect(
        error.message,
        startsWith('Description field is 620 characters; configured maximum is 500. Cutoff: ...'),
      );
      expect(error.message, endsWith('...'));
      expect(error.message, isNot(contains('agentskills.io')));
      expect(
        error.markdownMessage,
        startsWith(
          '**Frontmatter `description` exceeds configured maximum length.**\n\n'
          '**620** characters (**120** characters over the configured **500** limit).\n\n'
          '**Cutoff excerpt:**\n> ...',
        ),
      );
      expect(error.markdownMessage, isNot(contains('agentskills.io')));
    });

    test('1023 is the highest limit that omits the spec link', () async {
      final ValidationError error = (await _validate(
        DescriptionLengthRule(maxLength: 1023),
        1024,
      )).single;

      expect(error.message, contains('configured maximum is 1023.'));
      expect(error.message, isNot(contains('agentskills.io')));
    });
  });

  group('diagnostic when the limit is above the specification maximum', () {
    test('reports the configured maximum, the spec maximum, and the spec link', () async {
      final ValidationError error = (await _validate(
        DescriptionLengthRule(maxLength: 2000),
        2100,
      )).single;

      expect(
        error.message,
        startsWith(
          'Description field is 2100 characters; configured maximum is 2000 '
          '(specification maximum is 1024). Cutoff: ...',
        ),
      );
      expect(error.message, endsWith('(see $_specUrl)'));
      expect(
        error.markdownMessage,
        startsWith(
          '**Frontmatter `description` exceeds configured maximum length.**\n\n'
          '**2100** characters (**100** characters over the configured **2000** limit; '
          'the specification maximum is **1024**).\n\n'
          '**Cutoff excerpt:**\n> ...',
        ),
      );
      expect(error.markdownMessage, endsWith('*(See [Agent Skills Specification]($_specUrl))*'));
    });

    test('1025 is the lowest limit that names the spec maximum', () async {
      final ValidationError error = (await _validate(
        DescriptionLengthRule(maxLength: 1025),
        1026,
      )).single;

      expect(
        error.message,
        contains('configured maximum is 1025 (specification maximum is 1024).'),
      );
    });
  });

  group('$_param constraint', () {
    const ParameterConstraint constraint = DescriptionLengthRule.maxLengthConstraint;

    test('accepts integers of at least 1', () {
      expect(constraint.accepts(1), isTrue);
      expect(constraint.accepts(2000), isTrue);
    });

    test('rejects zero, negative numbers, and non-integers', () {
      for (final Object value in [0, -1, 1.5, '1']) {
        expect(constraint.accepts(value), isFalse, reason: '$value');
      }
    });

    test('is registered for description-too-long', () {
      final CheckType check = RuleRegistry.allChecks.singleWhere(
        (CheckType c) => c.name == DescriptionLengthRule.ruleName,
      );
      expect(check.parameterConstraints[_param], same(constraint));
    });
  });

  group('RuleRegistry.createRule for description-too-long', () {
    test('uses the specification maximum when the parameter is not configured', () {
      final SkillRule? rule = RuleRegistry.createRule(
        DescriptionLengthRule.ruleName,
        AnalysisSeverity.error,
      );

      expect(rule, isA<DescriptionLengthRule>().having((r) => r.maxLength, 'maxLength', 1024));
    });

    test('passes the configured limit to the rule', () {
      final SkillRule? rule = RuleRegistry.createRule(
        DescriptionLengthRule.ruleName,
        AnalysisSeverity.warning,
        CustomRuleParameters(const {_param: 500}),
      );

      expect(
        rule,
        isA<DescriptionLengthRule>()
            .having((r) => r.maxLength, 'maxLength', 500)
            .having((r) => r.severity, 'severity', AnalysisSeverity.warning),
      );
    });

    for (final Object invalid in ['500', 0, -5]) {
      test('rejects $invalid supplied through the Dart API', () {
        expect(
          () => RuleRegistry.createRule(
            DescriptionLengthRule.ruleName,
            AnalysisSeverity.error,
            CustomRuleParameters({_param: invalid}),
          ),
          throwsA(isA<ArgumentError>().having((e) => e.message, 'message', contains(_param))),
        );
      });
    }
  });

  group('parameters without a constraint validate their type across API and CLI', () {
    test('rejects a badly typed exclude through the Dart API with ArgumentError', () {
      expect(
        () => RuleRegistry.createRule(
          PathDoesNotExistRule.ruleName,
          AnalysisSeverity.error,
          CustomRuleParameters(const {PathDoesNotExistRule.excludeParameter: 5}),
        ),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            allOf(
              contains('"${PathDoesNotExistRule.excludeParameter}"'),
              contains('Expected RegExp'),
            ),
          ),
        ),
      );
    });

    test('rejects an invalid exclude pattern through the Dart API with ArgumentError', () {
      expect(
        () => RuleRegistry.createRule(
          PathDoesNotExistRule.ruleName,
          AnalysisSeverity.error,
          CustomRuleParameters(const {PathDoesNotExistRule.excludeParameter: '[bad'}),
        ),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            allOf(
              contains('"${PathDoesNotExistRule.excludeParameter}"'),
              contains('Expected RegExp'),
            ),
          ),
        ),
      );
    });

    test('rejects an invalid exclude pattern from the CLI with FormatException', () {
      final parser = ArgParser()
        ..addFlag(PathDoesNotExistRule.ruleName)
        ..addOption('${PathDoesNotExistRule.ruleName}-${PathDoesNotExistRule.excludeParameter}');
      final ArgResults results = parser.parse([
        '--${PathDoesNotExistRule.ruleName}-${PathDoesNotExistRule.excludeParameter}=[bad',
      ]);

      expect(
        () => resolveRuleConfigsFromCli(results),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            allOf(
              contains('"${PathDoesNotExistRule.excludeParameter}"'),
              contains('Expected RegExp'),
            ),
          ),
        ),
      );
    });
  });

  group('skills_lint.yaml $_param parameter', () {
    Configuration parseRule({AnalysisSeverity? severity, required Object value}) {
      return ConfigParser.parse(
        Configuration(
          ruleConfigs: {
            DescriptionLengthRule.ruleName: RuleConfigPatch(
              severity: severity,
              parameters: CustomRuleParameters({_param: value}),
            ),
          },
        ).toYamlString(),
      );
    }

    test('accepts a positive integer', () {
      final Configuration config = parseRule(severity: AnalysisSeverity.warning, value: 500);

      expect(config.parsingErrors, isEmpty);
      final RuleConfigPatch? patch = config.ruleConfigs[DescriptionLengthRule.ruleName];
      expect(patch?.severity, AnalysisSeverity.warning);
      expect(patch?.parameters?[_param], 500);
    });

    for (final invalid in [0, -5]) {
      test('reports a configuration error for $_param: $invalid', () {
        final Configuration config = parseRule(value: invalid);

        expect(config.parsingErrors, [
          contains(
            'Invalid value for parameter "$_param" in rule "description-too-long". '
            'Expected a positive integer, got "$invalid".',
          ),
        ]);
      });
    }

    for (final Object invalid in ['500', 12.5, 'abc']) {
      test('reports a type error for $_param: $invalid', () {
        final Configuration config = parseRule(value: invalid);

        expect(config.parsingErrors, [contains('Expected int')]);
      });
    }
  });

  defineCliTests();
}

/// Defines the tests that start the CLI. [main] calls this, and
/// `compiled_test/cli_test.dart` calls it again to run the same tests
/// against the compiled binary.
void defineCliTests() {
  group('CLI $_flag', () {
    late Directory tempDir;
    late String skillPath;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('description_limit_test.');
      final Directory skillDir = await Directory(p.join(tempDir.path, 'skill-name')).create();
      skillPath = skillDir.path;
      await File(
        p.join(skillPath, 'SKILL.md'),
      ).writeAsString('${buildFrontmatter(name: 'skill-name', description: 'a' * 600)}Body\n');
    });

    tearDown(() async {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    Future<void> writeConfig({AnalysisSeverity? severity, required Object value}) {
      return File(p.join(tempDir.path, 'skills_lint.yaml')).writeAsString(
        Configuration(
          ruleConfigs: {
            DescriptionLengthRule.ruleName: RuleConfigPatch(
              severity: severity,
              parameters: CustomRuleParameters({_param: value}),
            ),
          },
        ).toYamlString(),
      );
    }

    Future<TestProcess> run(List<String> args) {
      return startCli(['-s', skillPath, ...args], workingDirectory: tempDir.path);
    }

    test('--help lists the flag', () async {
      final TestProcess process = await startCli(['--help']);

      await process.shouldExit(0);
      final String stdout = (await process.stdout.rest.toList()).join('\n');
      expect(stdout, contains(_flag));
    });

    test('passes a 600 character description with the default limit', () async {
      final TestProcess process = await run([]);
      await process.shouldExit(0);
    });

    test('flag lowers the limit and uses the configured wording', () async {
      final TestProcess process = await run(['$_flag=500']);

      await process.shouldExit(1);
      final String stderr = (await process.stderr.rest.toList()).join('\n');
      expect(stderr, contains('Description field is 600 characters; configured maximum is 500.'));
      expect(stderr, isNot(contains('agentskills.io')));
    });

    test('flag at exactly the description length passes', () async {
      final TestProcess process = await run(['$_flag=600']);
      await process.shouldExit(0);
    });

    test('yaml lowers the limit', () async {
      await writeConfig(severity: AnalysisSeverity.error, value: 500);

      final TestProcess process = await run([]);

      await process.shouldExit(1);
      final String stderr = (await process.stderr.rest.toList()).join('\n');
      expect(stderr, contains('configured maximum is 500'));
    });

    test('flag overrides yaml', () async {
      await writeConfig(severity: AnalysisSeverity.error, value: 500);

      final TestProcess process = await run(['$_flag=700']);
      await process.shouldExit(0);
    });

    test('flag overrides yaml in the stricter direction', () async {
      await writeConfig(severity: AnalysisSeverity.error, value: 700);

      final TestProcess process = await run(['$_flag=550']);

      await process.shouldExit(1);
      final String stderr = (await process.stderr.rest.toList()).join('\n');
      expect(stderr, contains('configured maximum is 550'));
    });

    for (final invalid in ['0', '-1']) {
      test('rejects $_flag=$invalid as bad usage', () async {
        final TestProcess process = await run(['$_flag=$invalid']);

        await process.shouldExit(64);
        final String stderr = (await process.stderr.rest.toList()).join('\n');
        expect(
          stderr,
          contains(
            'Invalid value for parameter "$_param" in rule "description-too-long". '
            'Expected a positive integer, got "$invalid".',
          ),
        );
      });
    }

    for (final invalid in ['abc', '12.5']) {
      test('rejects $_flag=$invalid as bad usage', () async {
        final TestProcess process = await run(['$_flag=$invalid']);

        await process.shouldExit(64);
        final String stderr = (await process.stderr.rest.toList()).join('\n');
        expect(stderr, contains('Expected an integer'));
      });
    }

    test('rejects invalid yaml with a configuration error', () async {
      await writeConfig(value: 0);

      final TestProcess process = await run([]);

      await process.shouldExit(ExitCode.config.code);
      final String stderr = (await process.stderr.rest.toList()).join('\n');
      expect(stderr, contains('Configuration error'));
      expect(stderr, contains('Expected a positive integer'));
    });
  });
}
