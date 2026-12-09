// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:test/test.dart';

import '../src/release_versions.dart';

void main() {
  group('newestRelease', () {
    test('skips -wip and other prerelease headings', () {
      expect(newestRelease('## 1.1.0-wip\n\n## 1.0.0-dev.1\n\n- a\n\n## 0.9.0\n\n- b\n'), '0.9.0');
    });
    test('skips the -wip version of a build', () {
      expect(newestRelease('## 1.0.0+1-wip\n\n## 1.0.0\n\n- a\n'), '1.0.0');
    });
    test('reads a release with a build number and Windows line endings', () {
      expect(newestRelease('## 1.0.0+1\r\n\r\n- a\r\n'), '1.0.0+1');
    });
    test('is null without a release heading', () {
      expect(newestRelease('## 0.1.0-wip\n\n- a\n'), isNull);
    });
  });

  group('readmeVersions', () {
    test('reads each install line, including one with a trailing comment', () {
      const readme =
          '  skills_lint: ^1.0.0\n'
          '  skills_lint: ^0.5.0 # older pin\n'
          'VERSION="1.0.0"  # the release\n'
          '  skills: ^1.0.0\n';
      final [RegExp pin, RegExp download] = installVersionLines;
      expect(readmeVersions(readme, pin), ['1.0.0', '0.5.0']);
      expect(readmeVersions(readme, download), ['1.0.0']);
    });
  });
}
