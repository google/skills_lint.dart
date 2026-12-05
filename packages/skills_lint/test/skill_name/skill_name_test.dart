// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:skills_lint/src/models/skill_context.dart';
import 'package:skills_lint/src/skill_name/name_prefix.dart';
import 'package:skills_lint/src/skill_name/skill_name.dart';
import 'package:source_span/source_span.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import '../test_utils.dart';

void main() {
  group('skillNameProblems and isValidSkillName', () {
    test('accepts valid skill names up to maxSkillNameLength', () {
      for (final String name in ['a', 'my-skill', 'a1-b2', '123', 'a' * maxSkillNameLength]) {
        expect(skillNameProblems(name), isEmpty, reason: 'name: $name');
        expect(isValidSkillName(name), isTrue, reason: 'name: $name');
      }
    });

    test('rejects an empty name', () {
      expect(isValidSkillName(''), isFalse);
    });

    test('reports each format problem in diagnostic order', () {
      expect(skillNameProblems('My-Skill'), [SkillNameProblem.uppercase]);
      expect(skillNameProblems('a' * (maxSkillNameLength + 1)), [SkillNameProblem.tooLong]);
      expect(skillNameProblems('my_skill'), [SkillNameProblem.invalidCharacters]);
      expect(skillNameProblems('-leading'), [SkillNameProblem.edgeHyphen]);
      expect(skillNameProblems('trailing-'), [SkillNameProblem.edgeHyphen]);
      expect(skillNameProblems('a--b'), [SkillNameProblem.consecutiveHyphens]);

      // Uppercase is not also reported as invalidCharacters; multiple problems
      // preserve diagnostic order.
      final combined = '-Bad_Name--${'a' * maxSkillNameLength}-';
      expect(skillNameProblems(combined), [
        SkillNameProblem.uppercase,
        SkillNameProblem.tooLong,
        SkillNameProblem.invalidCharacters,
        SkillNameProblem.edgeHyphen,
        SkillNameProblem.consecutiveHyphens,
      ]);
      expect(isValidSkillName(combined), isFalse);
    });
  });

  group('normalizeSkillNameToken', () {
    test('converts underscores to hyphens', () {
      expect(normalizeSkillNameToken('skills_lint_setup'), 'skills-lint-setup');
      expect(normalizeSkillNameToken('my_custom_rule'), 'my-custom-rule');
    });

    test('preserves hyphens and lowercases', () {
      expect(normalizeSkillNameToken('skills-lint-setup'), 'skills-lint-setup');
      expect(normalizeSkillNameToken('My-Skill-Name'), 'my-skill-name');
    });

    test('preserves digits and alphanumeric sequences', () {
      expect(normalizeSkillNameToken('v2_api_3'), 'v2-api-3');
      expect(normalizeSkillNameToken('step42_test'), 'step42-test');
    });

    test('deduplicates consecutive hyphens and underscores', () {
      expect(normalizeSkillNameToken('skills___lint---setup'), 'skills-lint-setup');
      expect(normalizeSkillNameToken('foo-_-bar'), 'foo-bar');
    });

    test('strips leading and trailing hyphens and underscores', () {
      expect(normalizeSkillNameToken('---skills-lint---'), 'skills-lint');
      expect(normalizeSkillNameToken('___my_skill___'), 'my-skill');
      expect(normalizeSkillNameToken('-__foo-bar__-'), 'foo-bar');
    });

    test('replaces invalid characters with hyphens', () {
      expect(normalizeSkillNameToken('skill@name#1!'), 'skill-name-1');
      expect(normalizeSkillNameToken('foo.bar baz'), 'foo-bar-baz');
      expect(normalizeSkillNameToken('My_Cool Skill!'), 'my-cool-skill');
      expect(normalizeSkillNameToken('--leading--double--'), 'leading-double');
    });

    test('truncates to maxLength and strips trailing hyphen', () {
      final String longInput = 'a' * 70;
      final trailingHyphenInput = '${'a' * 63}-bbbb';

      final String normalized = normalizeSkillNameToken(longInput);
      final String truncated = normalizeSkillNameToken(trailingHyphenInput);

      expect(normalized.length, 64);
      expect(normalized, 'a' * 64);
      expect(truncated.length, 63);
      expect(truncated, 'a' * 63);
      expect(truncated.endsWith('-'), isFalse);
    });
  });

  group('getNameNode and skillNameOf', () {
    test('getNameNode finds plain and quoted name keys and returns null when absent', () {
      final cases = <(String label, String yamlText, String? expectedValue)>[
        ('plain key', 'name: demo', 'demo'),
        ('double-quoted key', '"name": x', 'x'),
        ('single-quoted key', "'name': x", 'x'),
        ('missing key', 'description: only description', null),
        ('empty map', '{}', null),
      ];

      for (final (String label, String yamlText, String? expectedValue) in cases) {
        final yaml = loadYamlNode(yamlText) as YamlMap;
        expect(getNameNode(yaml)?.value, expectedValue, reason: label);
      }
    });

    for (final (String name, String text) in [
      ('123', '123'),
      ('true', 'true'),
      ('1e3', '1e3'),
      ('0x1f', '0x1f'),
      ("'123'", '123'),
      ('!!int 7', '7'),
      ('!!int "7"', '"7"'),
      ("!!int '7'", "'7'"),
      ('!!bool true', 'true'),
      ('!!float 1e3', '1e3'),
      ('!!str 7', '7'),
      ('!local 7', '7'),
      ('! 7', '7'),
      ('!!int\n  7', '7'),
      ('!!int  # comment\n  7', '7'),
    ]) {
      test('skillNameOf reads name: ${name.replaceAll('\n', r'\n')} as "$text"', () {
        final SkillContext context = createTestSkillContext(
          directory: Directory(p.join('skills', 'my-skill')),
          name: name,
        );

        expect(skillNameOf(getNameNode(context.parsedYaml!)), text);
      });
    }

    test('skillNameOf strips YAML tags from a non-string scalar span', () {
      for (final raw in [
        '!<tag:yaml.org,2002:int> 7',
        '!local 7',
        '! 7',
        '!!int 7',
        '!!int\r\n  # comment\r\n  7',
      ]) {
        final FileSpan span = SourceFile.fromString(raw).span(0);
        expect(skillNameOf(_StubYamlScalar(7, span)), '7', reason: raw);
      }
    });

    test('skillNameOf trims the trailing spaces of a scalar that ends the document', () {
      expect(skillNameOf(loadYamlNode('1e3   ')), '1e3');
    });

    test('skillNameOf returns null for missing or null name', () {
      expect(skillNameOf(null), isNull);
      expect(skillNameOf(getNameNode(loadYamlNode('name:') as YamlMap)), isNull);
    });
  });

  group('renameSkillInFrontmatter', () {
    SkillContext contextFor(String content) => createTestSkillContext(
      directory: Directory(p.join('skills', 'my-skill')),
      rawContent: content,
    );

    test('trims surrounding spaces on a quoted string name', () {
      const content = '---\nname: "  my-skill  "\ndescription: Test\n---\n';
      String? seenName;

      final String result = renameSkillInFrontmatter(contextFor(content), (String currentName) {
        seenName = currentName;
        return 'dart-$currentName';
      });

      expect(seenName, 'my-skill');
      expect(result, '---\nname: dart-my-skill\ndescription: Test\n---\n');
    });

    test(
      'leaves content unchanged when frontmatter or name is missing, malformed, empty, or non-scalar',
      () {
        final cases = <String, String>{
          'no frontmatter': '# Body\n',
          'malformed': '---\nname: [unclosed\n---\n',
          'not a map': '---\n- item\n---\n',
          'missing': '---\ndescription: Test\n---\n',
          'null': '---\nname:\ndescription: Test\n---\n',
          'empty': '---\nname: ""\ndescription: Test\n---\n',
          'blank': '---\nname: "   "\ndescription: Test\n---\n',
          'non-scalar': '---\nname: [a, b]\ndescription: Test\n---\n',
        };

        for (final MapEntry(key: label, value: content) in cases.entries) {
          var called = false;
          final String result = renameSkillInFrontmatter(contextFor(content), (String currentName) {
            called = true;
            return 'dart-$currentName';
          });

          expect(called, isFalse, reason: label);
          expect(result, content, reason: label);
        }
      },
    );

    test('reads numeric and boolean names as written', () {
      for (final (String raw, String renamed) in [
        ('007', 'dart-007'),
        ('1e3', 'dart-1e3'),
        ('True', 'dart-true'),
      ]) {
        final String content = buildFrontmatter(name: raw);
        String? seenName;

        final String result = renameSkillInFrontmatter(contextFor(content), (String currentName) {
          seenName = currentName;
          return renamed;
        });

        expect(seenName, raw, reason: 'name: $raw');
        expect(result, buildFrontmatter(name: renamed), reason: 'name: $raw');
      }
    });

    test('strips YAML tags before renaming tagged names', () {
      for (final (String raw, String untagged, String renamed) in [
        ('!!int 7', '7', 'dart-7'),
        ('!!bool true', 'true', 'dart-true'),
        ('!!float 1e3', '1e3', 'dart-1e3'),
        ('!local 8', '8', 'dart-8'),
      ]) {
        final String content = buildFrontmatter(name: raw);
        String? seenName;

        final String result = renameSkillInFrontmatter(contextFor(content), (String currentName) {
          seenName = currentName;
          return renamed;
        });

        expect(seenName, untagged, reason: 'name: $raw');
        expect(result, buildFrontmatter(name: renamed), reason: 'name: $raw');
      }
    });
  });
}

class _StubYamlScalar implements YamlScalar {
  _StubYamlScalar(this.value, this.span);

  @override
  final dynamic value;

  @override
  final SourceSpan span;

  @override
  ScalarStyle get style => ScalarStyle.PLAIN;
}
