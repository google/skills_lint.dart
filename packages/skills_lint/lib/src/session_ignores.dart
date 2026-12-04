// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import 'models/ignore_entry.dart';
import 'models/skills_ignores.dart';
import 'reporters/reporter.dart';
import 'skills_ignores_storage.dart';

final _log = Logger('skills_lint');

/// Owns the ignore files loaded, modified, saved, and audited during a run.
///
/// Tracks per-file load problems so each problem is reported once, reports
/// dropped malformed entries once when a file is rewritten, records ignore
/// files modified by skill renames, and emits stale-entry diagnostics.
class SessionIgnores {
  /// Creates an ignore-file store for one validation run.
  ///
  /// * [reporter] receives ignore-file error, dropped-entry, baseline-failure,
  ///   and stale-ignore events.
  /// * [generateBaseline] controls whether finishing a skill or root always
  ///   persists the loaded [SkillsIgnores] instead of reporting stale entries.
  /// * [defaultFileName] is the filename used inside a skill or root directory
  ///   when no explicit ignore file is configured.
  SessionIgnores({
    required this.reporter,
    required this.generateBaseline,
    required this.defaultFileName,
  });

  /// Reporter receiving ignore-file diagnostics and stale-entry notifications.
  final Reporter reporter;

  /// Whether finishing a skill or root saves baselines instead of reporting
  /// stale entries.
  final bool generateBaseline;

  /// Filename used inside a skill or root directory when no explicit ignore
  /// file is configured.
  final String defaultFileName;

  /// Problems found the first time each ignore file was loaded.
  ///
  /// Keyed by the path string returned by [resolvePath]. Every caller must
  /// pass [load], [loadCustom], [save], and [recordRename] the same path
  /// string for a given file.
  final Map<String, List<IgnoreProblem>> _ignoreFilesWithErrors = {};

  /// Ignore file paths for which dropped malformed entries have already been
  /// reported.
  final Set<String> _reportedDroppedEntries = {};

  /// Ignore file paths whose keys were updated by a skill directory rename and
  /// need to be written back to disk.
  final Set<String> _renamedIgnorePaths = {};

  /// Resolves the ignore-file path for a target under [defaultDir].
  ///
  /// Uses [localIgnoreFile] when non-null, or [defaultFileName] inside
  /// [defaultDir] otherwise.
  String resolvePath(String? localIgnoreFile, Directory defaultDir) =>
      localIgnoreFile ?? p.join(defaultDir.path, defaultFileName);

  /// Loads the ignore file for a target whose configured ignore file is
  /// [localIgnoreFile] and whose default directory is [defaultDir].
  Future<({String ignorePath, SkillsIgnores ignores})> loadForTarget({
    required String? localIgnoreFile,
    required Directory defaultDir,
  }) async {
    final String ignorePath = resolvePath(localIgnoreFile, defaultDir);
    final SkillsIgnores ignores = localIgnoreFile != null
        ? await loadCustom(ignorePath)
        : await load(ignorePath);
    return (ignorePath: ignorePath, ignores: ignores);
  }

  /// Loads the ignore JSON at [ignorePath], returning empty ignores when the
  /// file does not exist.
  ///
  /// Reports each unreadable entry the first time [ignorePath] is loaded.
  Future<SkillsIgnores> load(String ignorePath) async {
    final file = File(ignorePath);
    if (!file.existsSync()) {
      return SkillsIgnores(skills: {});
    }
    return _loadExisting(ignorePath);
  }

  /// Loads a user-specified ignore file at [ignorePath], creating an empty
  /// ignore file on disk when [ignorePath] does not exist.
  ///
  /// Reports each unreadable entry the first time [ignorePath] is loaded.
  /// Swallows file-system write errors when creating a missing file and
  /// returns empty ignores.
  Future<SkillsIgnores> loadCustom(String ignorePath) async {
    final file = File(ignorePath);
    if (file.existsSync()) {
      return _loadExisting(ignorePath);
    }

    // If a custom ignore file was specified but not found, create an empty one
    // so the user can start adding ignores to it.
    _log.warning('File not found generating-baseline');
    try {
      await file.writeAsString(jsonEncode({SkillsIgnores.skillsKey: <String, dynamic>{}}));
    } on FileSystemException {
      // Ignore write errors, we will just return empty ignores.
    }

    return SkillsIgnores(skills: {});
  }

  Future<SkillsIgnores> _loadExisting(String ignorePath) async {
    final IgnoresLoad loaded = await SkillsIgnoresStorage().load(ignorePath);
    // TODO(reidbaker-agent): https://github.com/google/skills_lint.dart/issues/183
    // Make an ignore file with errors fail the run in 0.6.0.
    if (loaded.problems.isNotEmpty && !_ignoreFilesWithErrors.containsKey(ignorePath)) {
      _ignoreFilesWithErrors[ignorePath] = loaded.problems;
      for (final IgnoreProblem problem in loaded.problems) {
        reporter.onIgnoreFileError(problem.message);
      }
    }
    return loaded.ignores;
  }

  /// Creates a root-scoped cache for ignore files loaded while validating
  /// skills under [rootDir].
  RootIgnores forRoot(Directory rootDir) => RootIgnores._(this, rootDir);

  /// Moves ignore entries and load-problem bookkeeping after a skill directory
  /// rename from [oldName] to [newName].
  ///
  /// When the ignore file moved from [oldIgnorePath] to [ignorePath], any
  /// recorded load problems move to [ignorePath]. Marks [ignorePath] to be
  /// saved when [ignores] had entries under [oldName] and [ignorePath] exists
  /// on disk.
  void recordRename({
    required String oldName,
    required String newName,
    required SkillsIgnores ignores,
    required String oldIgnorePath,
    required String ignorePath,
  }) {
    final List<IgnoreProblem>? problems = _ignoreFilesWithErrors.remove(oldIgnorePath);
    if (problems != null) {
      _ignoreFilesWithErrors[ignorePath] = problems;
    }
    if (ignores.renameSkill(oldName, newName) && File(ignorePath).existsSync()) {
      _renamedIgnorePaths.add(ignorePath);
    }
  }

  /// Persists [ignores] to [ignorePath] and reports dropped malformed entries
  /// once if [ignorePath] had unreadable entries when loaded.
  ///
  /// Writes the file regardless of earlier load problems so regenerating a
  /// baseline always works. Reports write failures via
  /// [Reporter.onBaselineFailed] without rethrowing.
  Future<void> save(String ignorePath, SkillsIgnores ignores) async {
    final List<IgnoreProblem>? problems = _ignoreFilesWithErrors[ignorePath];
    if (problems != null && _reportedDroppedEntries.add(ignorePath)) {
      reporter.onIgnoreEntriesDropped(
        ignorePath,
        entryCount: problems.length,
        skills: {for (final IgnoreProblem(:skill) in problems) ?skill}.toList()..sort(),
      );
    }
    try {
      await SkillsIgnoresStorage().save(ignorePath, ignores);
    } on FileSystemException catch (e) {
      reporter.onBaselineFailed(ignorePath, e);
    }
  }

  /// Persists [ignores] to [ignorePath] when required and reports unused ignore
  /// entries for the skill at [skillDir].
  Future<void> finishSkill({
    required Directory skillDir,
    required String ignorePath,
    required SkillsIgnores ignores,
  }) async {
    if (generateBaseline) {
      await save(ignorePath, ignores);
      return;
    }
    if (_renamedIgnorePaths.remove(ignorePath)) {
      await save(ignorePath, ignores);
    }
    final String skillName = p.basename(skillDir.path);
    final String fullPath = p.absolute(skillDir.path);
    for (final IgnoreEntry ignore in ignores.skills[skillName] ?? const []) {
      if (!ignore.used) {
        reporter.onStaleIgnoreFound(
          ruleId: ignore.ruleId,
          skillName: skillName,
          fullPath: fullPath,
          subject: ignore.subject,
        );
      }
    }
  }

  void _reportStaleIgnoresForRoot(SkillsIgnores ignores, Directory rootDir) {
    for (final MapEntry<String, List<IgnoreEntry>> skillEntry in ignores.skills.entries) {
      final String skillName = skillEntry.key;
      for (final IgnoreEntry ignore in skillEntry.value) {
        if (!ignore.used) {
          final String fullPath = p.normalize(p.join(rootDir.path, skillName));
          reporter.onStaleIgnoreFound(
            ruleId: ignore.ruleId,
            skillName: skillName,
            fullPath: fullPath,
            subject: ignore.subject,
          );
        }
      }
    }
  }
}

/// Caches ignore files loaded during one skills-root pass and finalizes them
/// when the root completes.
///
/// Reusing one [SkillsIgnores] instance per path avoids loading and saving the
/// same file multiple times and accumulates ignore usages across all skills in
/// the root so stale-entry reporting is accurate.
class RootIgnores {
  RootIgnores._(this._owner, this._rootDir);

  final SessionIgnores _owner;
  final Directory _rootDir;
  final Map<String, SkillsIgnores> _loadedCache = {};

  /// Loads or returns the cached ignore file for a skill under this root whose
  /// resolved override is [localIgnoreFile].
  Future<({String ignorePath, SkillsIgnores ignores})> loadForSkill(String? localIgnoreFile) async {
    final String ignorePath = _owner.resolvePath(localIgnoreFile, _rootDir);
    final SkillsIgnores? cached = _loadedCache[ignorePath];
    if (cached != null) {
      return (ignorePath: ignorePath, ignores: cached);
    }

    final SkillsIgnores ignores = localIgnoreFile != null
        ? await _owner.loadCustom(ignorePath)
        : await _owner.load(ignorePath);
    _loadedCache[ignorePath] = ignores;
    return (ignorePath: ignorePath, ignores: ignores);
  }

  /// Saves baselines or rename-updated ignore files and reports stale entries
  /// for every ignore file loaded under this root.
  Future<void> finish() async {
    for (final MapEntry<String, SkillsIgnores> entry in _loadedCache.entries) {
      final String ignorePath = entry.key;
      final SkillsIgnores ignores = entry.value;
      if (_owner.generateBaseline) {
        await _owner.save(ignorePath, ignores);
        continue;
      }
      if (_owner._renamedIgnorePaths.remove(ignorePath)) {
        await _owner.save(ignorePath, ignores);
      }
      _owner._reportStaleIgnoresForRoot(ignores, _rootDir);
    }
  }

  /// Saves baselines or rename-updated ignore files after a fast-fail stop
  /// without reporting stale entries.
  Future<void> finishAfterFastFail() async {
    for (final MapEntry<String, SkillsIgnores> entry in _loadedCache.entries) {
      final String ignorePath = entry.key;
      final SkillsIgnores ignores = entry.value;
      if (_owner.generateBaseline) {
        await _owner.save(ignorePath, ignores);
        continue;
      }
      // A rename moved this file's keys, so it is saved even after a
      // fast-fail stop; unused entries may belong to skills that did not run.
      if (_owner._renamedIgnorePaths.remove(ignorePath)) {
        await _owner.save(ignorePath, ignores);
      }
    }
  }
}
