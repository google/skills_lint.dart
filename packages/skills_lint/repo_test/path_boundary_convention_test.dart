// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Guards the single-anchor path canonicalization boundary in `lib/`.
///
/// Why this matters:
/// - Relative paths are anchored once, where they enter the tool: configuration
///   paths anchor to the configuration file's directory, and CLI or public API
///   paths anchor to the current working directory.
/// - Code behind those boundaries receives absolute paths and does not
///   canonicalize again, so rules and internal helpers stay independent of the
///   working directory.
/// - Pinning the call count for each boundary file ensures that adding a
///   canonicalization point reaches review as an explicit edit to
///   [_boundaryFiles].
///
/// `checkers/canonicalization_calls_test.dart` pins what
/// [findCanonicalizationCalls] reports on inline snippets.
///
/// Revisit this if path anchoring moves to another boundary or another
/// external entry point is added to `lib/`.
library;

import 'package:test/test.dart';

import 'src/canonicalization_calls.dart';
import 'src/models/convention_violation.dart';
import 'src/models/source.dart';
import 'src/source_conventions.dart';

/// Files under `lib/` permitted to call the canonicalization helpers, with the
/// boundary each file owns and its expected call count.
///
/// The count is a tripwire rather than a budget. Anchoring a path at an
/// additional call site is a design decision that should reach review as an
/// explicit edit to this table.
const Map<String, ({int calls, String owns})> _boundaryFiles = {
  'lib/src/path_utils.dart': (
    calls: 2,
    owns: 'implements canonicalizePaths and canonicalizePathOrNull via canonicalizePath',
  ),
  'lib/src/config_parser.dart': (calls: 5, owns: 'anchors paths read from a configuration file'),
  'lib/src/entry_point.dart': (
    calls: 4,
    owns: 'anchors paths supplied by the CLI or an API caller',
  ),
  'lib/src/validation_session.dart': (
    calls: 1,
    owns:
        'funnels path ingestion through _ingestPath, so its other members '
        'compare paths without consulting the working directory',
  ),
};

void main() {
  late List<Source> libSources;

  setUpAll(() {
    libSources = parseDirectories(['lib']);
  });

  test('no file outside a boundary anchors paths', () {
    final List<ConventionViolation> violations = [
      for (final Source source in libSources)
        if (!_boundaryFiles.containsKey(source.path)) ...findCanonicalizationCalls(source),
    ];

    expectNoViolations(
      violations,
      fix:
          'Paths are anchored once, at the boundary where they enter the tool:\n'
          '${_boundaryFiles.entries.map((e) => '  ${e.key}: ${e.value.owns}').join('\n')}\n'
          'Code behind a boundary receives absolute paths. Anchor the path at the '
          'boundary it entered through instead of canonicalizing here.',
    );
  });

  test('each boundary anchors paths only where it declares', () {
    final Map<String, Source> byPath = {
      for (final Source source in libSources) source.path: source,
    };

    for (final MapEntry<String, ({int calls, String owns})> boundary in _boundaryFiles.entries) {
      final Source? source = byPath[boundary.key];
      expect(source, isNotNull, reason: 'Boundary file ${boundary.key} was not found under lib/.');
      final List<ConventionViolation> calls = findCanonicalizationCalls(source!);
      expect(
        calls,
        hasLength(boundary.value.calls),
        reason:
            '${boundary.key} ${boundary.value.owns}.\n'
            'Expected ${boundary.value.calls} canonicalization call(s), found ${calls.length}:\n'
            '${calls.map((v) => v.describe()).join('\n')}\n'
            'Anchor paths at the boundary they entered through rather than adding an '
            'unreviewed canonicalization point.',
      );
    }
  });
}
