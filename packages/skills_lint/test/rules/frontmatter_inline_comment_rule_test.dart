// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:skills_lint/src/fixable_rule.dart';
import 'package:skills_lint/src/models/analysis_severity.dart';
import 'package:skills_lint/src/models/skill_context.dart';
import 'package:skills_lint/src/models/validation_error.dart';
import 'package:skills_lint/src/rules/frontmatter_inline_comment_rule.dart';
import 'package:test/test.dart';

import '../test_utils.dart';

void main() {
  group('FrontmatterInlineCommentRule', () {
    late FrontmatterInlineCommentRule rule;

    setUp(() {
      rule = FrontmatterInlineCommentRule(severity: AnalysisSeverity.error);
    });

    test('is disabled by default and not fixable', () {
      final defaultRule = FrontmatterInlineCommentRule();
      expect(defaultRule.severity, equals(AnalysisSeverity.disabled));
      expect(defaultRule, isNot(isA<FixableRule>()));
    });

    test('reports inline comment with space after # and accurate region', () async {
      const content =
          '---\n'
          'name: my-skill\n'
          'description: A skill # note\n'
          '---\n'
          'Body\n';
      final SkillContext context = createTestSkillContext(
        directory: Directory('my-skill'),
        rawContent: content,
      );
      final List<ValidationError> errors = await rule.validate(context);

      expect(errors, hasLength(1));
      final ValidationError error = errors.single;
      expect(error.ruleId, equals(FrontmatterInlineCommentRule.ruleName));
      expect(error.severity, equals(AnalysisSeverity.error));
      expect(error.file, equals(SkillContext.skillFileName));
      expect(error.message, startsWith('Line 3 has an inline YAML comment'));
      expect(error.message, contains('own line'));
      expect(error.message, contains('quote'));
      expect(error.region?.startLine, equals(3));
      expect(error.region?.startColumn, equals(22));
      expect(error.region?.endLine, equals(3));
      expect(error.region?.endColumn, equals(28));
    });

    test('reports inline comment without space after # (e.g. #123)', () async {
      const content =
          '---\n'
          'name: my-skill\n'
          'description: Use when asked "fix #123"\n'
          '---\n';
      final SkillContext context = createTestSkillContext(
        directory: Directory('my-skill'),
        rawContent: content,
      );
      final List<ValidationError> errors = await rule.validate(context);

      expect(errors, hasLength(1));
      expect(errors.single.region?.startLine, equals(3));
      expect(errors.single.region?.startColumn, equals(34));
      expect(errors.single.region?.endLine, equals(3));
      expect(errors.single.region?.endColumn, equals(39));
    });

    test('reports bare # inline comment', () async {
      const content =
          '---\n'
          'name: my-skill\n'
          'description: A skill #\n'
          '---\n';
      final SkillContext context = createTestSkillContext(
        directory: Directory('my-skill'),
        rawContent: content,
      );
      final List<ValidationError> errors = await rule.validate(context);

      expect(errors, hasLength(1));
      expect(errors.single.region?.startLine, equals(3));
      expect(errors.single.region?.startColumn, equals(22));
      expect(errors.single.region?.endColumn, equals(23));
    });

    test('reports inline comment preceded by a tab', () async {
      const content =
          '---\n'
          'name: my-skill\n'
          'description: A skill\t# tab comment\n'
          '---\n';
      final SkillContext context = createTestSkillContext(
        directory: Directory('my-skill'),
        rawContent: content,
      );
      final List<ValidationError> errors = await rule.validate(context);

      expect(errors, hasLength(1));
      expect(errors.single.region?.startLine, equals(3));
      expect(errors.single.region?.startColumn, equals(22));
      expect(errors.single.region?.endColumn, equals(35));
    });

    test('handles CRLF line endings without including CR in region', () async {
      const content =
          '---\r\n'
          'name: my-skill\r\n'
          'description: A skill # crlf\r\n'
          '---\r\n';
      final SkillContext context = createTestSkillContext(
        directory: Directory('my-skill'),
        rawContent: content,
      );
      final List<ValidationError> errors = await rule.validate(context);

      expect(errors, hasLength(1));
      expect(errors.single.region?.startLine, equals(3));
      expect(errors.single.region?.startColumn, equals(22));
      expect(errors.single.region?.endLine, equals(3));
      expect(errors.single.region?.endColumn, equals(28));
    });

    test('reports inline comments in nested maps and lists', () async {
      const content =
          '---\n'
          'name: my-skill\n'
          'description: Valid description\n'
          'metadata:\n'
          '  author: alice # nested map\n'
          'tags:\n'
          '  - dart # list item\n'
          '---\n';
      final SkillContext context = createTestSkillContext(
        directory: Directory('my-skill'),
        rawContent: content,
      );
      final List<ValidationError> errors = await rule.validate(context);

      expect(errors, hasLength(2));
      expect(errors[0].region?.startLine, equals(5));
      expect(errors[0].region?.startColumn, equals(17));
      expect(errors[1].region?.startLine, equals(7));
      expect(errors[1].region?.startColumn, equals(10));
    });

    test('allows standalone comment lines', () async {
      const content =
          '---\n'
          '# Top-level comment\n'
          'name: my-skill\n'
          '  # Indented comment\n'
          'description: Valid description\n'
          '---\n';
      final SkillContext context = createTestSkillContext(
        directory: Directory('my-skill'),
        rawContent: content,
      );
      expect(await rule.validate(context), isEmpty);
    });

    test('allows # inside double-quoted and single-quoted strings', () async {
      const content =
          '---\n'
          'name: my-skill\n'
          'description: "Use when asked fix #123"\n'
          "compatibility: 'Supports #456 # note'\n"
          '---\n';
      final SkillContext context = createTestSkillContext(
        directory: Directory('my-skill'),
        rawContent: content,
      );
      expect(await rule.validate(context), isEmpty);
    });

    test('allows inline comment after a quoted value', () async {
      const content =
          '---\n'
          'name: my-skill\n'
          'description: "x" # note\n'
          '---\n';
      final SkillContext context = createTestSkillContext(
        directory: Directory('my-skill'),
        rawContent: content,
      );
      expect(await rule.validate(context), isEmpty);
    });

    test('reports inline comment on empty scalar after : or -', () async {
      const content =
          '---\n'
          'name: my-skill\n'
          'description: #123 text\n'
          'compatibility: # note\n'
          'metadata:\n'
          '  ticket: # see #42\n'
          'tags:\n'
          '  - # c\n'
          '---\n';
      final SkillContext context = createTestSkillContext(
        directory: Directory('my-skill'),
        rawContent: content,
      );
      final List<ValidationError> errors = await rule.validate(context);

      expect(errors, hasLength(4));
      expect(errors[0].region?.startLine, equals(3));
      expect(errors[0].region?.startColumn, equals(14));
      expect(errors[0].region?.endLine, equals(3));
      expect(errors[0].region?.endColumn, equals(23));

      expect(errors[1].region?.startLine, equals(4));
      expect(errors[1].region?.startColumn, equals(16));
      expect(errors[1].region?.endLine, equals(4));
      expect(errors[1].region?.endColumn, equals(22));

      expect(errors[2].region?.startLine, equals(6));
      expect(errors[2].region?.startColumn, equals(11));
      expect(errors[2].region?.endLine, equals(6));
      expect(errors[2].region?.endColumn, equals(20));

      expect(errors[3].region?.startLine, equals(8));
      expect(errors[3].region?.startColumn, equals(5));
      expect(errors[3].region?.endLine, equals(8));
      expect(errors[3].region?.endColumn, equals(8));
    });

    test('reports inline comment on key or dash line of a multi-line unquoted value', () async {
      const content =
          '---\n'
          'name: my-skill\n'
          'description: #123\n'
          '  second line\n'
          'tags:\n'
          '  - #x\n'
          '    second\n'
          '---\n';
      final SkillContext context = createTestSkillContext(
        directory: Directory('my-skill'),
        rawContent: content,
      );
      final List<ValidationError> errors = await rule.validate(context);

      expect(errors, hasLength(2));
      expect(errors[0].region?.startLine, equals(3));
      expect(errors[0].region?.startColumn, equals(14));
      expect(errors[0].region?.endLine, equals(3));
      expect(errors[0].region?.endColumn, equals(18));

      expect(errors[1].region?.startLine, equals(6));
      expect(errors[1].region?.startColumn, equals(5));
      expect(errors[1].region?.endLine, equals(6));
      expect(errors[1].region?.endColumn, equals(7));
    });

    test(
      'reports both comments when an empty list item precedes a multi-line dash-line comment',
      () async {
        const content =
            '---\n'
            'name: my-skill\n'
            'tags:\n'
            '  - # c1\n'
            '  - # c2\n'
            '    second\n'
            '---\n';
        final SkillContext context = createTestSkillContext(
          directory: Directory('my-skill'),
          rawContent: content,
        );
        final List<ValidationError> errors = await rule.validate(context);

        expect(errors, hasLength(2));
        expect(errors[0].region?.startLine, equals(4));
        expect(errors[0].region?.startColumn, equals(5));
        expect(errors[0].region?.endLine, equals(4));
        expect(errors[0].region?.endColumn, equals(9));

        expect(errors[1].region?.startLine, equals(5));
        expect(errors[1].region?.startColumn, equals(5));
        expect(errors[1].region?.endLine, equals(5));
        expect(errors[1].region?.endColumn, equals(9));
      },
    );

    test('allows empty scalars without inline comments and comments after collections', () async {
      const content =
          '---\n'
          'name: my-skill\n'
          'description:\n'
          '  # standalone comment\n'
          'metadata: # block map comment\n'
          '  author: alice\n'
          'tags: [a, b] # flow list comment\n'
          'empty:\n'
          '---\n';
      final SkillContext context = createTestSkillContext(
        directory: Directory('my-skill'),
        rawContent: content,
      );
      expect(await rule.validate(context), isEmpty);
    });

    test('allows # inside literal and folded block scalars', () async {
      const content =
          '---\n'
          'name: my-skill\n'
          'description: |\n'
          '  Use when asked fix #123\n'
          '  Another line # note\n'
          'compatibility: >\n'
          '  Folded text #456\n'
          '---\n';
      final SkillContext context = createTestSkillContext(
        directory: Directory('my-skill'),
        rawContent: content,
      );
      expect(await rule.validate(context), isEmpty);
    });

    test('allows # with no preceding whitespace (C#, URLs, repo refs)', () async {
      const content =
          '---\n'
          'name: my-skill\n'
          'description: Supports C#, https://example.com#frag, and owner/repo#1\n'
          '---\n';
      final SkillContext context = createTestSkillContext(
        directory: Directory('my-skill'),
        rawContent: content,
      );
      expect(await rule.validate(context), isEmpty);
    });

    test('returns empty list when frontmatter is missing', () async {
      final SkillContext context = createTestSkillContext(
        directory: Directory('my-skill'),
        rawContent: 'No frontmatter here.\n',
      );
      expect(await rule.validate(context), isEmpty);
    });
  });
}
