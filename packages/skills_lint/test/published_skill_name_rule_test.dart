// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:skills_lint/src/models/analysis_severity.dart';
import 'package:skills_lint/src/models/custom_rule_parameters.dart';
import 'package:skills_lint/src/models/fix_outcome.dart';
import 'package:skills_lint/src/models/rule_config.dart';
import 'package:skills_lint/src/models/skill_context.dart';
import 'package:skills_lint/src/models/validation_error.dart';
import 'package:skills_lint/src/rules/name_format_rule.dart';
import 'package:skills_lint/src/rules/published_skill_name_rule.dart';
import 'package:skills_lint/src/skill_fixer.dart';
import 'package:skills_lint/src/skill_name/name_prefix.dart';
import 'package:skills_lint/src/validator.dart';
import 'package:test/test.dart';

import 'test_utils.dart';

void main() {
  group('PublishedSkillNameRule', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('published_skill_rule_test.');
    });

    tearDown(() async {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('passes when skill name matches hyphenated package prefix', () async {
      final rule = PublishedSkillNameRule(
        severity: AnalysisSeverity.error,
        packageName: 'skills_lint',
      );
      final SkillContext context = createTestSkillContext(
        directory: Directory(p.join(tempDir.path, 'skills-lint-setup')),
      );

      final List<ValidationError> errors = await rule.validate(context);
      expect(errors, isEmpty);
    });

    test('passes when skill name matches raw package prefix', () async {
      final rule = PublishedSkillNameRule(
        severity: AnalysisSeverity.error,
        packageName: 'skills_lint',
      );
      final SkillContext context = createTestSkillContext(
        directory: Directory(p.join(tempDir.path, 'skills_lint-setup')),
      );

      final List<ValidationError> errors = await rule.validate(context);
      expect(errors, isEmpty);
    });

    test('flags skill name with extraneous prefix and suggests valid name', () async {
      final rule = PublishedSkillNameRule(
        severity: AnalysisSeverity.error,
        packageName: 'skills_lint',
      );
      final SkillContext context = createTestSkillContext(
        directory: Directory(p.join(tempDir.path, 'dart-skills-lint-setup')),
      );

      final List<ValidationError> errors = await rule.validate(context);
      expect(errors, hasLength(1));
      expect(
        errors.first.message,
        contains(
          'Skill "dart-skills-lint-setup" does not follow the Dart package published skill naming convention for package "skills_lint".',
        ),
      );
      expect(errors.first.message, contains('Published skills must start with "skills-lint-"'));
      expect(errors.first.message, contains('Suggested name: "skills-lint-setup"'));
      expect(
        errors.first.message,
        contains('Fix by re-running your validation command with `--fix`'),
      );
      expect(errors.first.region?.startLine, 2);
    });

    test('flags skill name missing package prefix and suggests valid name', () async {
      final rule = PublishedSkillNameRule(
        severity: AnalysisSeverity.error,
        packageName: 'skills_lint',
      );
      final SkillContext context = createTestSkillContext(
        directory: Directory(p.join(tempDir.path, 'setup')),
      );

      final List<ValidationError> errors = await rule.validate(context);
      expect(errors, hasLength(1));
      expect(errors.first.message, contains('Suggested name: "skills-lint-setup"'));
      expect(
        errors.first.message,
        contains('Fix by re-running your validation command with `--fix`'),
      );
    });

    test('auto-discovers package name from ancestor pubspec.yaml', () async {
      final pkgDir = Directory(p.join(tempDir.path, 'my_pkg'))..createSync(recursive: true);
      File(p.join(pkgDir.path, 'pubspec.yaml')).writeAsStringSync('name: my_awesome_pkg\n');
      final skillDir = Directory(p.join(pkgDir.path, 'skills', 'setup'))
        ..createSync(recursive: true);

      final rule = PublishedSkillNameRule(severity: AnalysisSeverity.error);
      final SkillContext context = createTestSkillContext(directory: skillDir);

      final List<ValidationError> errors = await rule.validate(context);
      expect(errors, hasLength(1));
      expect(errors.first.message, contains('package "my_awesome_pkg"'));
      expect(errors.first.message, contains('Suggested name: "my-awesome-pkg-setup"'));
    });

    test('skips a malformed pubspec.yaml and keeps searching ancestors', () async {
      final pkgDir = Directory(p.join(tempDir.path, 'outer_pkg'))..createSync(recursive: true);
      File(p.join(pkgDir.path, 'pubspec.yaml')).writeAsStringSync('name: outer_pkg\n');
      final innerDir = Directory(p.join(pkgDir.path, 'inner'))..createSync(recursive: true);
      File(p.join(innerDir.path, 'pubspec.yaml')).writeAsStringSync('name: [unclosed\n');
      final skillDir = Directory(p.join(innerDir.path, 'skills', 'setup'))
        ..createSync(recursive: true);

      final rule = PublishedSkillNameRule(severity: AnalysisSeverity.error);
      final SkillContext context = createTestSkillContext(directory: skillDir);

      final List<ValidationError> errors = await rule.validate(context);
      expect(errors, hasLength(1));
      expect(errors.first.message, contains('package "outer_pkg"'));
    });

    test('skips a pubspec.yaml over the YAML size limits and keeps searching ancestors', () async {
      final pkgDir = Directory(p.join(tempDir.path, 'outer_pkg'))..createSync(recursive: true);
      File(p.join(pkgDir.path, 'pubspec.yaml')).writeAsStringSync('name: outer_pkg\n');
      final innerDir = Directory(p.join(pkgDir.path, 'inner'))..createSync(recursive: true);
      File(
        p.join(innerDir.path, 'pubspec.yaml'),
      ).writeAsStringSync('name: inner_pkg\nnested: ${tooDeepFlowList()}\n');
      final skillDir = Directory(p.join(innerDir.path, 'skills', 'setup'))
        ..createSync(recursive: true);

      final rule = PublishedSkillNameRule(severity: AnalysisSeverity.error);
      final SkillContext context = createTestSkillContext(directory: skillDir);

      final List<ValidationError> errors = await rule.validate(context);
      expect(errors, hasLength(1));
      expect(errors.first.message, contains('package "outer_pkg"'));
    });

    test(
      'explicit package_name parameter takes precedence over autodiscovered pubspec.yaml',
      () async {
        final pkgDir = Directory(p.join(tempDir.path, 'discovered_pkg'))
          ..createSync(recursive: true);
        File(p.join(pkgDir.path, 'pubspec.yaml')).writeAsStringSync('name: discovered_pkg\n');
        final skillDir = Directory(p.join(pkgDir.path, 'skills', 'my-override-setup'))
          ..createSync(recursive: true);

        final rule = PublishedSkillNameRule(
          severity: AnalysisSeverity.error,
          packageName: 'my_override',
        );
        final SkillContext matchingContext = createTestSkillContext(
          directory: skillDir,
          name: 'my-override-setup',
        );

        final List<ValidationError> matchingErrors = await rule.validate(matchingContext);
        expect(matchingErrors, isEmpty);

        final SkillContext autodiscoveredContext = createTestSkillContext(
          directory: skillDir,
          name: 'discovered-pkg-setup',
        );
        final List<ValidationError> failingErrors = await rule.validate(autodiscoveredContext);
        expect(failingErrors, hasLength(1));
        expect(failingErrors.first.message, contains('package "my_override"'));
        expect(
          failingErrors.first.message,
          contains('Suggested name: "my-override-discovered-pkg-setup"'),
        );
      },
    );

    test('flags error when pubspec.yaml cannot be found and no package_name parameter', () async {
      final orphanDir = Directory(p.join(tempDir.path, 'orphan_skill'))
        ..createSync(recursive: true);

      final rule = PublishedSkillNameRule(severity: AnalysisSeverity.error);
      final SkillContext context = createTestSkillContext(directory: orphanDir);

      final List<ValidationError> errors = await rule.validate(context);
      expect(errors, hasLength(1));
      expect(
        errors.first.message,
        contains('Unable to resolve enclosing Dart package name. Add a pubspec.yaml'),
      );
    });

    test('resolves package name from explicit pubspec_path parameter', () async {
      final customPubspec = File(p.join(tempDir.path, 'custom_pubspec.yaml'))
        ..writeAsStringSync('name: custom_pkg\n');
      final orphanDir = Directory(p.join(tempDir.path, 'orphan_skill'))
        ..createSync(recursive: true);

      final rule = PublishedSkillNameRule(
        severity: AnalysisSeverity.error,
        pubspecPath: customPubspec.path,
      );
      final SkillContext context = createTestSkillContext(directory: orphanDir, name: 'setup');

      final List<ValidationError> errors = await rule.validate(context);
      expect(errors, hasLength(1));
      expect(errors.first.message, contains('package "custom_pkg"'));
      expect(errors.first.message, contains('Suggested name: "custom-pkg-setup"'));
    });

    test('skips when parsedYaml is null or yamlParsingError is present', () async {
      final rule = PublishedSkillNameRule(severity: AnalysisSeverity.error, packageName: 'my_pkg');
      final SkillContext context = createTestSkillContext(
        directory: tempDir,
        rawContent: '---\ninvalid: yaml : error\n---\n',
      );

      final List<ValidationError> errors = await rule.validate(context);
      expect(errors, isEmpty);
    });

    test('passes when skill name matches exact hyphenated package name', () async {
      final rule = PublishedSkillNameRule(
        severity: AnalysisSeverity.error,
        packageName: 'skills_lint',
      );
      final SkillContext context = createTestSkillContext(
        directory: Directory(p.join(tempDir.path, 'skills-lint')),
        name: 'skills-lint',
      );

      final List<ValidationError> errors = await rule.validate(context);
      expect(errors, isEmpty);
    });

    test('passes when skill name matches exact raw package name', () async {
      final rule = PublishedSkillNameRule(
        severity: AnalysisSeverity.error,
        packageName: 'skills_lint',
      );
      final SkillContext context = createTestSkillContext(
        directory: Directory(p.join(tempDir.path, 'skills_lint')),
        name: 'skills_lint',
      );

      final List<ValidationError> errors = await rule.validate(context);
      expect(errors, isEmpty);
    });

    test('trims surrounding spaces on a quoted string name', () async {
      final rule = PublishedSkillNameRule(
        severity: AnalysisSeverity.error,
        packageName: 'skills_lint',
      );
      final SkillContext padded = createTestSkillContext(
        directory: Directory(p.join(tempDir.path, 'skills-lint-setup')),
        name: '"  skills-lint-setup  "',
      );
      final SkillContext blank = createTestSkillContext(
        directory: Directory(p.join(tempDir.path, 'blank')),
        name: '"   "',
      );

      expect(await rule.validate(padded), isEmpty);
      expect(await rule.validate(blank), isEmpty);
    });

    test('reads numeric names as written in diagnostics and suggestions', () async {
      final rule = PublishedSkillNameRule(severity: AnalysisSeverity.error, packageName: 'dart');

      for (final (String raw, String suggested) in [('007', 'dart-007'), ('1e3', 'dart-1e3')]) {
        final SkillContext context = createTestSkillContext(
          directory: Directory(p.join(tempDir.path, raw)),
          name: raw,
        );
        final List<ValidationError> errors = await rule.validate(context);

        expect(errors, hasLength(1), reason: 'name: $raw');
        expect(
          errors.single.message,
          contains(
            'Skill "$raw" does not follow the Dart package published skill '
            'naming convention for package "dart".',
          ),
          reason: 'name: $raw',
        );
        expect(
          errors.single.message,
          contains('Suggested name: "$suggested".'),
          reason: 'name: $raw',
        );
        expect(
          errors.single.markdownMessage,
          contains('* **Current:** `$raw`'),
          reason: 'name: $raw',
        );
        expect(
          errors.single.markdownMessage,
          contains('* **Suggested:** `$suggested`'),
          reason: 'name: $raw',
        );
      }
    });

    test('caches resolved package name in memory across upward tree walk on instance', () {
      final pkgDir = Directory(p.join(tempDir.path, 'cached_pkg'))..createSync(recursive: true);
      final pubspecFile = File(p.join(pkgDir.path, 'pubspec.yaml'))
        ..writeAsStringSync('name: cached_pkg\n');
      final skillDir = Directory(p.join(pkgDir.path, 'skills', 'setup'))
        ..createSync(recursive: true);

      final rule = PublishedSkillNameRule();
      final String? first = rule.resolvePackageName(startDirectory: skillDir);
      expect(first, 'cached_pkg');

      // Delete pubspec from disk; cached lookup on the same rule instance for sibling directory should still return cached_pkg
      pubspecFile.deleteSync();
      final siblingSkillDir = Directory(p.join(pkgDir.path, 'skills', 'validation'))
        ..createSync(recursive: true);
      final String? second = rule.resolvePackageName(startDirectory: siblingSkillDir);
      expect(second, 'cached_pkg');

      // A fresh rule instance has its own cache and sees the deletion
      final freshRule = PublishedSkillNameRule();
      final String? third = freshRule.resolvePackageName(startDirectory: skillDir);
      expect(third, isNull);
    });

    group('suggestPrefixedName', () {
      test('replaces prefix when skill contains package name', () {
        expect(
          suggestPrefixedName(currentName: 'dart-skills-lint-setup', prefix: 'skills_lint'),
          'skills-lint-setup',
        );
        expect(
          suggestPrefixedName(currentName: 'dart-skills_lint-validation', prefix: 'skills_lint'),
          'skills-lint-validation',
        );
      });

      test('normalizes underscores in suffix', () {
        expect(
          suggestPrefixedName(currentName: 'skills_lint_setup', prefix: 'skills_lint'),
          'skills-lint-setup',
        );
        expect(
          suggestPrefixedName(currentName: 'setup_tool', prefix: 'skills_lint'),
          'skills-lint-setup-tool',
        );
      });

      test('avoids false-positive substring matches inside unrelated words', () {
        expect(suggestPrefixedName(currentName: 'splinter', prefix: 'lint'), 'lint-splinter');
        expect(
          suggestPrefixedName(currentName: 'author-tools', prefix: 'auth'),
          'auth-author-tools',
        );
      });

      test('clamps long suggested names to max 64 characters', () {
        final String longName = 'a' * 60;
        final String suggested = suggestPrefixedName(currentName: longName, prefix: 'my_pkg');
        expect(suggested.length, lessThanOrEqualTo(64));
        expect(suggested, startsWith('my-pkg-'));
      });

      test('prepends prefix when skill does not contain package name', () {
        expect(
          suggestPrefixedName(currentName: 'setup', prefix: 'skills_lint'),
          'skills-lint-setup',
        );
        expect(
          suggestPrefixedName(currentName: 'code-generation', prefix: 'serverpod'),
          'serverpod-code-generation',
        );
      });

      test('returns hyphenated package name when currentName matches package name', () {
        expect(
          suggestPrefixedName(currentName: 'skills_lint', prefix: 'skills_lint'),
          'skills-lint',
        );
        expect(
          suggestPrefixedName(currentName: 'skills-lint', prefix: 'skills_lint'),
          'skills-lint',
        );
      });
    });

    group('fix', () {
      test('rewrites frontmatter name to suggested valid name', () async {
        final rule = PublishedSkillNameRule(
          severity: AnalysisSeverity.error,
          packageName: 'skills_lint',
        );
        const originalContent = '''
---
name: dart-skills-lint-setup
description: Setup skill
---

# Setup
''';

        final String fixedContent = await rule.fix(
          createTestSkillContext(directory: tempDir, rawContent: originalContent),
        );

        expect(fixedContent, contains('name: skills-lint-setup'));
        expect(fixedContent, contains('description: Setup skill'));
      });

      test('leaves content unchanged if frontmatter is malformed YAML', () async {
        final rule = PublishedSkillNameRule(
          severity: AnalysisSeverity.error,
          packageName: 'skills_lint',
        );
        const originalContent = '---\nname: [unclosed\ndescription: Setup skill\n---\n\n# Setup\n';

        final String fixedContent = await rule.fix(
          createTestSkillContext(directory: tempDir, rawContent: originalContent),
        );

        expect(fixedContent, originalContent);
      });

      test('leaves content unchanged if already valid', () async {
        final rule = PublishedSkillNameRule(
          severity: AnalysisSeverity.error,
          packageName: 'skills_lint',
        );
        const originalContent = '''
---
name: skills-lint-setup
description: Setup skill
---

# Setup
''';

        final String fixedContent = await rule.fix(
          createTestSkillContext(directory: tempDir, rawContent: originalContent),
        );

        expect(fixedContent, originalContent);
      });

      test('leaves content unchanged if exact package name', () async {
        final rule = PublishedSkillNameRule(
          severity: AnalysisSeverity.error,
          packageName: 'skills_lint',
        );
        const originalContent = '''
---
name: skills-lint
description: Main skill
---

# Main
''';

        final String fixedContent = await rule.fix(
          createTestSkillContext(directory: tempDir, rawContent: originalContent),
        );

        expect(fixedContent, originalContent);
      });

      test(
        'rewrites numeric names as written and passes re-validation with invalid-skill-name',
        () async {
          final rule = PublishedSkillNameRule(
            severity: AnalysisSeverity.error,
            packageName: 'dart',
          );
          final validator = Validator(
            ruleConfigs: {
              PublishedSkillNameRule.ruleName: RuleConfig(
                severity: AnalysisSeverity.error,
                parameters: CustomRuleParameters(const {
                  PublishedSkillNameRule.packageNameParameter: 'dart',
                }),
              ),
              NameFormatRule.ruleName: const RuleConfig(severity: AnalysisSeverity.error),
            },
          );

          for (final (String raw, String expected) in [('007', 'dart-007'), ('1e3', 'dart-1e3')]) {
            final String originalContent = buildFrontmatter(name: raw);
            final String fixedContent = await rule.fix(
              createTestSkillContext(directory: tempDir, rawContent: originalContent),
            );
            expect(fixedContent, contains('name: $expected\n'), reason: 'fix $raw');

            final Directory skillDir = await createDummySkill(
              tempDir,
              name: raw,
              skillContent: originalContent,
            );
            final FixOutcome outcome = await SkillFixer(
              validator: validator,
              applyIgnores: (_) {},
              onFixFailed: (ruleName, error) => fail('$ruleName fix threw $error'),
            ).fix(await validator.validate(skillDir));

            expect(outcome.content, contains('name: $expected\n'), reason: 'outcome $raw');
            expect(outcome.directoryName, expected, reason: 'outcome $raw');
            expect(outcome.result.validationErrors, isEmpty, reason: 'outcome $raw');

            final Directory fixedDir = await createDummySkill(
              tempDir,
              name: outcome.directoryName,
              skillContent: outcome.content,
            );
            final ValidationResult revalidated = await validator.validate(fixedDir);
            expect(revalidated.validationErrors, isEmpty, reason: 're-validated $raw');
          }
        },
      );

      test(
        'strips YAML tags when diagnosing and fixing and passes re-validation with invalid-skill-name',
        () async {
          final rule = PublishedSkillNameRule(
            severity: AnalysisSeverity.error,
            packageName: 'dart',
          );
          final validator = Validator(
            ruleConfigs: {
              PublishedSkillNameRule.ruleName: RuleConfig(
                severity: AnalysisSeverity.error,
                parameters: CustomRuleParameters(const {
                  PublishedSkillNameRule.packageNameParameter: 'dart',
                }),
              ),
              NameFormatRule.ruleName: const RuleConfig(severity: AnalysisSeverity.error),
            },
          );

          for (final (String raw, String untagged, String expected) in [
            ('!!int 7', '7', 'dart-7'),
            ('!!bool true', 'true', 'dart-true'),
            ('!!float 1e3', '1e3', 'dart-1e3'),
            ('!local 8', '8', 'dart-8'),
          ]) {
            final String originalContent = buildFrontmatter(name: raw);
            final SkillContext context = createTestSkillContext(
              directory: Directory(p.join(tempDir.path, untagged)),
              rawContent: originalContent,
            );
            final List<ValidationError> errors = await rule.validate(context);
            expect(errors, hasLength(1), reason: 'validate $raw');
            expect(errors.single.message, contains('Skill "$untagged"'), reason: 'validate $raw');
            expect(
              errors.single.message,
              contains('Suggested name: "$expected"'),
              reason: 'validate $raw',
            );

            final String fixedContent = await rule.fix(context);
            expect(fixedContent, contains('name: $expected\n'), reason: 'fix $raw');

            final Directory skillDir = await createDummySkill(
              tempDir,
              name: untagged,
              skillContent: originalContent,
            );
            final FixOutcome outcome = await SkillFixer(
              validator: validator,
              applyIgnores: (_) {},
              onFixFailed: (ruleName, error) => fail('$ruleName fix threw $error'),
            ).fix(await validator.validate(skillDir));

            expect(outcome.content, contains('name: $expected\n'), reason: 'outcome $raw');
            expect(outcome.directoryName, expected, reason: 'outcome $raw');
            expect(outcome.result.validationErrors, isEmpty, reason: 'outcome $raw');

            final Directory fixedDir = await createDummySkill(
              tempDir,
              name: outcome.directoryName,
              skillContent: outcome.content,
            );
            final ValidationResult revalidated = await validator.validate(fixedDir);
            expect(revalidated.validationErrors, isEmpty, reason: 're-validated $raw');
          }
        },
      );
    });
  });
}
