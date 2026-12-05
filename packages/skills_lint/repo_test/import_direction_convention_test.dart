// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Enforces the import-direction boundaries and layer purity rules in
/// `architecture_overview.md`.
///
/// Why this matters:
/// - Circular imports tangle subsystems so neither library can be understood or
///   tested in isolation.
/// - Rules, models, and the validation engine are pure analysis layers. Pulling
///   CLI orchestration, configuration loading, reporters, file writing, or
///   ignore storage into them breaks determinism and violates the boundaries in
///   `architecture_overview.md`.
/// - Terminal streams, environment variables, and subprocess execution belong
///   only to explicit boundary files under `lib/`, so helpers, fix planners,
///   and rules cannot print to the terminal or read process state directly.
///
/// `checkers/import_direction_test.dart` pins what each detector reports on
/// inline snippets.
///
/// Revisit this if subsystems move to new directories or `architecture_overview.md`
/// changes which layers may depend on one another.
library;

import 'package:test/test.dart';

import 'src/dart_directives.dart';
import 'src/import_direction.dart';
import 'src/models/convention_violation.dart';
import 'src/models/source.dart';
import 'src/package_directories.dart';
import 'src/source_conventions.dart';

const DartPackage _package = DartPackage(name: 'skills_lint', srcRoot: 'lib/src');

/// Forbidden dependency rows, each citing the `architecture_overview.md` rule
/// it enforces.
const List<ForbiddenImportRule> _forbiddenImportRules = [
  ForbiddenImportRule(
    sources: PathMatcher(prefixes: ['lib/src/rules/']),
    forbiddenTargets: PathMatcher(
      files: {
        'lib/src/cli_options.dart',
        'lib/src/entry_point.dart',
        'lib/src/validation_session.dart',
        'lib/src/config_parser.dart',
        'lib/src/reporters/reporter.dart',
        'lib/src/reporters/text_reporter.dart',
        'lib/src/reporters/json_reporter.dart',
        'lib/src/reporters/sarif_reporter.dart',
        'lib/src/skill_writer.dart',
        'lib/src/skills_ignores_storage.dart',
      },
    ),
    scope: ImportScope.closure,
    architectureRule:
        'Rejected Anti-Patterns ("Leaking CLI or Process State into Rules" and '
        '"In-Place File Mutations Inside Rules"): rules must never inspect '
        'command-line arguments, environment variables, or global process state, '
        'and must never perform raw disk writes, delete files, or execute subprocesses',
  ),
  ForbiddenImportRule(
    sources: PathMatcher(
      files: {
        'lib/src/validator.dart',
        'lib/src/rule_registry.dart',
        'lib/src/skill_fixer.dart',
        'lib/src/fixable_rule.dart',
      },
    ),
    forbiddenTargets: PathMatcher(
      files: {
        'lib/src/cli_options.dart',
        'lib/src/entry_point.dart',
        'lib/src/validation_session.dart',
        'lib/src/reporters/reporter.dart',
        'lib/src/reporters/text_reporter.dart',
        'lib/src/reporters/json_reporter.dart',
        'lib/src/reporters/sarif_reporter.dart',
      },
    ),
    scope: ImportScope.closure,
    architectureRule:
        'Stateless Validation Engine ("Purity & Isolation") and Pattern 1: '
        'operates as a pure analysis unit without side effects, remaining '
        'decoupled from CLI arguments, terminal I/O, or session orchestration',
  ),
  ForbiddenImportRule(
    sources: PathMatcher(prefixes: ['lib/src/models/']),
    forbiddenTargets: PathMatcher(
      files: {
        'lib/src/cli_options.dart',
        'lib/src/entry_point.dart',
        'lib/src/validation_session.dart',
        'lib/src/validator.dart',
        'lib/src/rule_registry.dart',
      },
      prefixes: ['lib/src/rules/', 'lib/src/reporters/'],
    ),
    scope: ImportScope.direct,
    architectureRule:
        'Pattern 1 (Separation of Validation from Orchestration): '
        'files under lib/src/models/ do not directly import validation, rules, reporters, or orchestration',
  ),
  ForbiddenImportRule(
    sources: PathMatcher(prefixes: ['lib/src/skill_name/']),
    forbiddenTargets: PathMatcher(prefixes: ['lib/src/rules/']),
    scope: ImportScope.direct,
    architectureRule:
        'Pattern 12 (Acyclic, One-Way Subsystem Imports): '
        'a helper that rules share must not depend on a rule',
  ),
  ForbiddenImportRule(
    sources: PathMatcher(prefixes: ['lib/src/rules/']),
    forbiddenTargets: PathMatcher(files: {'lib/src/feature/yaml/frontmatter_parser.dart'}),
    scope: ImportScope.direct,
    architectureRule:
        'Pattern 8 (Parse at the Boundary; Trust Typed Models Inside): '
        'rules read SkillContext.parsedYaml and do not parse frontmatter themselves',
  ),
];

/// Library files under `lib/` allowed to reference `Process`,
/// `Platform.environment`, `stdout`, `stderr`, `exit`, or `exitCode`, keyed by
/// package-relative path with the reason each boundary owns that access.
const Map<String, String> _allowedProcessOrTerminalFiles = {
  'lib/src/entry_point.dart': 'The CLI owns standard output, standard error, and the exit code.',
  'lib/src/reporters/reporter.dart': 'Provides default stdout and stderr sinks for reporters.',
  'lib/src/git_executable.dart':
      'Runs git to locate the repository root and reads PATH on Windows.',
  'lib/src/pub_archive_loader.dart':
      'Runs dart pub publish to inspect the published package archive.',
  'lib/src/path_utils.dart': 'Reads the home directory from the environment to expand ~.',
};

void main() {
  late List<Source> shippedSources;

  setUpAll(() {
    shippedSources = parseDirectories(shippedDirectories);
  });

  test('no import or export cycle among libraries under lib/ and bin/', () {
    expectNoViolations(findImportCycles(shippedSources, package: _package), fix: _cycleFix);
  });

  test('every file and prefix named in the import-direction rules matches shipped sources', () {
    final List<String> missing = _unmatchedRulePaths({
      for (final Source source in shippedSources) source.path,
    });
    expect(
      missing,
      isEmpty,
      reason:
          'Update _forbiddenImportRules / _allowedProcessOrTerminalFiles in '
          'repo_test/import_direction_convention_test.dart for renamed or removed paths:\n'
          '${missing.join('\n')}',
    );
  });

  test('no shipped library reaches a forbidden subsystem target', () {
    expectNoViolations(
      findForbiddenImports(shippedSources, package: _package, rules: _forbiddenImportRules),
      fix: _forbiddenImportFix,
    );
  });

  test('no file under lib/ outside the boundary allowlist accesses process or terminal APIs', () {
    final List<ConventionViolation> violations = [
      for (final Source source in shippedSources)
        if (source.path.startsWith('lib/') &&
            !_allowedProcessOrTerminalFiles.containsKey(source.path))
          ...findProcessOrTerminalAccess(source),
    ];
    expectNoViolations(violations, fix: _processAccessFix);
  });

  test('every file in the process-or-terminal allowlist references one of those APIs', () {
    final Map<String, Source> libSources = {
      for (final Source source in shippedSources)
        if (source.path.startsWith('lib/')) source.path: source,
    };
    final List<String> unused = [
      for (final String path in _allowedProcessOrTerminalFiles.keys)
        if (libSources[path] == null || findProcessOrTerminalAccess(libSources[path]!).isEmpty)
          path,
    ];
    expect(
      unused,
      isEmpty,
      reason:
          'Remove these entries from _allowedProcessOrTerminalFiles in '
          'repo_test/import_direction_convention_test.dart because they do not '
          'reference Process, Platform.environment, stdout, stderr, exit, or exitCode:\n'
          '${unused.join('\n')}',
    );
  });
}

const String _cycleFix =
    'Break the cycle by moving the shared declaration to a leaf library that '
    'depends on neither side, or by passing the needed data as a parameter.';

const String _forbiddenImportFix =
    'Remove the forbidden dependency by moving shared data or constants to a '
    'lower layer (such as lib/src/models/) or by passing the value in from '
    'the orchestrator.';

const String _processAccessFix =
    'Move process execution, environment lookups, and terminal I/O to the '
    'CLI orchestration layer (lib/src/entry_point.dart), the reporter layer '
    '(lib/src/reporters/reporter.dart), or a dedicated boundary helper, and '
    'pass the resolved data or sink in as typed parameters.';

List<String> _unmatchedRulePaths(Set<String> existing) {
  final Set<String> files = {
    ..._allowedProcessOrTerminalFiles.keys,
    for (final ForbiddenImportRule rule in _forbiddenImportRules) ...[
      ...rule.sources.files,
      ...rule.forbiddenTargets.files,
    ],
  };
  final Set<String> prefixes = {
    for (final ForbiddenImportRule rule in _forbiddenImportRules) ...[
      ...rule.sources.prefixes,
      ...rule.forbiddenTargets.prefixes,
    ],
  };
  return [
    for (final String path in files)
      if (!existing.contains(path)) path,
    for (final String prefix in prefixes)
      if (!existing.any((path) => path.startsWith(prefix))) prefix,
  ];
}
