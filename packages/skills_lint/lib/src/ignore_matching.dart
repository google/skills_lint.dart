// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:path/path.dart' as p;

import 'models/ignore_entry.dart';
import 'models/skills_ignores.dart';
import 'models/validation_error.dart';
import 'validator.dart';

/// Marks the errors in [result] that [ignores] covers.
///
/// [skillDir] is the anchored directory of the skill under validation, and
/// gives each error a portable name to compare against.
void applyIgnores(ValidationResult result, List<IgnoreEntry> ignores, Directory skillDir) {
  if (ignores.isEmpty) {
    return;
  }
  final List<({IgnoreEntry entry, String normalizedFileName})> preNormalizedIgnores = [
    for (final ignore in ignores) (entry: ignore, normalizedFileName: p.normalize(ignore.fileName)),
  ];

  for (final ValidationError error in result.validationErrors) {
    if (error.isIgnored) {
      continue;
    }
    final IgnoreEntry? entry = _entryFor(error, preNormalizedIgnores, skillDir);
    if (entry != null) {
      error.isIgnored = true;
      entry.used = true;
    }
  }
}

/// The entry in [ignores] that suppresses [error], or `null` if none does.
///
/// An entry whose subject matches is used before a whole-file entry, so the
/// order of entries in the ignore file doesn't change which one is reported
/// stale.
IgnoreEntry? _entryFor(
  ValidationError error,
  List<({IgnoreEntry entry, String normalizedFileName})> ignores,
  Directory skillDir,
) {
  final String portableName = baselineFileName(error.file, skillDir);
  final String absoluteName = _absoluteErrorFile(error.file, skillDir);
  IgnoreEntry? wholeFile;
  for (final (:entry, :normalizedFileName) in ignores) {
    if (entry.ruleId != error.ruleId ||
        !_ignoreCovers(normalizedFileName, portableName, absoluteName)) {
      continue;
    }
    if (entry.subject == null) {
      wholeFile ??= entry;
    } else if (entry.subject == error.subject) {
      return entry;
    }
  }
  return wholeFile;
}

/// The `file_name` a baseline entry stores for an error that a rule reported
/// on [errorFile] while validating [skillDir].
///
/// For a path at or inside [skillDir], this is relative to it and uses `/`,
/// such as `SKILL.md`, `references/guide.md`, or `.` for the directory
/// itself. Any other path comes back normalized but otherwise unchanged.
///
/// [pathContext] defaults to the host's.
String baselineFileName(String errorFile, Directory skillDir, {p.Context? pathContext}) {
  // Writing and matching both use this single source of truth, so they
  // agree on the in-repo form of a path. Using `/` lets a baseline match on
  // any machine and OS.
  final p.Context context = pathContext ?? p.context;
  final String normalized = context.normalize(errorFile);
  final String skillPath = context.normalize(skillDir.path);
  final bool atOrWithin =
      context.equals(skillPath, normalized) || context.isWithin(skillPath, normalized);
  if (context.isAbsolute(normalized) && atOrWithin) {
    return p.posix.joinAll(context.split(context.relative(normalized, from: skillPath)));
  }
  return normalized;
}

/// The portable form of a relative ignore entry name [fileName], with `/`
/// between segments, so that an entry written with `\` on Windows still
/// matches on any host.
String _portableIgnoreFileName(String fileName) =>
    p.posix.normalize(fileName.replaceAll(r'\', '/'));

/// Where an error reported on [errorFile] sits on disk.
String _absoluteErrorFile(String errorFile, Directory skillDir) {
  final String normalized = p.normalize(errorFile);
  if (p.isAbsolute(normalized)) {
    return normalized;
  }
  return p.normalize(p.join(skillDir.path, normalized));
}

/// Whether [ignoreFileName] covers an error named [portableName].
///
/// Baselines written before names were stored relative to the skill
/// directory hold the path as it was spelled on the command line. Those
/// entries keep matching while [absoluteName] ends with them.
bool _ignoreCovers(String ignoreFileName, String portableName, String absoluteName) {
  if (ignoreFileName == portableName ||
      (!p.isAbsolute(ignoreFileName) && _portableIgnoreFileName(ignoreFileName) == portableName) ||
      p.equals(ignoreFileName, absoluteName)) {
    return true;
  }
  return _isPathSuffix(ignoreFileName, absoluteName);
}

/// Whether [candidate] names the trailing segments of [full].
bool _isPathSuffix(String candidate, String full) {
  final List<String> candidateSegments = p.split(candidate);
  final List<String> fullSegments = p.split(full);
  if (candidateSegments.isEmpty || candidateSegments.length >= fullSegments.length) {
    return false;
  }
  final int offset = fullSegments.length - candidateSegments.length;
  for (var i = 0; i < candidateSegments.length; i++) {
    if (candidateSegments[i] != fullSegments[offset + i]) {
      return false;
    }
  }
  return true;
}

/// Adds baseline entries to [ignores] under [skillName] for unsuppressed
/// findings in [result].
///
/// Uses [skillDir] with [baselineFileName] to format each error's file name,
/// excludes [Validator.unexpectedError], and removes [skillName] from [ignores]
/// when no entries remain.
void updateBaselineForSkill(
  SkillsIgnores ignores,
  ValidationResult result,
  String skillName,
  Directory skillDir,
) {
  final entries = List<IgnoreEntry>.of(ignores.skills[skillName] ?? const []);
  final existing = <(String, String, String?)>{
    for (final IgnoreEntry entry in entries) entry.identity,
  };
  final Iterable<ValidationError> unsuppressed = result.validationErrors.where(
    (error) => !error.isIgnored && _belongsInBaseline(error),
  );
  for (final error in unsuppressed) {
    final newEntry = IgnoreEntry(
      ruleId: error.ruleId,
      fileName: baselineFileName(error.file, skillDir),
      subject: error.subject,
    );
    if (existing.add(newEntry.identity)) {
      entries.add(newEntry);
    }
  }

  if (entries.isNotEmpty) {
    ignores.skills[skillName] = entries;
  } else {
    ignores.skills.remove(skillName);
  }
}

/// Whether a baseline may record [error].
///
/// A rule that throws is a tool failure, not a finding about the skill, so
/// the baseline leaves [Validator.unexpectedError] out and the next run
/// reports it again.
bool _belongsInBaseline(ValidationError error) => error.ruleId != Validator.unexpectedError;
