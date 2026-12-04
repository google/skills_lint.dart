// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:skills_lint/skills_lint.dart';
import 'package:skills_lint/src/models/skill_frontmatter.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

void main() {
  group('SkillFrontmatter.find', () {
    test('returns null when content has no frontmatter', () {
      expect(SkillFrontmatter.find(''), isNull);
      expect(SkillFrontmatter.find('# Just markdown\n'), isNull);
      expect(SkillFrontmatter.find('  ---\nname: a\n---\n'), isNull);
      expect(SkillFrontmatter.find('---\n---\n'), isNull);
    });

    test('returns YAML text and exact offsets for LF line endings', () {
      const content = '---\nname: demo\ndescription: A skill.\n---\n# Body\n';
      final FrontmatterBlock? block = SkillFrontmatter.find(content);

      expect(block, isNotNull);
      expect(block!.yaml, equals('name: demo\ndescription: A skill.'));
      expect(block.yamlOffset, equals(4));
      expect(
        content.substring(block.yamlOffset, block.yamlOffset + block.yaml.length),
        equals(block.yaml),
      );
      expect(content.substring(block.bodyOffset), equals('# Body\n'));
    });

    test('returns YAML text and exact offsets for CRLF line endings', () {
      const content = '---\r\nname: demo\r\ndescription: A skill.\r\n---\r\n# Body\r\n';
      final FrontmatterBlock? block = SkillFrontmatter.find(content);

      expect(block, isNotNull);
      expect(block!.yaml, equals('name: demo\r\ndescription: A skill.'));
      expect(block.yamlOffset, equals(5));
      expect(
        content.substring(block.yamlOffset, block.yamlOffset + block.yaml.length),
        equals(block.yaml),
      );
      expect(content.substring(block.bodyOffset), equals('# Body\r\n'));
    });

    test('returns exact offsets for an empty frontmatter block', () {
      const content = '---\n\n---\nBody';
      final FrontmatterBlock? block = SkillFrontmatter.find(content);

      expect(block, isNotNull);
      expect(block!.yaml, isEmpty);
      expect(block.yamlOffset, equals(4));
      expect(
        content.substring(block.yamlOffset, block.yamlOffset + block.yaml.length),
        equals(block.yaml),
      );
      expect(content.substring(block.bodyOffset), equals('Body'));
    });

    test('returns exact yamlOffset when YAML starts with delimiter text', () {
      const content = '---\n---\n---\nBody';
      final FrontmatterBlock? block = SkillFrontmatter.find(content);

      expect(block, isNotNull);
      expect(block!.yaml, equals('---'));
      expect(block.yamlOffset, equals(4));
      expect(
        content.substring(block.yamlOffset, block.yamlOffset + block.yaml.length),
        equals(block.yaml),
      );
      expect(content.substring(block.bodyOffset), equals('Body'));
    });

    test('handles trailing spaces on delimiters and EOF without trailing newline', () {
      const content = '---  \nname: demo\n---  ';
      final FrontmatterBlock? block = SkillFrontmatter.find(content);

      expect(block, isNotNull);
      expect(block!.yaml, equals('name: demo'));
      expect(block.yamlOffset, equals(6));
      expect(
        content.substring(block.yamlOffset, block.yamlOffset + block.yaml.length),
        equals(block.yaml),
      );
      expect(block.bodyOffset, equals(content.length));
    });

    test('matches the same frontmatter text and end offset as SkillContext.skillStartRegex', () {
      const samples = [
        '---\nname: demo\n---\nBody\n',
        '---\r\nname: demo\r\n---\r\nBody',
        '---\n\n---\n',
        '---\nname: demo\n---',
        '# No frontmatter',
        '---\n---\n',
      ];
      for (final sample in samples) {
        final RegExpMatch? match = SkillContext.skillStartRegex.firstMatch(sample);
        final FrontmatterBlock? block = SkillFrontmatter.find(sample);
        if (match == null) {
          expect(block, isNull, reason: 'sample: $sample');
        } else {
          expect(block, isNotNull, reason: 'sample: $sample');
          expect(block!.yaml, equals(match.group(1)), reason: 'sample: $sample');
          expect(block.bodyOffset, equals(match.end), reason: 'sample: $sample');
        }
      }
    });
  });

  group('SkillFrontmatter.parse', () {
    test('returns ParsedFrontmatter with map and offsets for valid frontmatter', () {
      const content = '---\r\nname: demo\r\ndescription: A skill.\r\n---\r\n# Body\r\n';
      final FrontmatterParseResult result = SkillFrontmatter.parse(content);

      expect(result, isA<ParsedFrontmatter>());
      final parsed = result as ParsedFrontmatter;
      expect(parsed.yaml[SkillFrontmatter.keyName], equals('demo'));
      expect(parsed.yaml[SkillFrontmatter.keyDescription], equals('A skill.'));
      expect(parsed.block.yamlOffset, equals(5));
      expect(content.substring(parsed.block.bodyOffset), equals('# Body\r\n'));
    });

    test('returns MissingFrontmatter when there is no frontmatter', () {
      expect(SkillFrontmatter.parse('# No frontmatter\n'), isA<MissingFrontmatter>());
    });

    test('returns NonMapFrontmatter for an empty frontmatter block', () {
      expect(SkillFrontmatter.parse('---\n\n---\n# Body\n'), isA<NonMapFrontmatter>());
    });

    test('returns NonMapFrontmatter for YAML that is not a map', () {
      expect(SkillFrontmatter.parse('---\n- item1\n- item2\n---\n'), isA<NonMapFrontmatter>());
      expect(SkillFrontmatter.parse('---\njust a string\n---\n'), isA<NonMapFrontmatter>());
    });

    test('returns InvalidFrontmatterYaml with the YamlException when YAML does not parse', () {
      final FrontmatterParseResult syntaxResult = SkillFrontmatter.parse(
        '---\nname: [unclosed\n---\n',
      );
      expect(syntaxResult, isA<InvalidFrontmatterYaml>());
      expect((syntaxResult as InvalidFrontmatterYaml).error, isA<YamlException>());

      final FrontmatterParseResult anchorResult = SkillFrontmatter.parse(
        '---\nname: &a demo\ndescription: *a\n---\n',
      );
      expect(anchorResult, isA<InvalidFrontmatterYaml>());
      expect((anchorResult as InvalidFrontmatterYaml).error.message, contains('anchor'));
    });
  });
}
