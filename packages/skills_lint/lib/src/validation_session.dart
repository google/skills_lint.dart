// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import 'config_parser.dart';
import 'ignore_matching.dart' as ignore_matching;
import 'missing_target_diagnostic.dart';
import 'models/analysis_severity.dart';
import 'models/fix_outcome.dart';
import 'models/ignore_entry.dart';
import 'models/output_format.dart';
import 'models/pub_archive.dart';
import 'models/rule_config.dart';
import 'models/skill_context.dart';
import 'models/skill_rule.dart';
import 'models/skills_ignores.dart';
import 'models/skipped_fix.dart';
import 'models/source_region.dart';
import 'models/validation_error.dart';
import 'path_utils.dart';
import 'pub_archive_loader.dart';
import 'reporters/reporters.dart';
import 'rule_config_resolver.dart';
import 'rules/pub_archive_includes_skill_rule.dart';
import 'session_ignores.dart';
import 'skill_fixer.dart';
import 'skill_writer.dart';
import 'unknown_rule_names.dart';
import 'validator.dart';

/// Default filename for the per-run ignore baseline file.
///
/// Referenced both by production code (the `--generate-baseline` help text in
/// the CLI) and by tests, so this is intentionally not `@visibleForTesting`.
const defaultIgnoreFileName = 'skills_lint_ignore.json';

/// The ignore file for a skill in the given directory.
typedef IgnorePathFor = String Function(Directory skillDir);

/// Per-invocation state and orchestration for skill validation.
///
/// One session is constructed per CLI invocation (or embedded call). The
/// session aggregates configuration parameters, custom rules, ignores, and CLI overrides,
/// then orchestrates the validation of multiple target skill directories.
///
/// ## Path canonicalization contract
///
/// Pass paths in whatever form you have them. The session resolves each one as
/// it arrives, then compares absolute paths for the rest of the run, so a
/// result never depends on the directory the process started in.
///
/// Callers invoke [processIndividualSkill] for each `--skill` path and
/// [processSkillRoot] for each `--skills-directory` path, then optionally
/// [reportNoSkillsValidated] to emit the "no skills found" diagnostics.
/// The failure state of the session is exposed via [anyFailed] and [anySkillsValidated].
class ValidationSession {
  /// Creates a validation session with the specified configuration, overrides, and rules.
  ///
  /// * [config] is the parsed YAML configuration file settings.
  /// * [resolvedRuleConfigs] maps rule names to rule configuration patches (e.g., CLI-passed flags).
  /// * [ignoreFileOverride] specifies a custom file path containing lint ignores to load.
  /// * [customRules] contains programmatically injected custom skill rule checks.
  /// * [printWarnings] controls whether warnings are printed to stdout.
  /// * [fastFail] controls whether validation stops immediately on the first error.
  /// * [quiet] controls whether success messages and other info logs are silenced.
  /// * [generateBaseline] controls whether the validation should output/update baseline ignores.
  /// * [fix] controls whether to apply fixable rule modifications directly to files.
  /// * [fixApply] is the deprecated flag indicating if fixes should be automatically applied.
  // TODO(reidbaker): Remove deprecated fixApply parameter on next major version bump. #73
  /// * [format] specifies the output format for diagnostics ([OutputFormat.text], [OutputFormat.json], [OutputFormat.sarif]).
  /// * [pubArchiveLoader] lists the files pub publishes. Tests pass one with a
  ///   fake process runner.
  /// * [skillWriter] builds the [SkillWriter] that does the `--fix` file I/O.
  ///   Tests pass one that fails in ways the file system can't easily cause.
  ValidationSession({
    required this.config,
    // TODO(reidbaker): https://github.com/google/skills_lint.dart/issues/75
    @Deprecated('Use resolvedRuleConfigs instead')
    Map<String, AnalysisSeverity> resolvedRules = const {},
    Map<String, RuleConfigPatch> resolvedRuleConfigs = const {},
    required String? ignoreFileOverride,
    required this.customRules,
    required this.printWarnings,
    required this.fastFail,
    required this.quiet,
    required this.generateBaseline,
    required this.fix,
    // TODO(reidbaker): Remove deprecated fixApply parameter on next major version bump. #73
    required this.fixApply,
    this.format = OutputFormat.text,
    @visibleForTesting PubArchiveLoader? pubArchiveLoader,
    @visibleForTesting SkillWriter Function(Reporter reporter) skillWriter = SkillWriter.new,
  }) : _pubArchiveLoader = pubArchiveLoader ?? PubArchiveLoader(),
       _skillWriterFor = skillWriter,
       _reporter = createReporter(format, quiet: quiet, printWarnings: printWarnings),
       resolvedRuleConfigs = mergeDeprecatedRules(resolvedRules, resolvedRuleConfigs),
       ignoreFileOverride = _ingestOptionalPath(ignoreFileOverride) {
    _configResolver = RuleConfigResolver(
      globalRuleConfigs: config.ruleConfigs,
      targets: [
        for (final LintTargetConfig target in [
          ...config.directoryConfigs,
          ...config.individualSkillConfigs,
        ])
          AnchoredLintTarget(
            path: _ingestPath(target.path),
            ignoreFile: _ingestOptionalPath(target.ignoreFile),
            ruleConfigs: target.ruleConfigs,
          ),
      ],
      overrides: this.resolvedRuleConfigs,
      ignoreFileOverride: this.ignoreFileOverride,
    );
    _ignores = SessionIgnores(
      reporter: _reporter,
      generateBaseline: generateBaseline,
      defaultFileName: defaultIgnoreFileName,
    );
  }

  /// Anchors an externally supplied [rawPath] to the working directory.
  ///
  /// This is the only path ingestion point in the session. Every other member
  /// of this class works with the absolute, normalized paths it produces, so
  /// no other code path in this file may canonicalize. See [canonicalizePath]
  /// for the boundary contract.
  static String _ingestPath(String rawPath) =>
      canonicalizePath(rawPath, baseDirectory: Directory.current.path);

  /// The nullable companion to [_ingestPath].
  static String? _ingestOptionalPath(String? rawPath) =>
      rawPath == null ? null : _ingestPath(rawPath);

  /// Converts deprecated severity-only [deprecatedRules] into config
  /// patches and merges them with [configPatches].
  ///
  /// Returns an empty, unmodifiable const map when both inputs are empty.
  /// Throws an [ArgumentError] if both maps are non-empty.
  static Map<String, RuleConfigPatch> mergeDeprecatedRules(
    Map<String, AnalysisSeverity> deprecatedRules,
    Map<String, RuleConfigPatch> configPatches,
  ) {
    if (deprecatedRules.isEmpty && configPatches.isEmpty) {
      return const {};
    }
    if (deprecatedRules.isNotEmpty && configPatches.isNotEmpty) {
      throw ArgumentError(
        'Cannot specify both deprecated resolvedRules and new resolvedRuleConfigs. '
        'Please migrate all overrides to resolvedRuleConfigs.',
      );
    }
    final merged = Map<String, RuleConfigPatch>.from(configPatches);
    for (final MapEntry<String, AnalysisSeverity> entry in deprecatedRules.entries) {
      merged[entry.key] = RuleConfigPatch(severity: entry.value);
    }
    return merged;
  }

  final Configuration config;
  final Map<String, RuleConfigPatch> resolvedRuleConfigs;
  final String? ignoreFileOverride;
  final List<SkillRule> customRules;
  final bool printWarnings;
  final bool fastFail;
  final bool quiet;
  final bool generateBaseline;
  final bool fix;
  // TODO(reidbaker): Remove deprecated fixApply field on next major version bump. #73
  final bool fixApply;
  final OutputFormat format;
  final Reporter _reporter;
  final PubArchiveLoader _pubArchiveLoader;

  final SkillWriter Function(Reporter reporter) _skillWriterFor;

  final List<ValidationResult> _results = [];
  final List<_ValidatedSkill> _validatedSkills = [];
  bool _anySkillRenamed = false;

  /// All validation results collected during this session.
  List<ValidationResult> get results => List.unmodifiable(_results);

  /// Resolves rule configurations and ignore files from [config]'s anchored
  /// targets and caller overrides.
  late final RuleConfigResolver _configResolver;

  /// Owns ignore-file loading, saving, rename tracking, and stale reporting.
  late final SessionIgnores _ignores;

  /// Whether `--fix` failed to write a skill's fixes, which fails the run
  /// whatever the skill's diagnostics.
  bool _fixWriteFailed = false;

  /// Whether any recorded result has an unignored error.
  ///
  /// Every failure path records a result with an unignored error, except a
  /// `--fix` write failure, which [_fixWriteFailed] tracks separately.
  bool get _hasInvalidResult => _results.any((ValidationResult result) => !result.isValid);

  bool get anyFailed => _hasInvalidResult || _fixWriteFailed;
  bool get anySkillsValidated => _validatedSkills.isNotEmpty;

  /// Records a synthetic [Validator.pathDoesNotExist] error result in
  /// [_results].
  void _addPathErrorResult({
    required String file,
    required String message,
    String? markdownMessage,
    SourceRegion? region,
  }) {
    _results.add(
      ValidationResult(
        validationErrors: [
          ValidationError(
            ruleId: Validator.pathDoesNotExist,
            file: file,
            message: message,
            markdownMessage: markdownMessage,
            region: region,
            severity: AnalysisSeverity.error,
          ),
        ],
      ),
    );
  }

  /// Reports that the [kind] of target at [normalizedPath] does not exist,
  /// explained with where it came from, and marks the session failed.
  void _reportMissingTarget(
    MissingTargetKind kind,
    String normalizedPath, {
    required LintTargetConfig? declaredBy,
    required String? cliText,
  }) {
    final MissingTargetDiagnostic diagnostic = missingTargetDiagnostic(
      kind: kind,
      resolvedPath: normalizedPath,
      workingDirectory: Directory.current.path,
      declaration: declaredBy == null ? null : declarationOf(declaredBy),
      cliText: cliText,
    );
    _reporter.onNoSkillsFound(diagnostic.text);
    _addPathErrorResult(
      file: diagnostic.file,
      message: diagnostic.text,
      markdownMessage: diagnostic.markdown,
      region: diagnostic.region,
    );
  }

  /// Validates a single skill directory passed via `--skill` / `-s`.
  ///
  /// Returns `true` if the caller should continue iterating, `false` to
  /// stop. Only a real validation failure under [fastFail] returns `false`;
  /// a missing directory contributes to [anyFailed] but still allows the
  /// caller to continue.
  ///
  /// Pass [declaredBy] when the path came from a configuration target, or
  /// [cliText] with the path as typed when it came from the command line, so
  /// that a missing directory is explained in terms the user wrote.
  Future<bool> processIndividualSkill(
    String skillPath, {
    LintTargetConfig? declaredBy,
    String? cliText,
  }) async {
    final String normalizedSkillPath = _ingestPath(skillPath);
    _reporter.onDirectoryEvaluating(normalizedSkillPath);
    final skillDir = Directory(normalizedSkillPath);

    if (!skillDir.existsSync()) {
      _reportMissingTarget(
        MissingTargetKind.skill,
        normalizedSkillPath,
        declaredBy: declaredBy,
        cliText: cliText,
      );
      return true;
    }

    final String? localIgnoreFile = _configResolver.resolveIgnoreFile(normalizedSkillPath);
    final (:String ignorePath, :SkillsIgnores ignores) = await _ignores.loadForTarget(
      localIgnoreFile: localIgnoreFile,
      defaultDir: skillDir,
    );
    // Without a configured ignore file, the skill's own ignore file moves
    // with the skill directory when --fix renames it.
    final IgnorePathFor ignorePathFor = localIgnoreFile == null
        ? (Directory dir) => p.join(dir.path, defaultIgnoreFileName)
        : (Directory _) => ignorePath;
    final (:ValidationResult result, :bool shouldContinue) = await _processSkill(
      skillDir: skillDir,
      ignores: ignores,
      ignorePathFor: ignorePathFor,
    );

    final Directory effectiveSkillDir = result.context?.directory ?? skillDir;
    await _ignores.finishSkill(
      skillDir: effectiveSkillDir,
      ignorePath: ignorePathFor(effectiveSkillDir),
      ignores: ignores,
    );

    return shouldContinue;
  }

  /// Validates every skill directory under a root passed via
  /// `--skills-directory` / `-d`.
  ///
  /// Returns `true` if the caller should continue iterating, `false` to
  /// stop. Missing-root and listing-failure errors contribute to [anyFailed]
  /// but allow the caller to continue. After a successful iteration, returns
  /// `false` if [fastFail] is set and any failure has accumulated across the
  /// run so far.
  ///
  /// [declaredBy] and [cliText] describe where [rootPath] came from, as for
  /// [processIndividualSkill].
  Future<bool> processSkillRoot(
    String rootPath, {
    LintTargetConfig? declaredBy,
    String? cliText,
  }) async {
    final String normalizedRootPath = _ingestPath(rootPath);
    _reporter.onDirectoryEvaluating(normalizedRootPath);
    final rootDir = Directory(normalizedRootPath);

    if (!rootDir.existsSync()) {
      _reportMissingTarget(
        MissingTargetKind.skillsRoot,
        normalizedRootPath,
        declaredBy: declaredBy,
        cliText: cliText,
      );
      return true;
    }

    List<FileSystemEntity> entities;
    try {
      entities = await rootDir.list().toList();
    } on FileSystemException {
      final message = 'Failed to list children of: $normalizedRootPath';
      _reporter.onDirectoryError(normalizedRootPath, message);
      _addPathErrorResult(file: normalizedRootPath, message: message);
      return true;
    }
    entities.sort((a, b) => a.path.compareTo(b.path));

    final RootIgnores rootIgnores = _ignores.forRoot(rootDir);
    var stoppedEarly = false;

    for (final entity in entities) {
      if (entity is! Directory || p.basename(entity.path).startsWith('.')) {
        continue;
      }

      final bool shouldContinue = await _processRootSkillEntity(entity, rootIgnores);
      if (!shouldContinue) {
        stoppedEarly = true;
        break;
      }
    }

    if (stoppedEarly) {
      await rootIgnores.finishAfterFastFail();
    } else {
      await rootIgnores.finish();
    }
    await revalidateAfterRenames();

    // A `--fix` write failure fails the session via [anyFailed] without
    // stopping a root under [fastFail] when every result is valid.
    return !(_hasInvalidResult && fastFail);
  }

  /// Processes and validates a single skill directory ([entity]) located
  /// immediately inside a skills root directory.
  Future<bool> _processRootSkillEntity(Directory entity, RootIgnores rootIgnores) async {
    // The root directory is already anchored, so its children are absolute as well.
    final String normalizedSkillPath = p.normalize(entity.path);
    final String? localIgnoreFile = _configResolver.resolveIgnoreFile(normalizedSkillPath);
    final (:String ignorePath, :SkillsIgnores ignores) = await rootIgnores.loadForSkill(
      localIgnoreFile,
    );

    final (:bool shouldContinue, result: _) = await _processSkill(
      skillDir: entity,
      ignores: ignores,
      ignorePathFor: (Directory _) => ignorePath,
    );
    return shouldContinue;
  }

  /// Reports each entry in [Configuration.parsingErrors] of [config], and
  /// each rule name supplied in code that names no configurable rule, as a
  /// warning. Does not mark the session as failed.
  ///
  /// [ConfigParser] leaves unknown names out of what it parses, so any left in
  /// [config] came from a [Configuration] built in code.
  void reportConfigurationWarnings() => [
    ...config.parsingErrors,
    ...unknownRuleMessages(config.ruleConfigs, context: 'Global rules', customRules: customRules),
    for (final LintTargetConfig target in config.directoryConfigs)
      ...unknownRuleMessages(
        target.ruleConfigs,
        context: 'Directory entry rules for "${target.path}"',
        customRules: customRules,
      ),
    for (final LintTargetConfig target in config.individualSkillConfigs)
      ...unknownRuleMessages(
        target.ruleConfigs,
        context: 'Individual skill entry rules for "${target.path}"',
        customRules: customRules,
      ),
    ...unknownRuleMessages(
      resolvedRuleConfigs,
      context: 'resolvedRuleConfigs',
      customRules: customRules,
    ),
  ].forEach(_reporter.onConfigurationWarning);

  /// If no skills were validated across the whole run, emit appropriate
  /// diagnostics and mark the session as failed.
  void reportNoSkillsValidated(List<String> rootPaths) {
    if (anySkillsValidated) {
      return;
    }

    var foundSingleSkillPassedToD = false;
    for (final rootPath in rootPaths) {
      final String expandedRootPath = _ingestPath(rootPath);
      final skillMdFile = File(p.join(expandedRootPath, SkillContext.skillFileName));
      if (skillMdFile.existsSync()) {
        final message =
            'Directory "$expandedRootPath" appears to be an individual skill. '
            'Use --skill / -s instead of -d / --skills-directory.';
        _reporter.onIndividualSkillHint(message);
        _addPathErrorResult(file: expandedRootPath, message: message);
        foundSingleSkillPassedToD = true;
      }
    }
    if (!foundSingleSkillPassedToD) {
      const message = 'No skills found to validate in the specified directories.';
      _reporter.onNoSkillsFound(message);
      _addPathErrorResult(file: rootPaths.isNotEmpty ? rootPaths.first : '.', message: message);
    }
  }

  // TODO(reidbaker): https://github.com/google/skills_lint.dart/issues/75
  @Deprecated('Use resolveRuleConfigsForPath instead')
  Map<String, AnalysisSeverity> resolveRulesForPath(String path) {
    return resolveRuleConfigsForPath(
      path,
    ).map((String key, RuleConfig value) => MapEntry(key, value.severity));
  }

  @visibleForTesting
  Map<String, RuleConfig> resolveRuleConfigsForPath(String path) =>
      _configResolver.resolveRuleConfigs(_ingestPath(path));

  @visibleForTesting
  String? resolveIgnoreFile(String path) => _configResolver.resolveIgnoreFile(_ingestPath(path));

  /// The `file_name` a baseline entry stores for an error that a rule reported
  /// on [errorFile] while validating [skillDir].
  ///
  /// For a path at or inside [skillDir], this is relative to it and uses `/`,
  /// such as `SKILL.md`, `references/guide.md`, or `.` for the directory
  /// itself. Any other path comes back normalized but otherwise unchanged.
  ///
  /// [pathContext] defaults to the host's.
  @visibleForTesting
  static String baselineFileName(String errorFile, Directory skillDir, {p.Context? pathContext}) =>
      ignore_matching.baselineFileName(errorFile, skillDir, pathContext: pathContext);

  /// Validates [skillDir], applies fixes if requested, records the result in
  /// [_results] and [_validatedSkills], and updates [ignores] in memory when
  /// [generateBaseline] is set.
  ///
  /// [skillDir] must hold an already-anchored path. [ignorePathFor] locates
  /// the ignore file for a skill directory, allowing a per-skill default file
  /// to move with the directory when `--fix` renames it.
  ///
  /// Does not save [ignores] or report stale entries.
  Future<({ValidationResult result, bool shouldContinue})> _processSkill({
    required Directory skillDir,
    required SkillsIgnores ignores,
    required IgnorePathFor ignorePathFor,
  }) async {
    final String normalizedSkillPath = p.normalize(skillDir.path);
    final Map<String, RuleConfig> resolvedConfigs = _configResolver.resolveRuleConfigs(
      normalizedSkillPath,
    );
    final validator = Validator(ruleConfigs: resolvedConfigs, customRules: customRules);
    final String skillName = p.basename(skillDir.path);
    final List<IgnoreEntry> skillIgnores = ignores.skills[skillName] ?? [];

    final ValidationResult result = await _validateSingleSkill(
      skillDir: skillDir,
      validator: validator,
      skillIgnores: skillIgnores,
    );

    final ValidationResult finalResult = await _applyFixesIfNeeded(
      skillDir: skillDir,
      result: result,
      validator: validator,
      skillIgnores: skillIgnores,
      ignores: ignores,
      ignorePathFor: ignorePathFor,
    );

    final int resultIndex = _results.length;
    _results.add(finalResult);
    final Directory effectiveSkillDir = finalResult.context?.directory ?? skillDir;
    final String effectiveName = p.basename(effectiveSkillDir.path);
    final String effectiveIgnorePath = ignorePathFor(effectiveSkillDir);
    _validatedSkills.add(
      _ValidatedSkill(
        resultIndex: resultIndex,
        skillDir: effectiveSkillDir,
        validator: validator,
        ignores: ignores,
        ignorePath: effectiveIgnorePath,
      ),
    );
    if (fixApply && identical(finalResult, result)) {
      _reporter.onSkillValidationComplete(result);
    }

    if (generateBaseline) {
      ignore_matching.updateBaselineForSkill(
        ignores,
        finalResult,
        effectiveName,
        effectiveSkillDir,
      );
    }

    return (result: finalResult, shouldContinue: finalResult.isValid || !fastFail);
  }

  /// Validates [skillDir] with [validator] and marks diagnostics covered by
  /// [skillIgnores].
  Future<ValidationResult> _validateAndApplyIgnores({
    required Directory skillDir,
    required Validator validator,
    required List<IgnoreEntry> skillIgnores,
  }) async {
    final ValidationResult result = await validator.validate(
      skillDir,
      pubArchive: await _pubArchiveFor(skillDir, validator),
    );
    ignore_matching.applyIgnores(result, skillIgnores, skillDir);
    return result;
  }

  Future<ValidationResult> _validateSingleSkill({
    required Directory skillDir,
    required Validator validator,
    required List<IgnoreEntry> skillIgnores,
  }) async {
    final String skillName = p.basename(skillDir.path);
    _reporter.onSkillEvaluating(skillName);
    final ValidationResult result = await _validateAndApplyIgnores(
      skillDir: skillDir,
      validator: validator,
      skillIgnores: skillIgnores,
    );
    // With --fix, the result that counts is the one after the fixes are done.
    if (!fixApply) {
      _reporter.onSkillValidationComplete(result);
    }
    return result;
  }

  /// The files pub publishes for the package that holds [skillDir], or
  /// `null` when no rule in [validator] needs them.
  ///
  /// Building the archive runs `dart pub publish`, so the session does it
  /// only for skills that enable [PubArchiveIncludesSkillRule].
  Future<PubArchive?> _pubArchiveFor(Directory skillDir, Validator validator) async {
    final bool needsArchive = validator.rules.any(
      (SkillRule rule) => rule.name == PubArchiveIncludesSkillRule.ruleName,
    );
    if (!needsArchive) {
      return null;
    }
    return _pubArchiveLoader.archiveFor(skillDir);
  }

  Future<ValidationResult> _applyFixesIfNeeded({
    required Directory skillDir,
    required ValidationResult result,
    required Validator validator,
    required List<IgnoreEntry> skillIgnores,
    required SkillsIgnores ignores,
    required IgnorePathFor ignorePathFor,
  }) async {
    if (!fix && !fixApply) {
      return result;
    }

    final SkillContext? context = result.context;
    if (context == null) {
      return result;
    }

    final skillMdFile = File(p.join(skillDir.path, SkillContext.skillFileName));
    if (!skillMdFile.existsSync()) {
      return result;
    }

    final SkillFixer fixer = _fixerFor(validator, skillIgnores, skillDir);
    final SkillWriter writer = _skillWriterFor(_reporter);
    final String currentDirectoryName = p.basename(skillDir.path);

    // Plan as if the directory can follow a changed `name`. If it can't, plan
    // again under the current name: the fixes that need the rename drop out,
    // and the others still land.
    FixOutcome outcome = await fixer.fix(result);
    ApplyResult applied = writer.preflight(skillDir, outcome.directoryName);
    if (applied is RenameBlocked) {
      outcome = await _planWithoutRename(fixer, result, applied);
    }
    if (fixApply && outcome.content != context.rawContent) {
      applied = await writer.apply(skillDir, outcome.content, outcome.directoryName);
      if (applied is RenameBlocked) {
        // Only the rename failed, before anything was written.
        outcome = await _planWithoutRename(fixer, result, applied);
        if (outcome.content != context.rawContent) {
          // The new plan keeps the directory name, so this apply only writes.
          applied = await writer.apply(skillDir, outcome.content, outcome.directoryName);
        }
      }
    }

    for (final SkippedFix skipped in outcome.skippedFixes) {
      _reporter.onFixSkipped(currentDirectoryName, skipped);
    }
    if (!outcome.settled) {
      _reporter.onFixesDidNotSettle(skillName: currentDirectoryName, passes: SkillFixer.maxPasses);
    }
    if (outcome.content == context.rawContent) {
      return result;
    }

    if (!fixApply) {
      _reporter.onDryRunProposed(
        skillName: currentDirectoryName,
        targetSkillName: outcome.directoryName,
        originalContent: context.rawContent,
        currentContent: outcome.content,
      );
      _reporter.onFixedSkillValidationComplete(outcome.result, dryRun: true);
      return result;
    }

    return _finishApply(
      applied: applied,
      skillDir: skillDir,
      result: result,
      appliedRuleNames: outcome.appliedRuleNames,
      validator: validator,
      ignores: ignores,
      skillIgnores: skillIgnores,
      ignorePathFor: ignorePathFor,
    );
  }

  /// Updates the session after [SkillWriter.apply] returned [applied] for
  /// [skillDir], and returns the result that counts for the skill.
  Future<ValidationResult> _finishApply({
    required ApplyResult applied,
    required Directory skillDir,
    required ValidationResult result,
    required List<String> appliedRuleNames,
    required Validator validator,
    required SkillsIgnores ignores,
    required List<IgnoreEntry> skillIgnores,
    required IgnorePathFor ignorePathFor,
  }) async {
    final String currentDirectoryName = p.basename(skillDir.path);
    // A failed write leaves the skill renamed only if undoing the rename
    // failed too.
    final Directory dirAfter = switch (applied) {
      Applied(:final Directory dir) || WriteFailed(:final Directory dir) => dir,
      RenameBlocked() => skillDir,
    };
    if (dirAfter.path != skillDir.path) {
      _onSkillRenamed(
        oldName: currentDirectoryName,
        renamedDir: dirAfter,
        ignores: ignores,
        oldIgnorePath: ignorePathFor(skillDir),
        ignorePath: ignorePathFor(dirAfter),
      );
    }
    if (applied is Applied) {
      _reporter.onFixesWritten(currentDirectoryName, ruleNames: appliedRuleNames);
    } else {
      // SKILL.md wasn't written. SkillWriter reported why, and the run fails.
      _fixWriteFailed = true;
      if (dirAfter.path == skillDir.path) {
        return result;
      }
    }
    // A skill left renamed is validated where it is, so the caller saves its
    // ignore file and the re-check finds it there.
    return _revalidateFixed(validator, dirAfter, ignores, skillIgnores);
  }

  /// Validates the skill in [dir] after `--fix` touched it, with the ignore
  /// entries stored under its current name, and reports the result.
  Future<ValidationResult> _revalidateFixed(
    Validator validator,
    Directory dir,
    SkillsIgnores ignores,
    List<IgnoreEntry> skillIgnores,
  ) async {
    final List<IgnoreEntry> fixedIgnores = ignores.skills[p.basename(dir.path)] ?? skillIgnores;
    final ValidationResult newResult = await _validateAndApplyIgnores(
      skillDir: dir,
      validator: validator,
      skillIgnores: fixedIgnores,
    );
    _reporter.onFixedSkillValidationComplete(newResult);
    return newResult;
  }

  /// Updates the session after `--fix` renamed the skill [oldName] to
  /// [renamedDir].
  ///
  /// Moves the skill's ignore entries in [ignores] to the new name, marks the
  /// ignore file at [ignorePath] to be saved, drops the cached archive, which
  /// lists files by path, and asks for every skill to be checked again.
  ///
  /// The ignore file was at [oldIgnorePath] before the rename. When it moved
  /// with the skill, its load problems move to [ignorePath], so that saving
  /// still reports which entries cannot be carried over.
  void _onSkillRenamed({
    required String oldName,
    required Directory renamedDir,
    required SkillsIgnores ignores,
    required String oldIgnorePath,
    required String ignorePath,
  }) {
    _anySkillRenamed = true;
    _pubArchiveLoader.clear();
    _ignores.recordRename(
      oldName: oldName,
      newName: p.basename(renamedDir.path),
      ignores: ignores,
      oldIgnorePath: oldIgnorePath,
      ignorePath: ignorePath,
    );
  }

  /// The fixer for the skill in [skillDir], which counts only diagnostics
  /// that [skillIgnores] don't cover.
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
          _reporter.onFixFailed(ruleName: ruleName, error: error);
        }
      },
    );
  }

  /// Plans the fixes for [result] again under the current directory name,
  /// after [blocked] stopped a planned rename.
  ///
  /// Each fix dropped because it needs the rename carries the reason from
  /// [blocked].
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

  /// Emits the formatted validation output (SARIF or JSON) to [sink] (defaults to [stdout]).
  void emitFormattedOutput([StringSink? sink]) {
    if (sink != null) {
      createReporter(format, out: sink).onSessionComplete(_results, customRules: customRules);
    } else {
      _reporter.onSessionComplete(_results, customRules: customRules);
    }
  }

  /// Formats all accumulated validation results according to [format].
  String formatOutput({bool pretty = true}) {
    switch (format) {
      case OutputFormat.sarif:
        return toSarifJson(pretty: pretty);
      case OutputFormat.json:
        return toJsonOutput(pretty: pretty);
      case OutputFormat.text:
        return toTextOutput();
    }
  }

  /// Formats the accumulated validation results as human-readable text.
  String toTextOutput() {
    final buffer = StringBuffer();
    final textReporter = TextReporter(
      out: buffer,
      err: buffer,
      quiet: quiet,
      printWarnings: printWarnings,
    );
    for (final ValidationResult result in _results) {
      final String skillName = result.context != null
          ? p.basename(result.context!.directory.path)
          : 'skill';
      textReporter.onSkillEvaluating(skillName);
      textReporter.onSkillValidationComplete(result);
    }
    return buffer.toString();
  }

  /// Serializes the accumulated validation results as a SARIF JSON string.
  String toSarifJson({bool pretty = true, String? toolVersion, String? rootDirectory}) =>
      encodeSarifResults(
        _results,
        customRules: customRules,
        pretty: pretty,
        toolVersion: toolVersion,
        rootDirectory: rootDirectory,
      );

  /// Serializes the accumulated validation results as a raw JSON array string.
  String toJsonOutput({bool pretty = true}) => encodeJsonResults(_results, pretty: pretty);

  /// Re-validates every processed skill from disk after a `--fix` run that
  /// renamed at least one skill directory.
  ///
  /// Renaming a later skill can break a relative link in a sibling skill that
  /// was already validated. Re-validating once after all renames catches any
  /// new diagnostics, reports them, and updates [results] and [anyFailed].
  /// It runs only when at least one skill directory was renamed and more
  /// than one skill was validated.
  Future<void> revalidateAfterRenames() async {
    if (!_anySkillRenamed || _validatedSkills.length <= 1) {
      return;
    }
    _anySkillRenamed = false;
    _reporter.onRecheckAfterRenames();
    final baselinesToSave = <String, SkillsIgnores>{};
    // The renames changed files on disk, so an archive built earlier may be
    // stale.
    _pubArchiveLoader.clear();

    for (final _ValidatedSkill entry in _validatedSkills) {
      // A skill that --fix renamed is listed under its new directory, so a
      // missing directory means something outside this run removed it.
      if (!entry.skillDir.existsSync()) {
        continue;
      }
      final String skillName = p.basename(entry.skillDir.path);
      final List<IgnoreEntry> skillIgnores = entry.ignores.skills[skillName] ?? const [];
      final ValidationResult previous = _results[entry.resultIndex];
      final ValidationResult fresh = await _validateAndApplyIgnores(
        skillDir: entry.skillDir,
        validator: entry.validator,
        skillIgnores: skillIgnores,
      );
      _results[entry.resultIndex] = fresh;

      if (generateBaseline) {
        ignore_matching.updateBaselineForSkill(entry.ignores, fresh, skillName, entry.skillDir);
        baselinesToSave[entry.ignorePath] = entry.ignores;
      }

      if (!_sameDiagnostics(previous, fresh)) {
        _reporter.onSkillEvaluating(skillName);
        _reporter.onFixedSkillValidationComplete(fresh);
      }
    }

    for (final MapEntry<String, SkillsIgnores> saveEntry in baselinesToSave.entries) {
      await _ignores.save(saveEntry.key, saveEntry.value);
    }
  }

  static bool _sameDiagnostics(ValidationResult a, ValidationResult b) =>
      _sameStrings(a.errors, b.errors) && _sameStrings(a.warnings, b.warnings);

  static bool _sameStrings(List<String> a, List<String> b) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }
}

class _ValidatedSkill {
  const _ValidatedSkill({
    required this.resultIndex,
    required this.skillDir,
    required this.validator,
    required this.ignores,
    required this.ignorePath,
  });

  final int resultIndex;
  final Directory skillDir;
  final Validator validator;
  final SkillsIgnores ignores;
  final String ignorePath;
}
