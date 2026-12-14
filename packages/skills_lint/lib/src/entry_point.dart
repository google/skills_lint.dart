// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// @docImport 'models/validation_result.dart';
library;

import 'dart:io';

import 'package:io/io.dart' show ExitCode;
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

import 'cli_options.dart';
import 'config_parser.dart';
import 'config_problem_report.dart';
import 'config_source.dart';
import 'logger.dart';
import 'missing_defaults_exception.dart';
import 'models/analysis_severity.dart';
import 'models/config_notification.dart';
import 'models/config_problem.dart';
import 'models/output_format.dart';
import 'models/rule_config.dart';
import 'models/skill_rule.dart';
import 'models/validation_error.dart';
import 'models/validation_result.dart';
import 'models/validation_target.dart';
import 'path_utils.dart';
import 'reporters/error_prefixes.dart';
import 'reporters/json_reporter.dart';
import 'reporters/sarif_reporter.dart';
import 'validation_session.dart';
import 'version.dart';

const String _defaultClaudeSkillsDir = '.claude/skills';
const String _defaultAgentsSkillsDir = '.agents/skills';

/// User-visible notice that the `--fix-apply` alias is deprecated.
///
/// Exposed (not `_`-prefixed) so integration tests can assert it appears on
/// stderr when the alias is used.
const fixApplyDeprecationMsg =
    '--fix-apply is deprecated; use --fix instead. '
    'Pass --fix --dry-run to preview changes without writing.';

/// Welcoming first-run guide shown when no args are passed and no default
/// skills directory exists. Exposed so integration tests can assert the
/// exact greeting (drift here changes the new-user experience).
const firstRunGuideMsg =
    '''
skills_lint: a linter for Agent Skills (SKILL.md).

No skills were found to validate. Get started in one of three ways:

  1. Lint a single skill directory:
       dart run skills_lint --skill ./path/to/my-skill

  2. Lint every skill under a root directory:
       dart run skills_lint --skills-directory ./path/to/skills-root

  3. Drop a skill into one of the auto-discovered default paths
     (relative to the current directory) and re-run with no flags:
       $_defaultClaudeSkillsDir/<my-skill>/SKILL.md
       $_defaultAgentsSkillsDir/<my-skill>/SKILL.md

For repo-wide config, create $defaultConfigFileName with a
`skills_lint.directories` entry.

Spec: https://agentskills.io/specification
Run with --help to see every flag.''';

/// Configures the root logger to route log events to stdout/stderr.
void _setupLogger() {
  Logger.root.level = Level.ALL;
  Logger.root.onRecord.listen((record) {
    if (record.level >= Level.WARNING) {
      stderr.writeln(record.message);
    } else {
      stdout.writeln(record.message);
    }
  });
}

/// Main entrypoint execution logic for the CLI tool.
///
/// Parses arguments and runs validation on the specified directory.
Future<void> runApp(List<String> args) async {
  _setupLogger();

  final CliOptions options;
  switch (parseCliArgs(args)) {
    case ShowVersion():
      stdout.writeln(packageVersion);
      return;
    case ShowUsage():
      stdout.writeln(cliUsageText());
      return;
    case CliUsageError(:final String message):
      _printUsageError(message);
      exitCode = ExitCode.usage.code;
      return;
    case RunCli(options: final CliOptions parsed):
      options = parsed;
  }

  final Configuration? config = await _loadConfig(
    configPath: options.configPath,
    ignoreConfig: options.ignoreConfig,
    allowMisconfiguredKeys: options.allowMisconfiguredKeys,
    quiet: options.quiet,
    format: options.format,
  );
  if (config == null) {
    // Errors in a skill exit with 1. Configuration errors exit with 78, so
    // callers can tell the two apart.
    exitCode = ExitCode.config.code;
    return;
  }

  if (options.usedDeprecatedFixApply) {
    stderr.writeln(fixApplyDeprecationMsg);
  }

  // Do not resolve target paths here. [validateSkillsInternal] anchors them in
  // one place, so a flag and a programmatic call resolve the same string to
  // the same directory.
  var success = false;
  try {
    success = await validateSkillsInternal(
      skillDirPaths: options.skillDirPaths,
      individualSkillPaths: options.individualSkillPaths,
      resolvedRuleConfigs: options.resolvedRuleConfigs,
      printWarnings: options.printWarnings,
      fastFail: options.fastFail,
      quiet: options.quiet,
      generateBaseline: options.generateBaseline,
      fix: options.previewFixes,
      fixApply: options.writeFixes,
      ignoreFileOverride: options.ignoreFileOverride,
      allowWrite: options.allowWrite,
      config: config,
      format: options.format,
    );
    if (success) {
      exitCode = 0;
    } else {
      exitCode = 1;
    }
  } on MissingDefaultsException catch (_) {
    if (options.format != OutputFormat.text) {
      stderr.writeln(firstRunGuideMsg);
    } else {
      stdout.writeln(firstRunGuideMsg);
    }
    exitCode = ExitCode.usage.code;
  }
}

Future<Configuration?> _loadConfig({
  required String? configPath,
  required bool ignoreConfig,
  required bool allowMisconfiguredKeys,
  required bool quiet,
  required OutputFormat format,
}) async {
  final Configuration config;
  if (ignoreConfig) {
    config = const Configuration();
  } else {
    try {
      config = await ConfigParser.loadConfig(path: configPath);
    } on FileSystemException catch (e) {
      _reportFatalConfigReadError(e, format: format, configPath: configPath);
      return null;
    }
  }
  if (ignoreConfig && !quiet && format == OutputFormat.text) {
    skillsLintLogger.info('Ignoring configuration file due to ${CliOptions.ignoreConfigFlag} flag');
  }

  if (config.parsingErrors.isEmpty) {
    return config;
  }
  if (allowMisconfiguredKeys) {
    skillsLintLogger.warning(
      'DEPRECATION WARNING: --${CliOptions.allowMisconfiguredKeysFlag} is deprecated and will be removed in a future release. Fix misconfigured configuration keys rather than bypassing validation.',
    );
    skillsLintLogger.warning(configProblemReport(configProblemsOf(config), ignored: true));
    return config;
  }
  _reportFatalConfigProblems(configProblemsOf(config), format: format, configPath: configPath);
  return null;
}

void _reportFatalConfigReadError(
  FileSystemException error, {
  required OutputFormat format,
  required String? configPath,
}) {
  final String file = error.path ?? resolveConfigPath(path: configPath);
  switch (format) {
    case OutputFormat.json:
      _writeConfigErrorsJson([ConfigProblem(error.message)], fallbackFile: file);
    case OutputFormat.text:
      skillsLintLogger.severe('${ErrorPrefixes.user} ${error.message} (${error.path})');
    case OutputFormat.sarif:
      skillsLintLogger.severe('${ErrorPrefixes.user} ${error.message} (${error.path})');
      _writeConfigErrorSarif([
        ConfigNotification(severity: AnalysisSeverity.error, message: error.message, file: file),
      ]);
  }
}

void _reportFatalConfigProblems(
  List<ConfigProblem> problems, {
  required OutputFormat format,
  required String? configPath,
}) {
  switch (format) {
    case OutputFormat.json:
      _writeConfigErrorsJson(problems, fallbackFile: resolveConfigPath(path: configPath));
    case OutputFormat.text:
      skillsLintLogger.severe(configProblemReport(problems, ignored: false));
    case OutputFormat.sarif:
      skillsLintLogger.severe(configProblemReport(problems, ignored: false));
      _writeConfigErrorSarif([
        for (final ConfigProblem problem in problems)
          ConfigNotification.fromProblem(problem, severity: AnalysisSeverity.error),
      ]);
  }
}

/// Writes a SARIF log with no results and with [configNotifications], so that
/// standard output holds a valid SARIF document when `skills_lint` does not run.
void _writeConfigErrorSarif(List<ConfigNotification> configNotifications) {
  SarifReporter(
    out: stdout,
    err: stderr,
  ).onSessionComplete(const [], configNotifications: configNotifications);
}

/// Writes one [_invalidConfigurationRuleId] error per problem in [problems] to
/// standard output as `--format=json` results, so JSON consumers see why
/// `skills_lint` exited 78 without reading standard error.
///
/// A problem without a location is reported against [fallbackFile].
void _writeConfigErrorsJson(List<ConfigProblem> problems, {required String fallbackFile}) {
  final result = ValidationResult(
    validationErrors: [
      for (final problem in problems)
        ValidationError(
          ruleId: _invalidConfigurationRuleId,
          file: problem.file ?? fallbackFile,
          message: problem.message,
          severity: AnalysisSeverity.error,
          region: problem.region,
        ),
    ],
  );
  JsonReporter(out: stdout, err: stderr).onSessionComplete([result]);
}

/// The `ruleId` of each `--format=json` result for a configuration error.
///
/// It names no rule, so it can't be disabled or ignored.
const String _invalidConfigurationRuleId = 'invalid-configuration';

/// Validates skills based on the provided configuration.
///
/// This is the public entrypoint for executing skill validation and emitting
/// formatted diagnostic output. When [format] is set to [OutputFormat.sarif] or
/// [OutputFormat.json], structured output is written directly to standard output.
///
/// Callers who need access to validation output without console emission should
/// instantiate [ValidationSession] directly and query [ValidationSession.results]
/// for the structured [ValidationResult]s, or [ValidationSession.toSarifJson] and
/// [ValidationSession.toJsonOutput] for the serialized forms.
///
/// [skillDirPaths] is a list of directories containing multiple skills.
/// [individualSkillPaths] is a list of paths to individual skill directories.
/// [resolvedRules] is a map of rule names to their severity overrides.
/// [resolvedRuleConfigs] maps rule names to severity and parameter overrides.
/// Each key that names no built-in rule is printed to standard error as a
/// `Configuration warning:` line.
/// [printWarnings] controls whether to print validation warnings.
/// [fastFail] causes validation to stop after the first failing skill.
/// Cannot be combined with [generateBaseline].
/// [quiet] suppresses non-error/warning output.
/// [generateBaseline] writes current errors to a baseline file instead of reporting them.
/// [ignoreFileOverride] is an optional path to a baseline file to use.
/// [allowWrite] lists directories that `--fix` and baseline writes may also
/// land in beyond the scanned directories.
/// [config] is the loaded configuration. Each entry in its
/// [Configuration.parsingErrors], and each rule name in a [Configuration]
/// built in code that names no built-in rule, is printed to standard error as
/// a `Configuration warning:` line and does not make validation fail. The
/// `skills_lint` command fails on [Configuration.parsingErrors], so a caller
/// that must fail on a broken configuration checks that
/// [Configuration.parsingErrors] is empty.
/// [customRules] contains programmatically injected custom skill rule checks.
/// [format] specifies the output format for diagnostics (`text`, `json`, `sarif`).
///
/// Throws an [ArgumentError] if flags that are incompatible are used.
///
/// Returns a [Future] that resolves to `true` if all skills validated successfully
/// (or if [generateBaseline] is `true`), and `false` if any validation failures
/// were encountered. Is `false` whenever writing an ignore file fails or a
/// write is refused because the target is outside the scanned directories.
Future<bool> validateSkills({
  List<String> skillDirPaths = const [],
  List<String> individualSkillPaths = const [],
  @Deprecated('Use resolvedRuleConfigs instead')
  Map<String, AnalysisSeverity> resolvedRules = const {},
  Map<String, RuleConfigPatch> resolvedRuleConfigs = const {},
  bool printWarnings = true,
  bool fastFail = false,
  bool quiet = false,
  bool generateBaseline = false,
  String? ignoreFileOverride,
  List<String> allowWrite = const [],
  Configuration? config,
  List<SkillRule> customRules = const [],
  OutputFormat format = OutputFormat.text,
}) {
  return validateSkillsInternal(
    skillDirPaths: skillDirPaths,
    individualSkillPaths: individualSkillPaths,
    resolvedRuleConfigs: ValidationSession.mergeDeprecatedRules(resolvedRules, resolvedRuleConfigs),
    printWarnings: printWarnings,
    fastFail: fastFail,
    quiet: quiet,
    generateBaseline: generateBaseline,
    ignoreFileOverride: ignoreFileOverride,
    allowWrite: allowWrite,
    config: config,
    customRules: customRules,
    format: format,
    warnOnParsingErrors: true,
  );
}

/// Internal implementation of skill validation that supports fixing.
///
/// Kept internal to avoid exposing experimental fix parameters in the public API.
///
/// When [warnOnParsingErrors] is true,
/// [ValidationSession.reportConfigurationWarnings] reports configuration and
/// unknown-rule warnings.
///
/// Returns `true` if all validations passed (or if generating a baseline
/// without a failed or refused write), `false` otherwise.
@visibleForTesting
Future<bool> validateSkillsInternal({
  List<String> skillDirPaths = const [],
  List<String> individualSkillPaths = const [],
  Map<String, RuleConfigPatch> resolvedRuleConfigs = const {},
  bool printWarnings = true,
  bool fastFail = false,
  bool quiet = false,
  bool generateBaseline = false,
  bool fix = false,
  // TODO(reidbaker): Remove deprecated fixApply parameter on next major version bump. #73
  bool fixApply = false,
  String? ignoreFileOverride,
  List<String> allowWrite = const [],
  Configuration? config,
  List<SkillRule> customRules = const [],
  OutputFormat format = OutputFormat.text,
  // TODO(reidbaker): https://github.com/google/skills_lint.dart/issues/152 - remove this flag when config errors fail validateSkills.
  bool warnOnParsingErrors = false,
}) async {
  if (hasInvalidFixFormatCombination(fix: fix || fixApply, format: format)) {
    throw ArgumentError(
      'Cannot combine fixing with output format "${format.name}". '
      'Applying fixes modifies files described by the report.',
    );
  }

  // The CLI and API boundary: everything below this point works with absolute,
  // normalized paths. See [canonicalizePath] for the boundary contract.
  final String workingDirectory = Directory.current.path;
  final List<String> canonicalIndividualSkillPaths = canonicalizePaths(
    individualSkillPaths,
    baseDirectory: workingDirectory,
  );
  final List<String> canonicalSkillDirPaths = canonicalizePaths(
    skillDirPaths,
    baseDirectory: workingDirectory,
  );
  final String? canonicalIgnoreFileOverride = canonicalizePathOrNull(
    ignoreFileOverride,
    baseDirectory: workingDirectory,
  );
  final List<String> canonicalAllowWrite = canonicalizePaths(
    allowWrite,
    baseDirectory: workingDirectory,
  );

  // Construct the session before discovering targets so incompatible option
  // combinations (such as fastFail with generateBaseline) throw ArgumentError
  // instead of MissingDefaultsException when no default directories exist.
  final session = ValidationSession(
    config: config ?? const Configuration(),
    resolvedRuleConfigs: resolvedRuleConfigs,
    ignoreFileOverride: canonicalIgnoreFileOverride,
    customRules: customRules,
    printWarnings: printWarnings,
    fastFail: fastFail,
    quiet: quiet,
    generateBaseline: generateBaseline,
    fix: fix,
    fixApply: fixApply,
    format: format,
    allowWrite: canonicalAllowWrite,
  );

  final bool hasCliTargets =
      canonicalSkillDirPaths.isNotEmpty || canonicalIndividualSkillPaths.isNotEmpty;
  final List<ValidationTarget> effectiveIndividualSkills = [
    ..._commandLineTargets(individualSkillPaths, canonicalIndividualSkillPaths),
    if (config != null && !hasCliTargets)
      for (final LintTargetConfig target in config.individualSkillConfigs)
        ValidationTarget.fromConfiguration(target),
  ];

  final List<ValidationTarget> effectiveSkillDirs = _getEffectiveSkillDirs(
    skillDirs: _commandLineTargets(skillDirPaths, canonicalSkillDirPaths),
    individualSkillPaths: canonicalIndividualSkillPaths,
    config: config,
    workingDirectory: workingDirectory,
  );

  _reportConfigurationWarnings(session, enabled: warnOnParsingErrors);

  for (final skill in effectiveIndividualSkills) {
    final bool keepGoing = await session.processIndividualSkill(
      skill.path,
      declaredBy: skill.declaredBy,
      cliText: skill.cliText,
    );
    if (!keepGoing) {
      break;
    }
  }
  if (session.anyFailed && fastFail) {
    session.reportStaleIgnores();
    if (format != OutputFormat.text) {
      session.emitFormattedOutput();
    }
    return false;
  }

  for (final root in effectiveSkillDirs) {
    final bool keepGoing = await session.processSkillRoot(
      root.path,
      declaredBy: root.declaredBy,
      cliText: root.cliText,
    );
    if (!keepGoing) {
      break;
    }
  }

  await session.revalidateAfterRenames();
  session.reportStaleIgnores();
  session.reportNoSkillsValidated([for (final root in effectiveSkillDirs) root.path]);

  if (format != OutputFormat.text) {
    session.emitFormattedOutput();
  }

  if (generateBaseline) {
    // A baseline run passes even with findings, unless a write failed or was
    // refused.
    return !writeFailedInSession(session);
  }
  return !session.anyFailed;
}

/// Calls [ValidationSession.reportConfigurationWarnings] on [session] when
/// [enabled] is true.
void _reportConfigurationWarnings(ValidationSession session, {required bool enabled}) {
  if (enabled) {
    session.reportConfigurationWarnings();
  }
}

/// Pairs each of [canonicalPaths] with the [rawPaths] entry it came from.
List<ValidationTarget> _commandLineTargets(List<String> rawPaths, List<String> canonicalPaths) => [
  for (final (int i, String path) in canonicalPaths.indexed)
    ValidationTarget.fromCommandLine(path, typed: rawPaths[i]),
];

/// Computes the list of skill directories to validate.
///
/// If [skillDirs] is empty, falls back to configured directories, and then to
/// default locations ([_defaultClaudeSkillsDir], [_defaultAgentsSkillsDir])
/// resolved against [workingDirectory].
/// Throws [MissingDefaultsException] if no directories are found.
List<ValidationTarget> _getEffectiveSkillDirs({
  required List<ValidationTarget> skillDirs,
  required List<String> individualSkillPaths,
  required String workingDirectory,
  Configuration? config,
}) {
  final effectiveSkillDirs = List<ValidationTarget>.from(skillDirs);

  if (effectiveSkillDirs.isEmpty && individualSkillPaths.isEmpty) {
    // If the config specifies any targets (even if it's only individual_skills
    // and directories is empty), we avoid the default directory fallback.
    if (config != null &&
        (config.directoryConfigs.isNotEmpty || config.individualSkillConfigs.isNotEmpty)) {
      return [
        for (final LintTargetConfig target in config.directoryConfigs)
          ValidationTarget.fromConfiguration(target),
      ];
    } else {
      const List<String> defaults = [_defaultClaudeSkillsDir, _defaultAgentsSkillsDir];
      final List<String> existingDefaults = canonicalizePaths(
        defaults,
        baseDirectory: workingDirectory,
      ).where((String path) => Directory(path).existsSync()).toList();
      if (existingDefaults.isEmpty) {
        throw MissingDefaultsException(defaults);
      }
      return [for (final String path in existingDefaults) ValidationTarget.byDefault(path)];
    }
  }

  return effectiveSkillDirs;
}

void _printUsageError(String error) {
  stderr.writeln('${ErrorPrefixes.user} $error');
  stderr.writeln(cliUsageText());
}
