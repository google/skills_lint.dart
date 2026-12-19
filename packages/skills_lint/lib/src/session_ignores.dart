// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:path/path.dart' as p;

import 'loaded_ignore_files.dart';
import 'models/ignore_entry.dart';
import 'models/skills_ignores.dart';
import 'reporters/reporter.dart';
import 'write/skills_ignores_storage.dart';
import 'write/write_boundary.dart';

/// Owns the ignore files loaded, modified, saved, and audited during a run.
///
/// Shares loaded ignore files across targets via [LoadedIgnoreFiles], tracks
/// per-file load problems so each problem is reported once, reports dropped
/// malformed entries once when a file is rewritten, records ignore files
/// modified by skill renames, and emits stale-entry diagnostics once at the
/// end of the session.
class SessionIgnores {
  /// Creates an ignore-file store for one validation run.
  ///
  /// * [reporter] receives ignore-file error, dropped-entry, baseline-failure,
  ///   and stale-ignore events.
  /// * [generateBaseline] controls whether finishing a skill or root always
  ///   persists the loaded [SkillsIgnores] and makes [reportStaleIgnores] a
  ///   no-op.
  SessionIgnores({required this.reporter, required this.generateBaseline});

  /// Reporter receiving ignore-file diagnostics and stale-entry notifications.
  final Reporter reporter;

  /// Whether finishing a skill or root always saves baselines and makes
  /// [reportStaleIgnores] a no-op.
  final bool generateBaseline;

  /// Problems found the first time each ignore file was loaded.
  ///
  /// Keyed by the path string returned by [resolvePath]. Every caller must
  /// pass [load], [save], and [recordRename] the same path string for a given
  /// file.
  final Map<String, List<IgnoreProblem>> _ignoreFilesWithErrors = {};

  /// Ignore file paths for which dropped malformed entries have already been
  /// reported.
  final Set<String> _reportedDroppedEntries = {};

  final LoadedIgnoreFiles _ignoreFiles = LoadedIgnoreFiles();
  bool _staleIgnoresReported = false;

  /// Ignore files that [save] refused to write.
  final Set<String> _refusedPaths = {};

  bool _ignoreFileSavesSucceeded = true;

  /// Whether [save] refused to write an ignore file because the file is
  /// outside a [WriteBoundary] recorded for it.
  bool get writeRefused => _refusedPaths.isNotEmpty;

  /// Whether every [save] attempt completed without a [FileSystemException].
  bool get ignoreFileSavesSucceeded => _ignoreFileSavesSucceeded;

  /// Problems found when loading ignore files, keyed by the path each file
  /// was loaded from.
  Map<String, List<IgnoreProblem>> get loadProblems => Map.unmodifiable(_ignoreFilesWithErrors);

  /// Resolves the ignore-file path for a target under [defaultDir].
  ///
  /// Uses [localIgnoreFile] when non-null, or [defaultIgnoreFileName] inside
  /// [defaultDir] otherwise, collapsing symlink aliases to any already-loaded
  /// path via [LoadedIgnoreFiles.keyFor].
  String resolvePath(String? localIgnoreFile, Directory defaultDir) {
    final String path = localIgnoreFile ?? p.join(defaultDir.path, defaultIgnoreFileName);
    return _ignoreFiles.keyFor(path);
  }

  /// Loads the ignore file for a target whose configured ignore file is
  /// [localIgnoreFile] and whose default directory is [defaultDir].
  ///
  /// Records [boundary] as a [WriteBoundary] that [save] must stay inside
  /// when it writes the file.
  Future<({String ignorePath, SkillsIgnores ignores})> loadForTarget({
    required String? localIgnoreFile,
    required Directory defaultDir,
    required WriteBoundary boundary,
  }) async {
    final String ignorePath = resolvePath(localIgnoreFile, defaultDir);
    final SkillsIgnores ignores = await load(ignorePath);
    _ignoreFiles[ignorePath]!.boundaries.add(boundary);
    return (ignorePath: ignorePath, ignores: ignores);
  }

  /// Loads or returns the cached ignore JSON at [ignorePath], returning empty
  /// ignores when the file does not exist.
  ///
  /// Never writes: only [save] creates an ignore file. Reports each unreadable
  /// entry the first time [ignorePath] is loaded.
  Future<SkillsIgnores> load(String ignorePath) async {
    final LoadedIgnoreFile? cached = _ignoreFiles[ignorePath];
    if (cached != null) {
      return cached.ignores;
    }

    final file = File(ignorePath);
    final SkillsIgnores ignores = file.existsSync()
        ? await _loadExisting(ignorePath)
        : SkillsIgnores(skills: {});
    _ignoreFiles.add(ignorePath, LoadedIgnoreFile(ignores));
    return ignores;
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

  /// Creates a root-scoped tracker for ignore files touched while validating
  /// skills under [rootDir].
  RootIgnores forRoot(Directory rootDir) => RootIgnores._(this, rootDir);

  /// Moves ignore entries, loaded-file bookkeeping, and load problems after a
  /// skill directory rename from [oldName] to [newName].
  ///
  /// When the ignore file moved from [oldIgnorePath] to [ignorePath], any
  /// recorded load problems and cached state move to [ignorePath]. Marks
  /// [ignorePath] to be saved when [ignores] had entries under [oldName] and
  /// [ignorePath] exists on disk.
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
    _ignoreFiles.move(from: oldIgnorePath, to: ignorePath);
    if (ignores.renameSkill(oldName, newName) && File(ignorePath).existsSync()) {
      _ignoreFiles[ignorePath]?.needsSave = true;
    }
  }

  /// Persists [ignores] to [ignorePath] and reports dropped malformed entries
  /// once if [ignorePath] had unreadable entries when loaded.
  ///
  /// Writes the file regardless of earlier load problems so regenerating a
  /// baseline always works. On a [FileSystemException], reports the failure via
  /// [Reporter.onBaselineFailed] and sets [ignoreFileSavesSucceeded] to `false`
  /// without rethrowing.
  ///
  /// Refuses to write, and reports only the refusal, when [ignorePath] is
  /// outside any [WriteBoundary] recorded for it by [loadForTarget].
  Future<void> save(String ignorePath, SkillsIgnores ignores) async {
    final LoadedIgnoreFile? file = _ignoreFiles[ignorePath];
    // Clear before writing, so a failed write is reported once rather than
    // retried for every later skill.
    file?.needsSave = false;
    if (_refuseWrite(ignorePath, file?.boundaries ?? const [])) {
      return;
    }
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
      _ignoreFiles.recordOnDisk(ignorePath);
    } on FileSystemException catch (e) {
      _ignoreFileSavesSucceeded = false;
      reporter.onBaselineFailed(ignorePath, e);
    }
  }

  /// Reports and returns `true` when [ignorePath] is outside one of
  /// [boundaries].
  bool _refuseWrite(String ignorePath, List<WriteBoundary> boundaries) {
    // Targets that share a file each try to save it; report the refusal once.
    if (_refusedPaths.contains(ignorePath)) {
      return true;
    }
    for (final boundary in boundaries) {
      final String? reason = boundary.refusal(ignorePath);
      if (reason != null) {
        reporter.onWriteRefused(action: "write ignore file '$ignorePath'", reason: reason);
        _refusedPaths.add(ignorePath);
        return true;
      }
    }
    return false;
  }

  /// Persists [ignores] to [ignorePath] when baseline generation or a skill
  /// rename requires saving it.
  Future<void> finishSkill({required String ignorePath, required SkillsIgnores ignores}) =>
      _saveIfNeeded(ignorePath, ignores);

  Future<void> _saveIfNeeded(String ignorePath, SkillsIgnores ignores) async {
    if (generateBaseline) {
      if (ignores.skills.isEmpty && !File(ignorePath).existsSync()) {
        return;
      }
      await save(ignorePath, ignores);
    } else if (_ignoreFiles[ignorePath]?.needsSave ?? false) {
      await save(ignorePath, ignores);
    }
  }

  /// Reports unused ignore entries across all ignore files loaded during the
  /// session.
  ///
  /// Does nothing when [generateBaseline] is `true` or when stale entries have
  /// already been reported for the session. After an early stop
  /// ([stoppedEarly] is `true`), only unused entries of skills in
  /// [validatedSkillsByIgnore] for each ignore file are reported; otherwise,
  /// unused entries for skills not validated with an ignore file are also
  /// reported when a skills root used that ignore file.
  void reportStaleIgnores({
    required Map<String, Set<String>> validatedSkillsByIgnore,
    required bool stoppedEarly,
  }) {
    if (generateBaseline || _staleIgnoresReported) {
      return;
    }
    _staleIgnoresReported = true;

    for (final MapEntry<String, LoadedIgnoreFile> loaded in _ignoreFiles.entries) {
      final String ignorePath = loaded.key;
      _reportStaleIgnoresForFile(
        loaded.value.ignores,
        ignorePath: ignorePath,
        validatedSkills: validatedSkillsByIgnore[ignorePath] ?? const {},
        reportUnvalidatedSkills: !stoppedEarly && loaded.value.usedBySkillsRoot,
      );
    }
  }

  void _reportStaleIgnoresForFile(
    SkillsIgnores ignores, {
    required String ignorePath,
    required Set<String> validatedSkills,
    required bool reportUnvalidatedSkills,
  }) {
    for (final MapEntry<String, List<IgnoreEntry>> skillEntry in ignores.skills.entries) {
      final String skillName = skillEntry.key;
      if (!validatedSkills.contains(skillName) && !reportUnvalidatedSkills) {
        continue;
      }
      for (final IgnoreEntry ignore in skillEntry.value) {
        if (!ignore.used) {
          reporter.onStaleIgnoreFound(
            ruleId: ignore.ruleId,
            skillName: skillName,
            ignorePath: ignorePath,
            subject: ignore.subject,
          );
        }
      }
    }
  }
}

/// Tracks ignore files touched during one skills-root pass and saves them when
/// the root completes.
///
/// Ignore files themselves are cached on [SessionIgnores] so targets sharing
/// an ignore file share one [SkillsIgnores] instance and accumulate usage
/// across the whole session.
class RootIgnores {
  RootIgnores._(this._owner, this._rootDir);

  final SessionIgnores _owner;
  final Directory _rootDir;
  final Set<String> _touchedPaths = {};

  /// Loads or returns the session-cached ignore file for a skill under this
  /// root whose resolved override is [localIgnoreFile], recording [boundary]
  /// as in [SessionIgnores.loadForTarget].
  Future<({String ignorePath, SkillsIgnores ignores})> loadForSkill(
    String? localIgnoreFile, {
    required WriteBoundary boundary,
  }) async {
    final (:String ignorePath, :SkillsIgnores ignores) = await _owner.loadForTarget(
      localIgnoreFile: localIgnoreFile,
      defaultDir: _rootDir,
      boundary: boundary,
    );
    _owner._ignoreFiles[ignorePath]!.usedBySkillsRoot = true;
    _touchedPaths.add(ignorePath);
    return (ignorePath: ignorePath, ignores: ignores);
  }

  /// Saves baselines or rename-updated ignore files for every ignore file
  /// touched under this root.
  Future<void> finish() async {
    for (final String ignorePath in _touchedPaths) {
      final LoadedIgnoreFile? file = _owner._ignoreFiles[ignorePath];
      if (file == null) {
        continue;
      }
      await _owner._saveIfNeeded(ignorePath, file.ignores);
    }
  }
}
