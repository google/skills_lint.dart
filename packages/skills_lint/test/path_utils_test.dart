// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:skills_lint/src/path_utils.dart';
import 'package:test/test.dart';

void main() {
  group('isAtOrWithin', () {
    final String root = p.join(p.separator, 'pkg', 'skills', 'my-skill');

    test('is true for the directory itself and for paths under it', () {
      expect(isAtOrWithin(root, root), isTrue);
      expect(isAtOrWithin(root, p.join(root, 'references', 'a.md')), isTrue);
    });

    test('is false for a parent, a sibling and a name that only shares a prefix', () {
      expect(isAtOrWithin(root, p.dirname(root)), isFalse);
      expect(isAtOrWithin(root, p.join(p.dirname(root), 'other-skill')), isFalse);
      expect(isAtOrWithin(root, '$root-old'), isFalse);
    });
  });

  group('expandPath', () {
    test('expands tilde at start of path when HOME environment is available', () {
      final String? home = Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
      const rawPath = '~/some/path';

      final String result = expandPath(rawPath);

      if (home != null) {
        expect(result, equals(p.join(home, 'some/path')));
      } else {
        expect(result, equals(rawPath));
      }
    });

    test('does not expand tilde when present elsewhere in the path', () {
      const rawPath = 'some/~/path';

      final String result = expandPath(rawPath);

      expect(result, equals(rawPath));
    });

    test('returns standard relative and absolute paths unchanged', () {
      expect(expandPath('some/path'), equals('some/path'));
      expect(expandPath('/absolute/path'), equals('/absolute/path'));
    });
  });

  group('canonicalizePath boundary contract', () {
    test('anchors relative path to baseDirectory and normalizes', () {
      final String baseDir = p.normalize(p.absolute('some/base/dir'));
      const relativePath = 'skills/valid';

      final String result = canonicalizePath(relativePath, baseDirectory: baseDir);

      expect(result, equals(p.join(baseDir, 'skills', 'valid')));
    });

    test('collapses relative parent and current directory segments', () {
      final String baseDir = p.normalize(p.absolute('some/base/dir'));
      const relativePathWithDots = './skills/../skills/valid';

      final String result = canonicalizePath(relativePathWithDots, baseDirectory: baseDir);

      expect(result, equals(p.join(baseDir, 'skills', 'valid')));
    });

    test('preserves already absolute path without prepending baseDirectory', () {
      final String baseDir = p.normalize(p.absolute('some/base/dir'));
      final String absolutePath = p.normalize(p.absolute('other/root/path'));

      final String result = canonicalizePath(absolutePath, baseDirectory: baseDir);

      expect(result, equals(absolutePath));
    });

    test('expands tilde and normalizes without prepending baseDirectory', () {
      final String baseDir = p.normalize(p.absolute('some/base/dir'));
      final String? home = Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];

      if (home != null) {
        expect(
          canonicalizePath('~/my-skills', baseDirectory: baseDir),
          equals(p.normalize(p.join(home, 'my-skills'))),
        );
        expect(canonicalizePath('~', baseDirectory: baseDir), equals(p.normalize(home)));
      }
    });

    test('is idempotent when canonicalizing already canonical paths', () {
      final String baseDir1 = p.normalize(p.absolute('base/dir/one'));
      final String baseDir2 = p.normalize(p.absolute('base/dir/two'));
      const relativePath = 'nested/skill';

      final String firstPass = canonicalizePath(relativePath, baseDirectory: baseDir1);
      final String secondPass = canonicalizePath(firstPass, baseDirectory: baseDir2);

      expect(secondPass, equals(firstPass));
      expect(secondPass, equals(p.join(baseDir1, 'nested', 'skill')));
    });
  });
}
