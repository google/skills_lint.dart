// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Enforces the repository-wide Dart-only tooling policy from
/// `architecture_overview.md`.
///
/// Why this matters:
/// - Developer tooling, test harnesses, evaluation harnesses, and automation
///   stay authored in Dart so every contributor and CI platform runs them with
///   the Dart SDK alone, without installing Python, Node, Ruby, or shell
///   toolchains.
/// - Listing files with `git ls-files --cached --others --exclude-standard`
///   catches untracked scripts before they are committed.
/// - Checking that every entry in [_exceptions] matches a script file prevents
///   stale exemptions from lingering after a file is removed.
///
/// `checkers/dart_only_tooling_test.dart` pins what [checkDartOnlyTooling]
/// reports on inline path lists.
///
/// Revisit this if the repository adopts another scripting runtime for
/// developer tooling or ships another non-Dart installer asset.
library;

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'src/dart_only_tooling.dart';
import 'src/git_files.dart';
import 'src/repo_paths.dart';

/// Repository-relative paths or directory prefixes (ending in `/`) permitted
/// to hold script files, mapped to the reason each exception exists.
///
/// Vendored files under `third_party/` are excluded in
/// `src/dart_only_tooling.dart` because they are third-party content rather
/// than repository tooling.
const Map<String, String> _exceptions = {
  'Formula/skills_lint.rb':
      'Homebrew formulae are written in Ruby (https://docs.brew.sh/Formula-Cookbook), '
      'so this file and its template release/templates/skills_lint.rb.tmpl cannot be Dart. '
      'The formula installs the released executables and is not repository tooling; Dart in '
      'release/ generates it from the template (see RELEASING.md#homebrew-formula). '
      'The exception covers no other Ruby file.',
  'packages/skills_lint/scripts/install.sh':
      'Shipped GitHub Release asset that lets Linux and macOS users and CI runners without '
      'the Dart SDK on PATH download, verify, and install the prebuilt binary '
      '(see README.md and RELEASING.md#expectations). The exception covers no other shell script.',
  'packages/skills_lint/benchmark/sample_skills/':
      'Benchmark sample skill fixtures that are skill content, not repository tooling.',
};

void main() {
  group('Dart-only tooling policy', () {
    late final DartOnlyToolingCheck result;

    setUpAll(() async {
      final List<String> paths = await gitListedFiles(repoRoot);
      expect(
        paths,
        contains('packages/skills_lint/pubspec.yaml'),
        reason: 'git ls-files listed no package, so the check would pass on no files.',
      );
      result = checkDartOnlyTooling(
        paths,
        exceptions: _exceptions,
        readFirstLine: (String path) => readShebangLine(p.joinAll([repoRoot, ...path.split('/')])),
      );
    });

    test('repository holds no non-Dart script files outside the documented exceptions', () {
      expect(
        result.unexpected,
        isEmpty,
        reason:
            'Repository tooling and automation must be authored in Dart. Rewrite these script '
            'files in Dart or remove them:\n'
            '${result.unexpected.join('\n')}',
      );
    });

    test('every exception in the Dart-only tooling table matches at least one script file', () {
      expect(
        result.stale,
        isEmpty,
        reason:
            'Remove these entries from _exceptions in '
            'repo_test/dart_only_tooling_convention_test.dart because they match no script '
            'file:\n'
            '${result.stale.join('\n')}',
      );
    });
  });
}
