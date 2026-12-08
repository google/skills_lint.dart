// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Each `.pubignore` that shares a directory with a `.gitignore` is listed in
/// [_intendedPairs].
///
/// See `src/pubignore_placement.dart` for why. The scan sees only files that
/// git lists, so it misses a `.pubignore` that a `.gitignore` hides from git.
library;

import 'package:test/test.dart';

import 'src/git_files.dart';
import 'src/pubignore_placement.dart';
import 'src/repo_paths.dart';

/// Each `.pubignore` that shares a directory with a `.gitignore` on purpose,
/// mapped to the reason. Add an entry only with a reason.
const Map<String, String> _intendedPairs = {};

void main() {
  group('.pubignore beside .gitignore', () {
    late final PubignorePlacement placement;

    setUpAll(() async {
      final List<String> paths = await gitListedFiles(repoRoot);
      expect(
        paths,
        contains('packages/skills_lint/pubspec.yaml'),
        reason: 'git ls-files listed no package, so the check would pass on no files.',
      );
      placement = checkPubignorePlacement(paths, intendedPairs: _intendedPairs);
    });

    test('appears only as an intended pair', () {
      expect(
        placement.unexpected,
        isEmpty,
        reason:
            'When publishing, pub reads only the .pubignore in each directory above, not the '
            '.gitignore beside it, so files git ignores there may get published. If git and pub need different rules there, add the '
            '.pubignore to _intendedPairs in repo_test/pubignore_convention_test.dart with the '
            'reason. Otherwise merge the patterns into one file, or move the .pubignore into '
            'the subdirectory that needs it.',
      );
    });

    test('lists no intended pair that is gone', () {
      expect(placement.stale, isEmpty, reason: 'Remove these entries from _intendedPairs.');
    });
  });
}
