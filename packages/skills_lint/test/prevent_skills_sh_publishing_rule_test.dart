// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:skills_lint/src/models/analysis_severity.dart';
import 'package:skills_lint/src/models/skill_context.dart';
import 'package:skills_lint/src/models/validation_error.dart';
import 'package:skills_lint/src/rules/prevent_skills_sh_publishing_rule.dart';
import 'package:test/test.dart';

import 'test_utils.dart';

void main() {
  group('PreventSkillsShPublishingRule', () {
    test('flags when YAML frontmatter is completely missing', () async {
      final rule = PreventSkillsShPublishingRule(severity: AnalysisSeverity.warning);
      // Constructs SkillContext directly to produce parsedYaml == null without
      // a yamlParsingError (the missing-SKILL.md state); parseSkillContext sets
      // yamlParsingError for non-frontmatter text.
      final context = SkillContext(
        directory: Directory('dummy'),
        rawContent: 'Just some text, no frontmatter.',
      );

      final List<ValidationError> errors = await rule.validate(context);

      expect(errors, isNotEmpty);
      expect(errors.first.message, contains('Missing YAML frontmatter'));
    });

    test('returns no errors when there is a YAML parsing error', () async {
      final rule = PreventSkillsShPublishingRule(severity: AnalysisSeverity.warning);
      final SkillContext context = createTestSkillContext(
        directory: Directory('dummy'),
        rawContent: '---\ninvalid: yaml: : mapping\n---\n',
      );

      final List<ValidationError> errors = await rule.validate(context);

      expect(errors, isEmpty);
    });

    test('flags when metadata field is missing', () async {
      final rule = PreventSkillsShPublishingRule(severity: AnalysisSeverity.warning);
      final SkillContext context = createTestSkillContext(
        directory: Directory('dummy'),
        rawContent: '---\nname: my-skill\ndescription: Test\n---\n',
      );

      final List<ValidationError> errors = await rule.validate(context);

      expect(errors, isNotEmpty);
      expect(errors.first.message, contains('Missing "metadata" block in YAML frontmatter.'));
    });

    test('flags when metadata is not a map', () async {
      final rule = PreventSkillsShPublishingRule(severity: AnalysisSeverity.warning);
      final SkillContext context = createTestSkillContext(
        directory: Directory('dummy'),
        rawContent: '---\nname: my-skill\ndescription: Test\nmetadata: "some string"\n---\n',
      );

      final List<ValidationError> errors = await rule.validate(context);

      expect(errors, isNotEmpty);
      expect(errors.first.message, contains('"metadata" must be a YAML mapping (dictionary).'));
    });

    test('flags when metadata internal is false', () async {
      final rule = PreventSkillsShPublishingRule(severity: AnalysisSeverity.warning);
      final SkillContext context = createTestSkillContext(
        directory: Directory('dummy'),
        rawContent: '---\nname: my-skill\ndescription: Test\nmetadata:\n  internal: false\n---\n',
      );

      final List<ValidationError> errors = await rule.validate(context);

      expect(errors, isNotEmpty);
      expect(
        errors.first.message,
        contains('The "internal" field under "metadata" must be explicitly set to boolean true'),
      );
    });

    test('flags when metadata internal is a string', () async {
      final rule = PreventSkillsShPublishingRule(severity: AnalysisSeverity.warning);
      final SkillContext context = createTestSkillContext(
        directory: Directory('dummy'),
        rawContent: '---\nname: my-skill\ndescription: Test\nmetadata:\n  internal: "True"\n---\n',
      );

      final List<ValidationError> errors = await rule.validate(context);

      expect(errors, isNotEmpty);
      expect(errors.first.message, contains('is set to a string "True"'));
    });

    test('flags when metadata internal is a string with whitespace', () async {
      final rule = PreventSkillsShPublishingRule(severity: AnalysisSeverity.warning);
      final SkillContext context = createTestSkillContext(
        directory: Directory('dummy'),
        rawContent:
            '---\nname: my-skill\ndescription: Test\nmetadata:\n  internal: "  True  "\n---\n',
      );

      final List<ValidationError> errors = await rule.validate(context);

      expect(errors, isNotEmpty);
      expect(errors.first.message, contains('is set to a string "  True  "'));
    });

    test('passes when metadata internal is true', () async {
      final rule = PreventSkillsShPublishingRule(severity: AnalysisSeverity.warning);
      final SkillContext context = createTestSkillContext(
        directory: Directory('dummy'),
        rawContent: '---\nname: my-skill\ndescription: Test\nmetadata:\n  internal: true\n---\n',
      );

      final List<ValidationError> errors = await rule.validate(context);

      expect(errors, isEmpty);
    });
  });
}
