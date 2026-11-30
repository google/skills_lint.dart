// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Detector for `.pubignore` files that hide git ignore rules from pub or
/// exclude files from a whole package.
///
/// Pub reads a `.pubignore` instead of the `.gitignore` in the same
/// directory, not on top of it. A `.gitignore` in a parent directory, such
/// as the repository root, still applies. A `.gitignore` next to a
/// `.pubignore` looks as if it keeps files out of the published package, but
/// pub never reads it. For example, pub would never read a `.gitignore`
/// added to `skills/` beside `skills/.pubignore`.
///
/// A `.pubignore` at a package root is a style rule: it applies to the whole
/// package and invites broad exclusions. A package should ship its tests,
/// examples and docs, so the few files that must stay out are listed in a
/// `.pubignore` inside the directory that holds them.
///
/// Files under `third_party/` are skipped, because they are vendored code
/// that this repository does not own.
///
/// Change this rule if pub starts to read both files in one directory, if a
/// package must leave out one of its own top-level files, or if a package
/// must leave out files from so many top-level directories that one
/// `.pubignore` per directory is harder to follow than one at the root.
library;

import 'package:path/path.dart' as p;

import 'models/convention_violation.dart';

/// Reports each `.pubignore` in [paths] that shares a directory with a
/// `.gitignore` or a `pubspec.yaml`, outside `third_party/`.
///
/// [paths] are repository-relative file paths with `/` separators, such as
/// the output of `git ls-files`.
List<ConventionViolation> findMisplacedPubignores(Iterable<String> paths) {
  final Set<String> files = paths.toSet();
  return [
    for (final String path in files.toList()..sort())
      if (p.posix.basename(path) == '.pubignore' && !path.startsWith('third_party/'))
        for (final (String sibling, String problem) in _siblingProblems)
          if (files.contains(_siblingOf(path, sibling))) ConventionViolation(path, 1, problem),
  ];
}

/// Each file that must not share a directory with a `.pubignore`, and what
/// goes wrong when it does.
const List<(String, String)> _siblingProblems = [
  (
    '.gitignore',
    'shares a directory with a .gitignore, which pub does not read while this .pubignore exists',
  ),
  (
    'pubspec.yaml',
    'is at a package root, where it applies to the whole package. Put a .pubignore in the '
        'subdirectory that holds the files instead',
  ),
];

String _siblingOf(String path, String name) {
  final String directory = p.posix.dirname(path);
  return directory == '.' ? name : '$directory/$name';
}
