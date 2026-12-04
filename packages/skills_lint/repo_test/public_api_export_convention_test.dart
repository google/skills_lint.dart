// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Every `export` in `lib/skills_lint.dart` has a `show` list and no `hide`
/// list.
///
/// Why this matters:
/// - `lib/skills_lint.dart` is the public API of the package. A package that
///   depends on skills_lint breaks when a public name changes or goes away,
///   so each public name is a promise to keep.
/// - An export with no `show` list makes every public top-level declaration
///   added to the exported file public, with no change to
///   `lib/skills_lint.dart` for a reviewer to see.
/// - With `show` lists, a declaration is public only when a line in
///   `lib/skills_lint.dart` names it.
///
/// `checkers/public_api_exports_test.dart` pins what the detector reports.
///
/// Revisit this if another check compares the package's public names with a
/// committed list, which would catch an unplanned public name without the
/// `show` lists.
library;

import 'package:test/test.dart';

import 'src/models/source.dart';
import 'src/public_api_exports.dart';
import 'src/source_conventions.dart';

void main() {
  test('every export in $_publicLibrary has a show list and no hide list', () {
    final Source library = parseDirectories(const ['lib']).singleWhere(
      (source) => source.path == _publicLibrary,
      orElse: () => fail(
        '$_publicLibrary does not exist, so its exports were not checked. If the '
        'public library moved, set _publicLibrary in this test to its path.',
      ),
    );
    expectNoViolations(findExportsWithHideOrNoShow(library), fix: _fix);
  });
}

/// The library that packages depending on skills_lint import, as a
/// package-relative path with `/` separators.
const String _publicLibrary = 'lib/skills_lint.dart';

const String _fix =
    'Give the directive a `show` list that names each declaration that is part of '
    'the public API, and remove any `hide` list. Export each name from the file '
    'that declares it.';
