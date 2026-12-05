// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Finds non-Dart script files in the repository outside an explicit table of
/// exceptions.
///
/// Repository tooling, test harnesses, evaluation harnesses, and developer
/// automation are written in Dart so every contributor and CI platform runs
/// them with the Dart SDK alone. Files under `third_party/` are skipped
/// because they are vendored code that this repository does not own.
///
/// Change this rule if the repository adopts another scripting runtime for
/// developer tooling or ships another non-Dart installer asset.
library;

import 'package:path/path.dart' as p;

/// File extensions treated as non-Dart scripts.
const Set<String> scriptExtensions = {
  '.py',
  '.sh',
  '.bash',
  '.zsh',
  '.js',
  '.mjs',
  '.cjs',
  '.ts',
  '.rb',
  '.pl',
  '.ps1',
  '.bat',
  '.cmd',
};

/// The script paths that [checkDartOnlyTooling] reports, each sorted by path.
typedef DartOnlyToolingCheck = ({
  /// Each script file not covered by an exception.
  List<String> unexpected,

  /// Each exception entry that matched no script file.
  List<String> stale,
});

/// Checks repository-relative [paths] with `/` separators for files whose
/// extension is in [scriptExtensions] outside [exceptions].
///
/// Keys in [exceptions] are exact repository-relative file paths or directory
/// prefixes ending in `/`, mapped to the reason each exception exists. Files
/// under `third_party/` are skipped as vendored code.
DartOnlyToolingCheck checkDartOnlyTooling(
  Iterable<String> paths, {
  required Map<String, String> exceptions,
}) {
  final List<String> scripts = [
    for (final String path in paths)
      if (!path.startsWith('third_party/') && _isScriptFile(path)) path,
  ];
  final Set<String> matchedExceptions = {};
  final List<String> unexpected = [];
  for (final path in scripts) {
    var covered = false;
    for (final String exception in exceptions.keys) {
      if (_matchesException(path, exception)) {
        matchedExceptions.add(exception);
        covered = true;
      }
    }
    if (!covered) {
      unexpected.add(path);
    }
  }
  final List<String> stale = [
    for (final String exception in exceptions.keys)
      if (!matchedExceptions.contains(exception)) exception,
  ];
  unexpected.sort();
  stale.sort();
  return (unexpected: unexpected, stale: stale);
}

bool _isScriptFile(String path) => scriptExtensions.contains(p.posix.extension(path).toLowerCase());

bool _matchesException(String path, String exception) =>
    exception.endsWith('/') ? path.startsWith(exception) : path == exception;
