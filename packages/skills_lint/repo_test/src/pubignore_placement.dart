// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Finds `.pubignore` files that share a directory with a `.gitignore`.
///
/// The pair is a code smell, not always a mistake. Pub reads only the
/// `.pubignore` in such a directory, so a maintainer who adds a pattern to
/// the `.gitignore` there may expect it to keep files out of the package
/// when it does not. A pair that is meant to be there goes on an allowlist.
///
/// Files under `third_party/` are skipped, because they are vendored code
/// that this repository does not own.
library;

import 'package:path/path.dart' as p;

/// Lists each `.pubignore` in [paths] that shares a directory with a
/// `.gitignore`, outside `third_party/`, sorted by path.
///
/// [paths] are repository-relative file paths with `/` separators, such as
/// the output of `git ls-files`.
List<String> pubignoresBesideGitignores(Iterable<String> paths) {
  final Set<String> files = paths.toSet();
  return [
    for (final String path in files.toList()..sort())
      if (p.posix.basename(path) == '.pubignore' &&
          !path.startsWith('third_party/') &&
          files.contains(_siblingOf(path, '.gitignore')))
        path,
  ];
}

String _siblingOf(String path, String name) {
  final String directory = p.posix.dirname(path);
  return directory == '.' ? name : '$directory/$name';
}
