// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'src/leading_returns.dart';
import 'src/models/convention_violation.dart';
import 'src/models/source.dart';
import 'src/source_conventions.dart';

/// Checks the style guide's "No leading Returns" rule: no `///` block's first
/// line starts with "Returns".
///
/// Effective Dart allows a leading "Returns", but this repo asks for a noun
/// phrase or a third-person verb so the summary says what a member is or
/// does. A later paragraph may still start with "Returns".
///
/// Only `lib/`, `release/lib/` and `repo_test/` are scanned, the scope that
/// issue #146 set. `bin/`, `benchmark/` and `test/` still have leading
/// "Returns"; add each directory here once it is fixed. `third_party/` is
/// vendored and keeps its upstream wording. Drop the rule if the style
/// guide's bullet changes.
///
/// `leading_returns_test.dart` in `checkers/` pins what the detector reports.
void main() {
  late List<Source> sources;

  setUpAll(() {
    sources = parseDirectories(
      _scannedDirectories,
    ).where((source) => !p.split(source.path).contains('third_party')).toList();
  });

  test('no doc comment starts with "Returns"', () {
    final List<ConventionViolation> violations = [
      for (final Source source in sources) ...findLeadingReturns(source),
    ];
    expectNoViolations(violations, fix: _fix);
  });
}

const List<String> _scannedDirectories = ['lib', '../../release/lib', 'repo_test'];

const String _fix =
    'Start the doc comment with a noun phrase that names the result, or with a '
    'third-person verb that says what the member does ("Parses", "Finds"). See '
    '"No leading Returns" in documentation/knowledge/style_guide.md.';
