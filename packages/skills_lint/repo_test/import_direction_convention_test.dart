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
/// - Terminal streams, environment variables, subprocess execution, and
///   file-system mutations belong only to explicit boundary files under `lib/`,
///   so helpers, fix planners, and rules cannot print to the terminal, read
///   process state, or modify files on disk directly.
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
final List<ForbiddenImportRule> _forbiddenImportRules = [
  ForbiddenImportRule(
    sources: const PathMatcher(prefixes: ['lib/src/rules/']),
    forbiddenTargets: PathMatcher(
      files: {
        'lib/src/cli_options.dart',
        'lib/src/validation_session.dart',
        'lib/src/config_parser.dart',
        'lib/src/fix_workflow.dart',
        ...{
          ..._allowedProcessOrTerminalFiles.keys,
          ..._allowedFileSystemMutationFiles.keys,
        }.difference(_exemptRuleBoundaryTargets.keys.toSet()),
      },
      prefixes: const ['lib/src/reporters/'],
    ),
    scope: ImportScope.closure,
    architectureRule:
        'Rejected Anti-Patterns ("Leaking CLI or Process State into Rules" and '
        '"In-Place File Mutations Inside Rules"): rules must never inspect '
        'command-line arguments, environment variables, or global process state, '
        'and must never perform raw disk writes, delete files, or execute subprocesses',
  ),
  const ForbiddenImportRule(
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
  const ForbiddenImportRule(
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
  const ForbiddenImportRule(
    sources: PathMatcher(prefixes: ['lib/src/skill_name/']),
    forbiddenTargets: PathMatcher(prefixes: ['lib/src/rules/']),
    scope: ImportScope.direct,
    architectureRule:
        'Pattern 12 (Acyclic, One-Way Subsystem Imports): '
        'a helper that rules share must not depend on a rule',
  ),
  const ForbiddenImportRule(
    sources: PathMatcher(prefixes: ['lib/src/rules/', 'lib/src/skill_name/']),
    forbiddenTargets: PathMatcher(files: {'lib/src/feature/yaml/frontmatter_parser.dart'}),
    scope: ImportScope.closure,
    architectureRule:
        'Pattern 8 (Parse at the Boundary; Trust Typed Models Inside): '
        'rules and skill-name helpers read SkillContext.parsedYaml and do not '
        'parse frontmatter themselves',
  ),
];

/// Process/terminal or file-system boundary files that `lib/src/rules/` may
/// reach, keyed by package-relative path with the reason.
const Map<String, String> _exemptRuleBoundaryTargets = {
  'lib/src/path_utils.dart':
      'Rules call the pure isAtOrWithin helper; path_utils.dart is in '
      '_allowedProcessOrTerminalFiles only for expandPath.',
};

/// Library files under `lib/` allowed to reference `Process`,
/// `Platform.environment`, `stdin`, `stdout`, `stderr`, `exit`, or `exitCode`,
/// keyed by package-relative path with the reason each boundary owns that
/// access.
const Map<String, String> _allowedProcessOrTerminalFiles = {
  'lib/src/entry_point.dart': 'The CLI owns standard output, standard error, and the exit code.',
  'lib/src/reporters/reporter.dart': 'Provides default stdout and stderr sinks for reporters.',
  'lib/src/git_executable.dart':
      'Runs git to locate the repository root and reads PATH on Windows.',
  'lib/src/pub_archive_loader.dart':
      'Runs dart pub publish to inspect the published package archive.',
  'lib/src/path_utils.dart': 'Reads the home directory from the environment to expand ~.',
};

/// Library files under `lib/` allowed to call `dart:io` APIs that create,
/// write, rename, update, or delete files, directories, or links, keyed by
/// package-relative path with the reason and `architecture_overview.md`
/// section each boundary implements.
const Map<String, String> _allowedFileSystemMutationFiles = {
  'lib/src/skill_writer.dart':
      'Performs `--fix` directory renames and `SKILL.md` writes '
      '(architecture_overview.md: Rule Subsystem & Extensibility, Pattern 3).',
  'lib/src/skills_ignores_storage.dart':
      'Persists baseline ignore files to disk '
      '(architecture_overview.md: Baseline & Suppression Subsystem, Pattern 4).',
  'lib/src/session_ignores.dart':
      'Creates an empty custom ignore file when the configured file does not exist '
      '(architecture_overview.md: Baseline & Suppression Subsystem, Pattern 4).',
  'lib/src/pub_archive_loader.dart':
      'Creates and deletes a temporary directory to hold the archive written by '
      '`dart pub publish --skip-validation --to-archive=...` '
      '(architecture_overview.md: Stateless Validation Engine, Pattern 12).',
};

/// Known non-file method calls whose name matches a `dart:io` file-system
/// mutation method, keyed by `(package-relative path, method name)` with the
/// reason each receiver is not a `dart:io` entity.
const Map<(String, String), String> _exemptNonFileCalls = {
  ('lib/src/rule_registry.dart', 'create'):
      'Calls CheckType.create() to instantiate a SkillRule, not a dart:io entity.',
  ('lib/src/skill_fixer.dart', 'update'):
      'Calls Map.update() on a rule-ID violation count map, not Link.update().',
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
          'Update _forbiddenImportRules / _exemptRuleBoundaryTargets / '
          '_allowedProcessOrTerminalFiles / _allowedFileSystemMutationFiles / '
          '_exemptNonFileCalls in repo_test/import_direction_convention_test.dart '
          'for renamed or removed paths:\n'
          '${missing.join('\n')}',
    );
  });

  test('no shipped library reaches a forbidden subsystem target', () {
    expectNoViolations(
      findForbiddenImports(shippedSources, package: _package, rules: _forbiddenImportRules),
      fix: _forbiddenImportFix,
    );
  });

  test('every rule boundary exemption is backed by a boundary file and reached by a rule', () {
    final List<String> notBoundary = _nonBoundaryRuleExemptions();
    expect(
      notBoundary,
      isEmpty,
      reason:
          'Remove these entries from _exemptRuleBoundaryTargets in '
          'repo_test/import_direction_convention_test.dart because they are not '
          'in _allowedProcessOrTerminalFiles or _allowedFileSystemMutationFiles:\n'
          '${notBoundary.join('\n')}',
    );
    final List<String> unused = _unusedRuleBoundaryExemptions(shippedSources);
    expect(
      unused,
      isEmpty,
      reason:
          'Remove these stale entries from _exemptRuleBoundaryTargets in '
          'repo_test/import_direction_convention_test.dart because no file '
          'under lib/src/rules/ reaches them:\n'
          '${unused.join('\n')}',
    );
  });

  test('no file under lib/ outside the boundary allowlist accesses process or terminal APIs', () {
    expectNoViolations(
      _violationsOutsideAllowlist(
        shippedSources,
        _allowedProcessOrTerminalFiles,
        findProcessOrTerminalAccess,
      ),
      fix: _processAccessFix,
    );
  });

  test('every file in the process-or-terminal allowlist references one of those APIs', () {
    final List<String> unused = _unusedAllowlistPaths(
      shippedSources,
      _allowedProcessOrTerminalFiles,
      findProcessOrTerminalAccess,
    );
    expect(
      unused,
      isEmpty,
      reason:
          'Remove these entries from _allowedProcessOrTerminalFiles in '
          'repo_test/import_direction_convention_test.dart because they do not '
          'reference Process, Platform.environment, stdin, stdout, stderr, exit, or exitCode:\n'
          '${unused.join('\n')}',
    );
  });

  test('no file under lib/ outside the boundary allowlist mutates the file system', () {
    expectNoViolations(
      _violationsOutsideAllowlist(
        shippedSources,
        _allowedFileSystemMutationFiles,
        (Source source) =>
            findFileSystemMutationAccess(source, exemptMethods: _exemptMethodsFor(source.path)),
      ),
      fix: _fileSystemMutationFix,
    );
  });

  test('every file in the file-system mutation allowlist calls a mutating dart:io API', () {
    final List<String> unused = _unusedAllowlistPaths(
      shippedSources,
      _allowedFileSystemMutationFiles,
      findFileSystemMutationAccess,
    );
    expect(
      unused,
      isEmpty,
      reason:
          'Remove these entries from _allowedFileSystemMutationFiles in '
          'repo_test/import_direction_convention_test.dart because they do not '
          'call any file-system mutating dart:io API:\n'
          '${unused.join('\n')}',
    );
  });

  test('every non-file call exemption matches a call in a non-allowlisted file', () {
    final Map<String, Source> libSources = {
      for (final Source source in shippedSources)
        if (source.path.startsWith('lib/')) source.path: source,
    };
    final List<String> shadowedByAllowlist = [
      for (final (String path, String method) in _exemptNonFileCalls.keys)
        if (_allowedFileSystemMutationFiles.containsKey(path)) '$path ($method)',
    ];
    expect(
      shadowedByAllowlist,
      isEmpty,
      reason:
          'Remove these entries from _exemptNonFileCalls in '
          'repo_test/import_direction_convention_test.dart because their file is '
          'already in _allowedFileSystemMutationFiles:\n'
          '${shadowedByAllowlist.join('\n')}',
    );
    final List<String> unused = [
      for (final (String path, String method) in _exemptNonFileCalls.keys)
        if (libSources[path] == null ||
            findFileSystemMutationAccess(libSources[path]!, exemptMethods: {method}).length >=
                findFileSystemMutationAccess(libSources[path]!).length)
          '$path ($method)',
    ];
    expect(
      unused,
      isEmpty,
      reason:
          'Remove these entries from _exemptNonFileCalls in '
          'repo_test/import_direction_convention_test.dart because no matching '
          'call exists in those files:\n'
          '${unused.join('\n')}',
    );
  });
}

Set<String> _exemptMethodsFor(String path) => {
  for (final (String entryPath, String method) in _exemptNonFileCalls.keys)
    if (entryPath == path) method,
};

List<String> _nonBoundaryRuleExemptions() {
  final Set<String> boundaryFiles = {
    ..._allowedProcessOrTerminalFiles.keys,
    ..._allowedFileSystemMutationFiles.keys,
  };
  return [
    for (final String path in _exemptRuleBoundaryTargets.keys)
      if (!boundaryFiles.contains(path)) path,
  ];
}

List<String> _unusedRuleBoundaryExemptions(List<Source> sources) => [
  for (final String path in _exemptRuleBoundaryTargets.keys)
    if (findForbiddenImports(
      sources,
      package: _package,
      rules: [
        ForbiddenImportRule(
          sources: const PathMatcher(prefixes: ['lib/src/rules/']),
          forbiddenTargets: PathMatcher(files: {path}),
          scope: ImportScope.closure,
          architectureRule: 'rule boundary exemption check',
        ),
      ],
    ).isEmpty)
      path,
];

List<ConventionViolation> _violationsOutsideAllowlist(
  List<Source> sources,
  Map<String, String> allowlist,
  List<ConventionViolation> Function(Source) findViolations,
) => [
  for (final Source source in sources)
    if (source.path.startsWith('lib/') && !allowlist.containsKey(source.path))
      ...findViolations(source),
];

List<String> _unusedAllowlistPaths(
  List<Source> sources,
  Map<String, String> allowlist,
  List<ConventionViolation> Function(Source) findViolations,
) {
  final Map<String, Source> libSources = {
    for (final Source source in sources)
      if (source.path.startsWith('lib/')) source.path: source,
  };
  return [
    for (final String path in allowlist.keys)
      if (libSources[path] == null || findViolations(libSources[path]!).isEmpty) path,
  ];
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

const String _fileSystemMutationFix =
    'Return proposed edits as data from rules and helpers instead of writing '
    'to disk, and keep file-system mutations inside dedicated writer or '
    'storage boundaries (such as lib/src/skill_writer.dart or '
    'lib/src/skills_ignores_storage.dart). Because this scan matches method '
    'names without type resolution, if the flagged call is on a type that is '
    'not a dart:io entity (such as Map.update), record the (path, method) pair '
    'and its reason in _exemptNonFileCalls in '
    'repo_test/import_direction_convention_test.dart.';

List<String> _unmatchedRulePaths(Set<String> existing) {
  final Set<String> files = {
    ..._exemptRuleBoundaryTargets.keys,
    ..._allowedProcessOrTerminalFiles.keys,
    ..._allowedFileSystemMutationFiles.keys,
    for (final (String path, _) in _exemptNonFileCalls.keys) path,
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
