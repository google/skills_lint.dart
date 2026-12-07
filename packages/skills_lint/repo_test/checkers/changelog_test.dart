// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:test/test.dart';

import '../src/changelog.dart';

void main() {
  group('heading check', () {
    test('accepts headings in order with entries under each', () {
      expect(changelogHeadingProblems(['### New rules', '- a', '### Bug fixes', '- b']), isEmpty);
    });
    test('reports an unknown heading', () {
      expect(changelogHeadingProblems(['### Misc', '- a']), [contains('is not one of the')]);
    });
    test('reports an empty unknown heading without also reporting no entries', () {
      expect(changelogHeadingProblems(['### Misc']), [contains('is not one of the')]);
    });
    test('reports a non-### heading without also reporting no entries', () {
      expect(changelogHeadingProblems(['### New rules', '- a', '#### Detail']), [
        contains('is not one of the'),
      ]);
    });
    test('reports headings out of order', () {
      expect(changelogHeadingProblems(['### Bug fixes', '- a', '### New rules', '- b']), [
        contains('out of order'),
      ]);
    });
    test('reports a repeated heading', () {
      expect(changelogHeadingProblems(['### New rules', '- a', '### New rules', '- b']), [
        contains('repeated'),
      ]);
    });
    test('reports an empty heading', () {
      expect(changelogHeadingProblems(['### New rules', '', '### Bug fixes', '- b']), [
        contains('has no entries'),
      ]);
    });
    test('reports an entry before any heading', () {
      expect(changelogHeadingProblems(['- a', '### Bug fixes', '- b']), [
        contains('not under a heading'),
      ]);
    });
  });

  group('released section check', () {
    const base = ['## 1.1.0-wip', '', '- a', '', '## 1.0.0', '', '- b'];
    test('accepts changes to the -wip section', () {
      expect(
        releasedSectionsUnchanged(base, ['## 1.1.0-wip', '', '- c', '', ...base.skip(4)]),
        isTrue,
      );
    });
    test('accepts releasing the -wip section', () {
      expect(releasedSectionsUnchanged(base, ['## 1.1.0', ...base.skip(1)]), isTrue);
    });
    test('accepts a base with no released section', () {
      expect(releasedSectionsUnchanged(['## 1.0.0-wip'], base), isTrue);
    });
    test('reports a changed released line', () {
      expect(releasedSectionsUnchanged(base, [...base.take(6), '- b ']), isFalse);
    });
    test('reports a removed released line', () {
      expect(releasedSectionsUnchanged(base, base.take(6).toList()), isFalse);
    });
  });

  group('bullet collection', () {
    test('joins wrapped lines within a bullet and stops at headings', () {
      expect(
        changelogBullets([
          '### New features',
          '- First line',
          '  continued on second line.',
          '### Bug fixes',
          'Intro paragraph after heading.',
          '- Second entry.',
        ]),
        ['First line continued on second line.', 'Second entry.'],
      );
    });

    test('ignores lines outside bullets', () {
      expect(changelogBullets(['', 'A note before any bullet.', '### Bug fixes', '']), isEmpty);
    });
  });
}
