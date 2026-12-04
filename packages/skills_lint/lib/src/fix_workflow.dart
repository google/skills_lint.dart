// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import 'ignore_matching.dart' as ignore_matching;
import 'models/fix_outcome.dart';
import 'models/ignore_entry.dart';
import 'models/skill_context.dart';
import 'models/skipped_fix.dart';
import 'reporters/reporter.dart';
import 'skill_fixer.dart';
import 'skill_writer.dart';
import 'validator.dart';

/// Outcome of running [FixWorkflow] for a single skill.
@immutable
class FixRunResult {
  const FixRunResult({
    required this.result,
    required this.directory,
    this.writeFailed = false,
    this.renamed = false,
  });

  /// Validation result that counts for the skill after the fix workflow.
  final ValidationResult result;

  /// Directory holding the skill after the fix workflow completes.
  final Directory directory;

  /// Whether writing `SKILL.md` failed.
  final bool writeFailed;

  /// Whether the skill directory was renamed on disk.
  final bool renamed;
}

/// Runs the two-phase fix workflow (plan, write or preview, re-validate) for
/// one skill directory.
class FixWorkflow {
  /// Creates a fix workflow that reports progress to [reporter] and performs
  /// disk writes through a writer built by [skillWriterFor].
  FixWorkflow({required this.reporter, this.skillWriterFor = SkillWriter.new});

  /// Reporter receiving fix-plan, dry-run, write, and re-validation events.
  final Reporter reporter;

  /// Builds the [SkillWriter] used to preflight and apply fixes.
  final SkillWriter Function(Reporter reporter) skillWriterFor;

  /// Plans fixes for the skill in [skillDir] without modifying disk and emits
  /// dry-run diagnostics when content changes.
  ///
  /// Uses [result], [validator], and [skillIgnores] to plan candidate fixes.
  Future<FixRunResult> preview({
    required Directory skillDir,
    required ValidationResult result,
    required Validator validator,
    required List<IgnoreEntry> skillIgnores,
  }) async {
    final _FixPlan? plan = await _plan(
      skillDir: skillDir,
      result: result,
      validator: validator,
      skillIgnores: skillIgnores,
    );
    if (plan == null) {
      return FixRunResult(result: result, directory: skillDir);
    }

    final String currentDirectoryName = p.basename(skillDir.path);
    _reportOutcome(currentDirectoryName, plan.outcome);
    if (plan.outcome.content == plan.context.rawContent) {
      return FixRunResult(result: result, directory: skillDir);
    }

    reporter.onDryRunProposed(
      skillName: currentDirectoryName,
      targetSkillName: plan.outcome.directoryName,
      originalContent: plan.context.rawContent,
      currentContent: plan.outcome.content,
    );
    reporter.onFixedSkillValidationComplete(plan.outcome.result, dryRun: true);
    return FixRunResult(result: result, directory: skillDir);
  }

  /// Plans fixes for the skill in [skillDir], applies them to disk, invokes
  /// [onRenamed] if the directory moved, and re-validates via [revalidate].
  ///
  /// Uses [result], [validator], and [skillIgnores] to plan candidate fixes.
  /// [onRenamed] runs strictly before [revalidate] so ignore entries and
  /// cached state reflect the renamed directory during re-validation.
  Future<FixRunResult> apply({
    required Directory skillDir,
    required ValidationResult result,
    required Validator validator,
    required List<IgnoreEntry> skillIgnores,
    required void Function(Directory renamedDir) onRenamed,
    required Future<ValidationResult> Function(Directory dir) revalidate,
  }) async {
    final _FixPlan? plan = await _plan(
      skillDir: skillDir,
      result: result,
      validator: validator,
      skillIgnores: skillIgnores,
    );
    if (plan == null) {
      return FixRunResult(result: result, directory: skillDir);
    }

    final String currentDirectoryName = p.basename(skillDir.path);
    FixOutcome outcome = plan.outcome;
    ApplyResult applied = plan.preflight;
    if (outcome.content != plan.context.rawContent) {
      applied = await plan.writer.apply(skillDir, outcome.content, outcome.directoryName);
      if (applied is RenameBlocked) {
        // Only the rename failed, before anything was written.
        outcome = await _planWithoutRename(plan.fixer, result, applied);
        if (outcome.content != plan.context.rawContent) {
          // The plan keeps the directory name, so this apply only writes.
          applied = await plan.writer.apply(skillDir, outcome.content, outcome.directoryName);
        }
      }
    }

    _reportOutcome(currentDirectoryName, outcome);
    if (outcome.content == plan.context.rawContent) {
      return FixRunResult(result: result, directory: skillDir);
    }

    return _finishApply(
      applied: applied,
      skillDir: skillDir,
      result: result,
      appliedRuleNames: outcome.appliedRuleNames,
      onRenamed: onRenamed,
      revalidate: revalidate,
    );
  }

  Future<_FixPlan?> _plan({
    required Directory skillDir,
    required ValidationResult result,
    required Validator validator,
    required List<IgnoreEntry> skillIgnores,
  }) async {
    final SkillContext? context = _fixableContext(skillDir, result);
    if (context == null) {
      return null;
    }

    final SkillFixer fixer = _fixerFor(validator, skillIgnores, skillDir);
    final SkillWriter writer = skillWriterFor(reporter);

    // Plan as if the directory can follow a changed `name`. If it can't, plan
    // again under the current name: the fixes that need the rename drop out,
    // and the others still land.
    FixOutcome outcome = await fixer.fix(result);
    final ApplyResult preflight = writer.preflight(skillDir, outcome.directoryName);
    if (preflight is RenameBlocked) {
      outcome = await _planWithoutRename(fixer, result, preflight);
    }
    return (context: context, fixer: fixer, writer: writer, outcome: outcome, preflight: preflight);
  }

  static SkillContext? _fixableContext(Directory skillDir, ValidationResult result) {
    final SkillContext? context = result.context;
    if (context == null) {
      return null;
    }
    final skillMdFile = File(p.join(skillDir.path, SkillContext.skillFileName));
    if (!skillMdFile.existsSync()) {
      return null;
    }
    return context;
  }

  void _reportOutcome(String currentDirectoryName, FixOutcome outcome) {
    for (final SkippedFix skipped in outcome.skippedFixes) {
      reporter.onFixSkipped(currentDirectoryName, skipped);
    }
    if (!outcome.settled) {
      reporter.onFixesDidNotSettle(skillName: currentDirectoryName, passes: SkillFixer.maxPasses);
    }
  }

  Future<FixRunResult> _finishApply({
    required ApplyResult applied,
    required Directory skillDir,
    required ValidationResult result,
    required List<String> appliedRuleNames,
    required void Function(Directory renamedDir) onRenamed,
    required Future<ValidationResult> Function(Directory dir) revalidate,
  }) async {
    final String currentDirectoryName = p.basename(skillDir.path);
    // A failed write leaves the skill renamed only if undoing the rename
    // failed too.
    final Directory dirAfter = switch (applied) {
      Applied(:final Directory dir) || WriteFailed(:final Directory dir) => dir,
      RenameBlocked() => skillDir,
    };
    final renamed = dirAfter.path != skillDir.path;
    if (renamed) {
      onRenamed(dirAfter);
    }
    final writeFailed = applied is! Applied;
    if (!writeFailed) {
      reporter.onFixesWritten(currentDirectoryName, ruleNames: appliedRuleNames);
    } else if (!renamed) {
      // SKILL.md wasn't written and the directory did not move; SkillWriter
      // reported why.
      return FixRunResult(result: result, directory: skillDir, writeFailed: true);
    }
    // A skill left renamed is validated where it is, so ignore persistence and
    // re-checks find it at [dirAfter].
    final ValidationResult freshResult = await revalidate(dirAfter);
    reporter.onFixedSkillValidationComplete(freshResult);
    return FixRunResult(
      result: freshResult,
      directory: dirAfter,
      writeFailed: writeFailed,
      renamed: renamed,
    );
  }

  /// Builds a [SkillFixer] for [skillDir] that ignores diagnostics covered by
  /// [skillIgnores] and reports each failing rule at most once per skill.
  SkillFixer _fixerFor(Validator validator, List<IgnoreEntry> skillIgnores, Directory skillDir) {
    final failedRuleNames = <String>{};
    return SkillFixer(
      validator: validator,
      mayFix: validator.mayFix,
      applyIgnores: (ValidationResult candidate) =>
          ignore_matching.applyIgnores(candidate, skillIgnores, skillDir),
      // A broken fixer throws on every pass and in every plan. Report it
      // once per skill.
      onFixFailed: (String ruleName, Object error) {
        if (failedRuleNames.add(ruleName)) {
          reporter.onFixFailed(ruleName: ruleName, error: error);
        }
      },
    );
  }

  /// Plans fixes for [result] again under the current directory name after
  /// [blocked] stopped a planned rename.
  ///
  /// Each fix dropped because it requires the rename carries [blocked]'s
  /// reason.
  static Future<FixOutcome> _planWithoutRename(
    SkillFixer fixer,
    ValidationResult result,
    RenameBlocked blocked,
  ) async {
    final FixOutcome replanned = await fixer.fix(result, canRename: false);
    return replanned.withSkippedFixes([
      for (final SkippedFix skipped in replanned.skippedFixes)
        if (skipped.needsRename) skipped.withReason(blocked.reason) else skipped,
    ]);
  }
}

typedef _FixPlan = ({
  SkillContext context,
  SkillFixer fixer,
  SkillWriter writer,
  FixOutcome outcome,
  ApplyResult preflight,
});
