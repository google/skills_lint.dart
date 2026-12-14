// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

// Covers the skill-level link helpers shared by check-absolute-paths,
// check-relative-paths, and pub-archive-includes-skill.

import 'dart:io';

import 'package:skills_lint/src/feature/markdown/markdown_links.dart';
import 'package:skills_lint/src/models/skill_context.dart';
import 'package:skills_lint/src/skill_links.dart';
import 'package:test/test.dart';

void main() {
  _defineRewriteAndHelperTests();
}

void _defineRewriteAndHelperTests() {
  group('bodyLinksOf', () {
    test('ignores link syntax inside YAML frontmatter and handles an empty body', () {
      const frontmatterOnly =
          '---\n'
          'name: test-skill\n'
          'description: See [ignored](/abs/in_frontmatter.md)\n'
          '---\n';
      final emptyBodyContext = SkillContext(
        directory: Directory('test-skill'),
        rawContent: frontmatterOnly,
      );
      expect(bodyLinksOf(emptyBodyContext), isEmpty);

      const withBody = '$frontmatterOnly[real](/abs/in_body.md)\n';
      final context = SkillContext(directory: Directory('test-skill'), rawContent: withBody);
      final List<SkillLink> links = bodyLinksOf(context);
      expect(
        [for (final SkillLink l in links) (l.written, l.region.startLine)],
        [('/abs/in_body.md', 5)],
      );
      expect(
        replaceLinkDestinations(withBody, {links.single.link.destination: 'relative.md'}),
        '$frontmatterOnly[real](relative.md)\n',
      );
    });
  });

  group('SkillLink.of', () {
    SkillLink classify(String destination) =>
        SkillLink.of(markdownLinksIn('[a]($destination)\n').single);

    test('classifies Windows paths as absolute even when an escape hides the drive', () {
      for (final destination in [
        r'C:\_dir\file.md',
        r'C:\Users\x.md',
        r'C:\Users\_dir\file.md',
        '/abs/p.md',
      ]) {
        final SkillLink link = classify(destination);
        expect(link, isA<AbsoluteSkillLink>(), reason: destination);
        expect(link.written, destination);
      }
    });

    test('tries the decoded path, then the path as written, for an absolute link', () {
      expect((classify(r'C:\Users\_dir\file.md') as AbsoluteSkillLink).candidatePaths, [
        r'C:\Users_dir\file.md',
        r'C:\Users\_dir\file.md',
      ]);
      expect((classify('/abs/p.md') as AbsoluteSkillLink).candidatePaths, ['/abs/p.md']);
    });

    test('decodes escapes and normalizes separators in relative paths', () {
      expect(
        {
          for (final destination in [r'my\_file.md', r'..\up.md', 'a/./b%20c.md'])
            destination: (classify(destination) as RelativeSkillLink).filePath,
        },
        {r'my\_file.md': 'my_file.md', r'..\up.md': '../up.md', 'a/./b%20c.md': 'a/b c.md'},
      );
    });

    test('keeps dot segments intact in decodedFilePath for segment-by-segment resolution', () {
      for (final destination in [
        'escape_dir/../secret.md#top',
        'escape_dir/../secret.md?v=1',
        // CommonMark unescapes `\.` to `.`, so `\\` is needed for a literal `\`.
        r'escape_dir\\..\secret.md',
        'escape_dir%2F..%2Fsecret.md#top',
      ]) {
        final link = classify(destination) as RelativeSkillLink;
        expect(link.filePath, 'secret.md', reason: destination);
        expect(link.decodedFilePath, 'escape_dir/../secret.md', reason: destination);
      }
    });

    test('classifies URLs, anchors and empty links as external', () {
      for (final destination in ['https://dart.dev', '#steps', '']) {
        expect(classify(destination), isA<ExternalSkillLink>(), reason: destination);
      }
    });
  });

  test('isUrlOrAnchor accepts empty self-links, schemes and anchors, not relative paths', () {
    expect(
      {
        for (final link in ['', 'https://dart.dev', 'mailto:a@b.c', '#steps', 'a.md'])
          link: isUrlOrAnchor(link),
      },
      {'': true, 'https://dart.dev': true, 'mailto:a@b.c': true, '#steps': true, 'a.md': false},
    );
  });

  test('isAbsoluteLink accepts POSIX and Windows absolute paths', () {
    expect(
      [isAbsoluteLink('/a.md'), isAbsoluteLink(r'C:\a.md'), isAbsoluteLink('a.md')],
      [true, true, false],
    );
  });

  test('linkFilePath decodes escapes but keeps unsafe results as written', () {
    expect(
      {
        for (final link in ['my%20file.md', 'x%E9.md', '%2Fetc%2Fpasswd', 'a.md%00b'])
          link: linkFilePath(link),
      },
      {
        'my%20file.md': 'my file.md',
        'x%E9.md': 'x%E9.md',
        '%2Fetc%2Fpasswd': '%2Fetc%2Fpasswd',
        'a.md%00b': 'a.md%00b',
      },
    );
  });
}
