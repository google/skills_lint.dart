// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

// Covers finding Markdown links and rewriting their destinations.

import 'dart:convert';

import 'package:skills_lint/src/feature/markdown/markdown_links.dart';
import 'package:test/test.dart';

void main() {
  _defineMarkdownLinksTests();
  _defineReplaceTests();
}

void _defineMarkdownLinksTests() {
  group('markdownLinksIn', () {
    List<String> targetsIn(String markdown) => [
      for (final MarkdownLink link in markdownLinksIn(markdown)) link.target,
    ];

    test(
      'reads titles, spaces, escapes, Windows paths and nested images, not escaped brackets',
      () {
        expect(
          targetsIn(
            '[a]( a.md "A (guide)" ) [b](b.md \'B\') [c](c.md (C))\n'
            '[d](d\\).md) \\[e](e.md) [![f](f.png)](g.md)\n'
            '[w1](C:\\Users\\dev\\guide.md) [w2](<C:\\Program Files (x86)\\guide.md>)\n',
          ),
          [
            'a.md',
            'b.md',
            'c.md',
            'd).md',
            'f.png',
            'g.md',
            r'C:\Users\dev\guide.md',
            r'C:\Program Files (x86)\guide.md',
          ],
        );
      },
    );

    test('decodes backslash escapes and numeric character references in destinations', () {
      expect(
        targetsIn(
          r'[a](my\_file.md) [b](<a\<1\>.md>) [c](a&#40;1&#x29;.md) [d](a\b.md)'
          '\n'
          '[e](&amp;.md) [f](&#0;.md) [g](a\\\\b.md)\n',
        ),
        ['my_file.md', 'a<1>.md', 'a(1).md', r'a\b.md', '&amp;.md', '\uFFFD.md', r'a\b.md'],
      );
    });

    test('rejects text that is not a valid inline or reference link', () {
      expect(
        targetsIn(
          '[a] (a.md) [b](b c.md) [b2](b\\ c.md) [c](<c\n.md>) [d](d(.md "t") [e]\n\n(e.md) '
          '[f](<f.md>"no-space") [g][undefined]\n',
        ),
        isEmpty,
      );
    });

    test('deactivates outer link brackets when an inner link closes', () {
      expect(
        targetsIn('Text [outer [inner](inner.md)](outer.md) and ![img [inner](a.md)](pic.png)\n'),
        ['inner.md', 'a.md', 'pic.png'],
      );
    });

    test('resolves full, collapsed and shortcut reference links and images', () {
      const markdown =
          'See [the guide][Guide], [API\n  Ref][], [shortcut], [fallback](unclosed, '
          'and ![logo][img].\n'
          '\n'
          '[guide]: <my guide.md> "Guide"\n'
          '[api ref]:\n'
          '  docs/api(v2).md\n'
          '  "API"\n'
          '[SHORTCUT]: quick.md\n'
          '[fallback]: fallback.md\n'
          '[img]: assets/logo.png\n'
          '[unused]: not_referenced.md\n';
      expect(targetsIn(markdown), [
        'my guide.md',
        'docs/api(v2).md',
        'quick.md',
        'fallback.md',
        'assets/logo.png',
      ]);
    });

    test('uses the first definition when a reference label is defined twice', () {
      const markdown =
          '[ref]: first.md\n'
          '[REF]: second.md\n'
          '\n'
          'See [ref].\n';
      expect(targetsIn(markdown), ['first.md']);
    });

    test('does not treat a line with trailing non-title text as a reference definition', () {
      const markdown = '[Note]: see [guide](guide.md)\n';
      expect(targetsIn(markdown), ['guide.md']);
    });

    test('reads a definition-like line after paragraph text as text', () {
      expect(targetsIn('See [ref].\n[ref]: a.md\n'), isEmpty);
    });

    test('does not treat [foo] in [foo][undefined] as a shortcut link, and scans after it', () {
      const markdown =
          '[foo]: foo.md\n'
          '\n'
          '[foo][undefined](inline.md)\n';
      expect(targetsIn(markdown), ['inline.md']);
    });

    test('ends a code span, link text and a destination at a blank line', () {
      expect(
        targetsIn(
          'Press the ` key.\n\n[a](a.md) then `x`.\n'
          '[b\n\nc](c.md)\n'
          '[d](<d\n\n.md>)\n',
        ),
        ['a.md'],
      );
    });

    test('ends a code span at the end of a heading, list item or quoted paragraph', () {
      expect(
        targetsIn(
          '# The ` key\n[a](a.md) then `x`\n'
          '- the ` key\n- [b](b.md) then `x`\n'
          '> a `\n>\n> [c](c.md) `\n',
        ),
        ['a.md', 'b.md', 'c.md'],
      );
    });

    test('handles fenced code and ATX headings on a list item marker line', () {
      const markdown =
          '- ```dart\n'
          '  // [in_fence](ignored.md)\n'
          '  ```\n'
          '  [after_fence](real1.md)\n'
          '- # Heading with `unclosed\n'
          '  [after_heading](real2.md) `tick`\n';
      expect(targetsIn(markdown), ['real1.md', 'real2.md']);
    });

    test('tracks nested list items and blockquotes in outer-to-inner container order', () {
      const markdown =
          '10. > ```markdown\n'
          '    > [in_quoted_fence](/abs/ignored1.md)\n'
          '    > ```\n'
          '\n'
          '- Outer step\n'
          '\n'
          '  > [!NOTE]\n'
          '  > Important note.\n'
          '\n'
          '    [still_in_list](found1.md)\n';
      expect(targetsIn(markdown), ['found1.md']);
    });

    test('does not interrupt open paragraphs on empty or non-1 ordered list markers', () {
      const markdown =
          'Run `tool --step\n'
          '2. verify` and do not write `[bad](/abs/ignored.md)`.\n'
          '\n'
          'See [Section\n'
          '2. Configuration](config.md) and [item\n'
          '*\n'
          '](star.md).\n'
          '\n'
          '1. Press the ` key.\n'
          '2. See [step2](step2.md) and `x`.\n'
          '3. ```dart\n'
          '   // [in_fence](/abs/ignored2.md)\n'
          '   ```\n'
          '\n'
          '> Run `tool\n'
          'with arg\n'
          '> end` and do not write `[bad](/abs/ignored3.md)`.\n'
          '\n'
          '- Step one\n'
          'continues lazily here.\n'
          '\n'
          '    [in_step_one](step_one.md)\n';
      expect(targetsIn(markdown), ['config.md', 'star.md', 'step2.md', 'step_one.md']);
    });

    test('ends an unclosed fence when its list item ends', () {
      const markdown =
          '- ```dart\n'
          '  void main() {}\n'
          '- See [sibling](sibling.md)\n'
          '\n'
          '- ```dart\n'
          '  int x = 1;\n'
          '```\n'
          '  [in_top_level_fence](/abs/ignored1.md)\n'
          '```\n';
      expect(targetsIn(markdown), ['sibling.md']);
    });

    test('preserves outer list indentation after a nested list ends', () {
      const markdown =
          '- Outer step\n'
          '  - Nested note\n'
          '\n'
          '  Outer continuation.\n'
          '\n'
          '    [outer_link](outer.md)\n';
      expect(targetsIn(markdown), ['outer.md']);
    });

    test('ends a paragraph at a blank line with a carriage return', () {
      expect(targetsIn('[a\r\n\r\nb](b.md) `x\r\n \r\n[c](c.md)`\r\n'), ['c.md']);
    });

    test('keeps a code span that never closes as text', () {
      expect(targetsIn('A ``tick` then [a](a.md)\n'), ['a.md']);
    });

    test('computes 1-based line and column regions after the start offset', () {
      const markdown =
          '[x](x.md)\n\n\n\nSee [a](<my a.md>) and\n![logo][img].\n\n[img]: logo.png\n';
      final List<MarkdownLink> links = markdownLinksIn(markdown, start: 13);
      expect(
        [
          for (final MarkdownLink l in links)
            (
              l.target,
              l.region.startLine,
              l.region.startColumn,
              l.region.endLine,
              l.region.endColumn,
            ),
        ],
        [('my a.md', 5, 5, 5, 19), ('logo.png', 6, 1, 6, 13)],
      );
    });

    test('reads a fenced block to the end when it never closes', () {
      expect(targetsIn('[a](a.md)\n```\n[b](b.md)\n'), ['a.md']);
    });

    test('ends a fenced block only at a closing fence as long as the opening one', () {
      expect(targetsIn('````\n```\n[a](a.md)\n````\n[b](b.md)\n'), ['b.md']);
    });

    test('skips a fenced block inside a blockquote and resumes when the quote ends', () {
      expect(targetsIn('> ```\n> [a](a.md)\n\n[b](b.md)\n'), ['b.md']);
    });

    test('reads a backtick line with a closing backtick as a code span, not a fence', () {
      expect(targetsIn('```a``` [a](a.md)\n'), ['a.md']);
    });

    test('skips indented code blocks', () {
      expect(targetsIn('    [a](a.md)\n\n    [b](b.md)\n[c](c.md)\n'), ['c.md']);
    });

    test('reads an indented line that continues a paragraph as text', () {
      expect(targetsIn('Text\n    [a](a.md)\n'), ['a.md']);
    });
  });
}

void _defineReplaceTests() {
  group('replaceLinkDestinations', () {
    test('rewrites inline and shared reference definitions in source order, wrapping spaces', () {
      const input =
          '[top]: /abs/top_link.md "Top"\n'
          '\n'
          'See [first][top], [inline](/abs/plain.md "Title"), and [second][top].\n'
          'Also see [bottom] and [keep](/abs/keep.md).\n'
          '\n'
          '[bottom]: /abs/a(b).md\n'
          '[unused]: /abs/unused.md\n';
      const replacementsByTarget = {
        '/abs/top_link.md': '../my file.md',
        '/abs/plain.md': '../plain.md',
        '/abs/a(b).md': '../a(b).md',
      };
      final String rewritten = replaceLinkDestinations(input, {
        for (final MarkdownLink link in markdownLinksIn(input))
          if (replacementsByTarget[link.target] case final String replacement)
            link.destination: replacement,
      });
      expect(
        rewritten,
        '[top]: <../my file.md> "Top"\n'
        '\n'
        'See [first][top], [inline](../plain.md "Title"), and [second][top].\n'
        'Also see [bottom] and [keep](/abs/keep.md).\n'
        '\n'
        '[bottom]: <../a(b).md>\n'
        '[unused]: /abs/unused.md\n',
      );
      expect(
        [for (final MarkdownLink link in markdownLinksIn(rewritten)) link.target],
        ['../my file.md', '../plain.md', '../my file.md', '../a(b).md', '/abs/keep.md'],
      );
    });

    test(
      'writes file names with parentheses, brackets, spaces or backslashes so they read back as written',
      () {
        const names = [
          'a)b.md',
          'a(b).md',
          'a<b>.md',
          '<a.md',
          'my file.md',
          'a\nb.md',
          r'a\b.md',
          r'a\_b.md',
          'a&b.md',
        ];
        for (final name in names) {
          final String rewritten = _replaceEveryDestination(name);
          expect(
            [
              // Line endings are percent-encoded.
              for (final MarkdownLink link in markdownLinksIn(rewritten))
                Uri.decodeComponent(link.target),
            ],
            ['../$name', '../$name'],
            reason: 'name: ${jsonEncode(name)}, rewritten: ${jsonEncode(rewritten)}',
          );
        }
      },
    );
  });
}

/// A bare destination and an angle-bracketed one, both replaced with
/// `../[name]`.
String _replaceEveryDestination(String name) {
  const input = '[bare](/abs/old.md) and [enclosed](</abs/old file.md>)\n';
  return replaceLinkDestinations(input, {
    for (final MarkdownLink link in markdownLinksIn(input)) link.destination: '../$name',
  });
}
