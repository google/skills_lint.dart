// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Guards the single-anchor path canonicalization boundary in `lib/`.
///
/// Why this matters:
/// - Relative paths are anchored once, where they enter the tool: configuration
///   paths anchor to the configuration file's directory, and CLI or public API
///   paths anchor to the current working directory.
/// - Code behind those ingest boundaries receives absolute paths; a separate
///   table ([_documentedInternalAnchors]) pins documented `package:path`
///   (`absolute`, `current`) and `FileSystemEntity.absolute` references in
///   internal files that format output or defensively anchor direct API inputs,
///   so no unreviewed file anchors through those APIs.
/// - Pinning the call count for each listed file ensures that adding a
///   canonicalization point reaches review as an explicit edit to
///   [_ingestBoundaries] or [_documentedInternalAnchors].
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

/// Ingest boundary files under `lib/` (plus `lib/src/path_utils.dart`, which
/// defines the canonicalization helpers) permitted to anchor paths where they
/// enter the tool, with the role each file owns and its expected call count.
///
/// The count is a tripwire rather than a budget. Anchoring a path at an
/// additional call site is a design decision that should reach review as an
/// explicit edit to this table.
const Map<String, ({int calls, String owns})> _ingestBoundaries = {
  'lib/src/path_utils.dart': (
    calls: 2,
    owns: 'implements canonicalizePaths and canonicalizePathOrNull via canonicalizePath',
  ),
  'lib/src/config_parser.dart': (calls: 6, owns: 'anchors paths read from a configuration file'),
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

/// Internal files behind the ingest boundaries that anchor or format a path
/// for a documented reason (output formatting or defensive anchoring for direct
/// API callers passing unanchored `Directory` or `SkillContext` values), with
/// each file's reason and expected call count.
const Map<String, ({int calls, String owns})> _documentedInternalAnchors = {
  'lib/src/models/config_location.dart': (
    calls: 1,
    owns:
        'shows an absolute configuration file path relative to the working directory '
        'in configuration diagnostics',
  ),
  'lib/src/models/sarif/sarif_serializer.dart': (
    calls: 2,
    owns: 'normalizes error and root paths to compute relative SARIF %SRCROOT% URIs',
  ),
  'lib/src/pub_archive_loader.dart': (
    calls: 1,
    owns:
        'resolves skillDirectory to an absolute path before walking parent directories '
        'for pubspec.yaml when callers pass a relative Directory directly',
  ),
  'lib/src/rules/relative_paths_rule.dart': (
    calls: 2,
    owns:
        'resolves relative Markdown links against context.directory for callers '
        'that pass an unanchored SkillContext directly',
  ),
  'lib/src/rules/pub_archive_includes_skill_rule.dart': (
    calls: 1,
    owns:
        'resolves context.directory to an absolute path when checking <packageRoot>/skills/ '
        'and computing archive-relative paths for callers that pass an unanchored SkillContext',
  ),
  'lib/src/rules/published_skill_name_rule.dart': (
    calls: 2,
    owns:
        'resolves startDirectory to an absolute path for cache keys and parent-directory '
        'pubspec.yaml discovery for callers that pass an unanchored Directory directly',
  ),
};

void main() {
  late List<Source> libSources;

  setUpAll(() {
    libSources = parseDirectories(['lib']);
  });

  test('no unlisted file anchors paths', () {
    final List<ConventionViolation> violations = [
      for (final Source source in libSources)
        if (!_ingestBoundaries.containsKey(source.path) &&
            !_documentedInternalAnchors.containsKey(source.path))
          ...findCanonicalizationCalls(source),
    ];

    expectNoViolations(
      violations,
      fix:
          'Paths are anchored once, at the boundary where they enter the tool:\n'
          '${_ingestBoundaries.entries.map((e) => '  ${e.key}: ${e.value.owns}').join('\n')}\n'
          'Code behind a boundary receives absolute paths. Anchor the path at the '
          'boundary it entered through instead of anchoring it here.',
    );
  });

  test('each listed file anchors paths only where it declares', () {
    final Set<String> overlap = _ingestBoundaries.keys.toSet().intersection(
      _documentedInternalAnchors.keys.toSet(),
    );
    expect(
      overlap,
      isEmpty,
      reason:
          'List each file in either _ingestBoundaries or _documentedInternalAnchors, not both:\n'
          '${overlap.join('\n')}',
    );

    final Map<String, Source> byPath = {
      for (final Source source in libSources) source.path: source,
    };

    void checkTable(String tableName, Map<String, ({int calls, String owns})> table) {
      for (final MapEntry<String, ({int calls, String owns})> entry in table.entries) {
        final Source? source = byPath[entry.key];
        expect(source, isNotNull, reason: 'Listed file ${entry.key} was not found under lib/.');
        final List<ConventionViolation> calls = findCanonicalizationCalls(source!);
        expect(
          calls,
          hasLength(entry.value.calls),
          reason:
              '${entry.key} ${entry.value.owns}.\n'
              'Expected ${entry.value.calls} anchoring reference(s), found ${calls.length}:\n'
              '${calls.map((v) => v.describe()).join('\n')}\n'
              'Move unintended references to the boundary where paths enter the tool, or '
              'update $tableName in repo_test/path_boundary_convention_test.dart '
              'if the count for ${entry.key} legitimately changed.',
        );
      }
    }

    checkTable('_ingestBoundaries', _ingestBoundaries);
    checkTable('_documentedInternalAnchors', _documentedInternalAnchors);
  });
}
