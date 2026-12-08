// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:path/path.dart' as p;
import 'package:skills_lint/src/cli_options.dart';
import 'package:skills_lint/src/models/analysis_severity.dart';
import 'package:skills_lint/src/models/output_format.dart';
import 'package:skills_lint/src/rules/absolute_paths_rule.dart';
import 'package:skills_lint/src/rules/name_format_rule.dart';
import 'package:skills_lint/src/rules/relative_paths_rule.dart';
import 'package:skills_lint/src/rules/valid_yaml_metadata_rule.dart';
import 'package:test/test.dart';

CliOptions _expectRun(List<String> args) {
  final CliParseResult result = parseCliArgs(args);
  expect(result, isA<RunCli>(), reason: 'args: $args');
  return (result as RunCli).options;
}

void main() {
  group('parseCliArgs outcomes', () {
    test('reports defaults when no flags are passed', () {
      final CliOptions options = _expectRun(const []);

      expect(options.format, OutputFormat.text);
      expect(options.skillDirPaths, isEmpty);
      expect(options.individualSkillPaths, isEmpty);
      expect(options.printWarnings, isTrue);
      expect(options.fastFail, isFalse);
      expect(options.quiet, isFalse);
      expect(options.generateBaseline, isFalse);
      expect(options.previewFixes, isFalse);
      expect(options.writeFixes, isFalse);
      expect(options.usedDeprecatedFixApply, isFalse);
      expect(options.configPath, isNull);
      expect(options.ignoreConfig, isFalse);
      expect(options.allowMisconfiguredKeys, isFalse);
      expect(options.ignoreFileOverride, isNull);
      expect(options.resolvedRuleConfigs, isEmpty);
    });

    test('parses explicit run flags and options into typed fields', () {
      final String dirA = p.join('a', 'skills');
      final String dirB = p.join('b', 'skills');
      final String skillPath = p.join('my', 'skill');
      final String configPath = p.join('cfg', 'skills_lint.yaml');
      final String ignorePath = p.join('cfg', 'ignore.json');

      final CliOptions options = _expectRun([
        '--format',
        'sarif',
        '-d',
        dirA,
        '-d',
        dirB,
        '-s',
        skillPath,
        '--no-print-warnings',
        '--fast-fail',
        '-q',
        '-c',
        configPath,
        '--ignore-config',
        '--allow-misconfigured-keys',
        '--ignore-file',
        ignorePath,
        '--allow-write',
        dirA,
        '--allow-write',
        dirB,
        '--${RelativePathsRule.ruleName}',
      ]);

      expect(options.format, OutputFormat.sarif);
      expect(options.skillDirPaths, [dirA, dirB]);
      expect(options.individualSkillPaths, [skillPath]);
      expect(options.printWarnings, isFalse);
      expect(options.fastFail, isTrue);
      expect(options.quiet, isTrue);
      expect(options.generateBaseline, isFalse);
      expect(options.configPath, configPath);
      expect(options.ignoreConfig, isTrue);
      expect(options.allowMisconfiguredKeys, isTrue);
      expect(options.ignoreFileOverride, ignorePath);
      expect(options.allowWrite, [dirA, dirB]);
      expect(
        options.resolvedRuleConfigs[RelativePathsRule.ruleName]?.severity,
        AnalysisSeverity.error,
      );

      final CliOptions baselineOptions = _expectRun(const ['--generate-baseline']);
      expect(baselineOptions.generateBaseline, isTrue);
      expect(baselineOptions.fastFail, isFalse);
    });

    test('requests version output for --version', () {
      expect(parseCliArgs(const ['--version']), isA<ShowVersion>());
    });

    test('requests usage output for --help and -h', () {
      for (final args in const [
        ['--help'],
        ['-h'],
      ]) {
        expect(parseCliArgs(args), isA<ShowUsage>(), reason: 'args: $args');
      }
    });

    test('formats usage header followed by option summary', () {
      final String usage = cliUsageText();
      expect(
        usage,
        startsWith('Usage: skills_lint [options] --skills-directory <skills-directory>\n'),
      );
      expect(usage, contains('--help'));
      expect(usage, contains('--version'));
      expect(usage, contains('--format'));
    });

    test('reports usage error for an unknown flag', () {
      final CliParseResult result = parseCliArgs(const ['--not-a-flag']);
      expect(result, isA<CliUsageError>());
      expect((result as CliUsageError).message, contains('--not-a-flag'));
    });

    test('reports usage error for --no-allow-write', () {
      final CliParseResult result = parseCliArgs(const ['--no-allow-write']);
      expect(result, isA<CliUsageError>());
      expect((result as CliUsageError).message, contains('--no-allow-write'));
    });

    test('reports usage error for an invalid --format value', () {
      final CliParseResult result = parseCliArgs(const ['--format', 'xml']);
      expect(result, isA<CliUsageError>());
      expect((result as CliUsageError).message, contains('xml'));
    });

    test('reports usage error for an invalid rule parameter value', () {
      final CliParseResult result = parseCliArgs(const ['--description-too-long-max-length=abc']);
      expect(result, isA<CliUsageError>());
      expect((result as CliUsageError).message, contains('Expected an integer'));
    });

    test('reports usage error for incompatible flag combinations', () {
      final CliParseResult fastFailBaseline = parseCliArgs(const [
        '--fast-fail',
        '--generate-baseline',
      ]);
      expect(fastFailBaseline, isA<CliUsageError>());
      expect(
        (fastFailBaseline as CliUsageError).message,
        contains('Cannot combine --fast-fail with --generate-baseline'),
      );

      final CliParseResult fixJson = parseCliArgs(const ['--fix', '--format=json']);
      expect(fixJson, isA<CliUsageError>());
      expect(
        (fixJson as CliUsageError).message,
        contains('Cannot combine --fix with --format=json'),
      );

      final CliParseResult fixApplySarif = parseCliArgs(const ['--fix-apply', '--format=sarif']);
      expect(fixApplySarif, isA<CliUsageError>());
      expect(
        (fixApplySarif as CliUsageError).message,
        contains('Cannot combine --fix with --format=sarif'),
      );
    });
  });

  group('parseCliArgs decision order', () {
    test('fails on unknown flag even when --version or --help is also passed', () {
      expect(parseCliArgs(const ['--version', '--unknown-flag']), isA<CliUsageError>());
      expect(parseCliArgs(const ['--help', '--unknown-flag']), isA<CliUsageError>());
    });

    test('fails on disallowed --format even when --version or --help is also passed', () {
      expect(parseCliArgs(const ['--version', '--format', 'xml']), isA<CliUsageError>());
      expect(parseCliArgs(const ['--help', '--format', 'xml']), isA<CliUsageError>());
    });

    test('prefers --version over --help regardless of flag order', () {
      expect(parseCliArgs(const ['--version', '--help']), isA<ShowVersion>());
      expect(parseCliArgs(const ['--help', '--version']), isA<ShowVersion>());
    });

    test('ignores invalid rule parameter values when --version or --help is passed', () {
      expect(
        parseCliArgs(const ['--version', '--description-too-long-max-length=abc']),
        isA<ShowVersion>(),
      );
      expect(
        parseCliArgs(const ['--help', '--description-too-long-max-length=abc']),
        isA<ShowUsage>(),
      );
    });
  });

  group('fix flag mapping', () {
    const List<({List<String> args, bool preview, bool write, bool deprecatedAlias})> cases = [
      (args: [], preview: false, write: false, deprecatedAlias: false),
      (args: ['--dry-run'], preview: false, write: false, deprecatedAlias: false),
      (args: ['--fix'], preview: false, write: true, deprecatedAlias: false),
      (args: ['--fix', '--dry-run'], preview: true, write: false, deprecatedAlias: false),
      (args: ['--fix-apply'], preview: false, write: true, deprecatedAlias: true),
      (args: ['--fix-apply', '--dry-run'], preview: false, write: true, deprecatedAlias: true),
      (args: ['--fix', '--fix-apply'], preview: false, write: true, deprecatedAlias: true),
      (
        args: ['--fix', '--fix-apply', '--dry-run'],
        preview: false,
        write: true,
        deprecatedAlias: true,
      ),
    ];

    for (final testCase in cases) {
      final String label = testCase.args.isEmpty ? 'no fix flags' : testCase.args.join(' ');
      test('maps $label to preview=${testCase.preview}, write=${testCase.write}', () {
        final CliOptions options = _expectRun(testCase.args);
        expect(options.previewFixes, testCase.preview, reason: label);
        expect(options.writeFixes, testCase.write, reason: label);
        expect(options.usedDeprecatedFixApply, testCase.deprecatedAlias, reason: label);
      });
    }
  });

  group('--ignore-file handling', () {
    test('leaves ignoreFileOverride null when --ignore-file is absent', () {
      final CliOptions options = _expectRun(const []);
      expect(options.ignoreFileOverride, isNull);
    });

    test('preserves path when --ignore-file is given', () {
      final String path = p.join('custom', 'ignores.json');
      final CliOptions options = _expectRun(['--ignore-file', path]);
      expect(options.ignoreFileOverride, path);
    });

    test('preserves empty string when --ignore-file= is passed', () {
      final CliOptions options = _expectRun(const ['--ignore-file=']);
      expect(options.ignoreFileOverride, '');
    });
  });

  group('rule severity and fix flag overrides', () {
    test('maps --no-<rule> to AnalysisSeverity.disabled', () {
      final CliOptions options = _expectRun(const ['--no-${ValidYamlMetadataRule.ruleName}']);

      expect(
        options.resolvedRuleConfigs[ValidYamlMetadataRule.ruleName]?.severity,
        AnalysisSeverity.disabled,
      );
    });

    test('maps --<rule>-fix and --no-<rule>-fix to mayFix overrides', () {
      final CliOptions options = _expectRun(const [
        '--${NameFormatRule.ruleName}-fix',
        '--no-${AbsolutePathsRule.ruleName}-fix',
      ]);

      expect(options.resolvedRuleConfigs[NameFormatRule.ruleName]?.mayFix, isTrue);
      expect(options.resolvedRuleConfigs[AbsolutePathsRule.ruleName]?.mayFix, isFalse);
    });
  });
}
