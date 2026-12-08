// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:args/args.dart';
import 'package:meta/meta.dart';
import 'package:yaml/yaml.dart';

import 'config_source.dart';
import 'feature/yaml/yaml_limits.dart';
import 'models/analysis_severity.dart';
import 'models/check_type.dart';
import 'models/custom_rule_parameters.dart';
import 'models/output_format.dart';
import 'models/rule_config.dart';
import 'models/rule_parameter_type.dart';
import 'models/skills_ignores.dart' show defaultIgnoreFileName;
import 'rule_registry.dart';

/// Typed command-line options for a `skills_lint` validation run.
@immutable
class CliOptions {
  const CliOptions({
    required this.format,
    required this.skillDirPaths,
    required this.individualSkillPaths,
    required this.printWarnings,
    required this.fastFail,
    required this.quiet,
    required this.generateBaseline,
    required this.previewFixes,
    required this.writeFixes,
    required this.usedDeprecatedFixApply,
    required this.configPath,
    required this.ignoreConfig,
    required this.allowMisconfiguredKeys,
    required this.ignoreFileOverride,
    this.allowWrite = const [],
    required this.resolvedRuleConfigs,
  });

  static const String helpFlag = 'help';
  static const String versionFlag = 'version';
  static const String printWarningsFlag = 'print-warnings';
  static const String fastFailFlag = 'fast-fail';
  static const String quietFlag = 'quiet';
  static const String skillsDirectoryFlag = 'skills-directory';
  static const String skillOption = 'skill';
  static const String ignoreFileOption = 'ignore-file';
  static const String allowWriteOption = 'allow-write';
  static const String ignoreConfigFlag = 'ignore-config';
  static const String generateBaselineFlag = 'generate-baseline';
  static const String fixFlag = 'fix';
  static const String dryRunFlag = 'dry-run';
  // TODO(reidbaker): Remove deprecated --fix-apply CLI flag on next major version bump. #73
  static const String fixApplyFlag = 'fix-apply';
  static const String allowMisconfiguredKeysFlag = 'allow-misconfigured-keys';
  static const String configOption = 'config';
  static const String formatOption = 'format';

  final OutputFormat format;

  /// Directory paths passed with `--skills-directory`, unanchored.
  final List<String> skillDirPaths;

  /// Skill paths passed with `--skill`, unanchored.
  final List<String> individualSkillPaths;

  final bool printWarnings;
  final bool fastFail;
  final bool quiet;
  final bool generateBaseline;

  /// Whether `--fix` and `--dry-run` preview fixes without writing to disk.
  ///
  /// Is `false` when [writeFixes] is `true` (for example, when `--fix-apply`
  /// is passed alongside `--fix` and `--dry-run`), because [writeFixes] takes
  /// precedence.
  final bool previewFixes;

  /// Whether `--fix` (without `--dry-run`) or `--fix-apply` writes fixes to disk.
  final bool writeFixes;

  /// Whether the deprecated `--fix-apply` alias was passed on the command line.
  final bool usedDeprecatedFixApply;

  /// Custom configuration file path passed with `--config`, or `null` to
  /// discover `skills_lint.yaml` automatically.
  final String? configPath;

  final bool ignoreConfig;
  final bool allowMisconfiguredKeys;

  /// Ignore-file path passed with `--ignore-file`, or `null` when `--ignore-file`
  /// was not passed.
  ///
  /// An empty string indicates `--ignore-file=` was passed explicitly.
  final String? ignoreFileOverride;

  /// Directory paths passed with `--allow-write`, unanchored.
  ///
  /// Each is a path, not a glob or pattern. Every path under the file system
  /// root passes the write check, so the root allows writes anywhere.
  final List<String> allowWrite;

  /// Per-rule severity, fixability, and parameter overrides from CLI flags.
  final Map<String, RuleConfigPatch> resolvedRuleConfigs;
}

/// Outcome of parsing command-line arguments.
@immutable
sealed class CliParseResult {
  const CliParseResult();
}

/// Outcome when `--version` is requested.
final class ShowVersion extends CliParseResult {
  const ShowVersion();
}

/// Outcome when `--help` is requested.
final class ShowUsage extends CliParseResult {
  const ShowUsage();
}

/// Outcome when arguments fail parsing or rule-parameter validation.
final class CliUsageError extends CliParseResult {
  const CliUsageError(this.message);

  /// Description of the argument or rule-parameter error.
  final String message;
}

/// Outcome when arguments are valid and validation should run with [options].
final class RunCli extends CliParseResult {
  const RunCli(this.options);

  /// Typed options parsed from the command line.
  final CliOptions options;
}

/// A CLI option condition built from a registered [Option] (a boolean flag
/// with optional deprecated flag aliases, or a single-valued option matched
/// against a specific value) that participates in an incompatible flag set.
typedef _FlagCondition = ({Option option, String? value, List<Option> aliases});

/// A set of mutually exclusive CLI flags with the user-facing explanation and
/// next-step guidance shown when every flag in the set is active.
typedef _IncompatibleFlagSet = ({List<_FlagCondition> flags, String reason, String guidance});

_FlagCondition _flagCondition(Option option, {String? value, List<Option> aliases = const []}) =>
    (option: option, value: value, aliases: aliases);

/// Builds the sets of CLI flags that cannot be combined from the [Option]
/// definitions registered on [parser].
List<_IncompatibleFlagSet> _incompatibleFlagSets(ArgParser parser) {
  Option optionOf(String name) => parser.options[name]!;

  final Option fixOption = optionOf(CliOptions.fixFlag);
  final Option fixApplyOption = optionOf(CliOptions.fixApplyFlag);
  final Option formatOption = optionOf(CliOptions.formatOption);
  final Option fastFailOption = optionOf(CliOptions.fastFailFlag);
  final Option generateBaselineOption = optionOf(CliOptions.generateBaselineFlag);

  return [
    for (final OutputFormat format in OutputFormat.values)
      if (hasInvalidFixFormatCombination(fix: true, format: format))
        (
          flags: [
            _flagCondition(fixOption, aliases: [fixApplyOption]),
            _flagCondition(formatOption, value: format.name),
          ],
          reason: 'applying fixes modifies files described by the report.',
          guidance:
              'Drop --${fixOption.name}, or use --${formatOption.name}=${OutputFormat.text.name}.',
        ),
    (
      flags: [_flagCondition(fastFailOption), _flagCondition(generateBaselineOption)],
      reason: 'generating a baseline must validate every skill.',
      guidance:
          'Drop --${fastFailOption.name} to write a baseline, or drop '
          '--${generateBaselineOption.name} to stop on the first failing skill.',
    ),
  ];
}

/// Whether [condition] is active in parsed CLI [results].
bool _isFlagActive(ArgResults results, _FlagCondition condition) {
  if (condition.option.isFlag) {
    return results.flag(condition.option.name) ||
        condition.aliases.any((Option alias) => results.flag(alias.name));
  }
  return results.option(condition.option.name) == condition.value;
}

/// First incompatible CLI flag set active in [results].
///
/// Is `null` when all flags in [results] are compatible.
_IncompatibleFlagSet? _findIncompatibleFlagSet(ArgParser parser, ArgResults results) {
  for (final _IncompatibleFlagSet set in _incompatibleFlagSets(parser)) {
    if (set.flags.every((_FlagCondition condition) => _isFlagActive(results, condition))) {
      return set;
    }
  }
  return null;
}

/// CLI spelling of [condition] for user-facing error messages.
String _formatFlag(_FlagCondition condition) => condition.option.isFlag
    ? '--${condition.option.name}'
    : '--${condition.option.name}=${condition.value}';

/// User-facing error message explaining why [conflict] cannot be combined.
String _formatIncompatibleFlagError(_IncompatibleFlagSet conflict) {
  final List<String> flagNames = [
    for (final _FlagCondition condition in conflict.flags) _formatFlag(condition),
  ];
  final String combined = switch (flagNames) {
    [final String first, final String second] => '$first with $second',
    _ => flagNames.join(', '),
  };
  return 'Cannot combine $combined: ${conflict.reason} ${conflict.guidance}';
}

/// Usage header and option summary for the CLI.
String cliUsageText() {
  final ArgParser parser = createArgParser();
  return 'Usage: skills_lint [options] --${CliOptions.skillsDirectoryFlag} '
      '<${CliOptions.skillsDirectoryFlag}>\n${parser.usage}';
}

/// Parses command-line [args] into the action the CLI should take.
///
/// Parses the option flags and output format first, checks
/// [CliOptions.versionFlag] before [CliOptions.helpFlag], and resolves rule
/// flags last so an invalid rule parameter does not fail `--version` or
/// `--help`.
CliParseResult parseCliArgs(List<String> args) {
  final ArgParser parser = createArgParser();
  final ArgResults results;
  final OutputFormat format;
  final Map<String, RuleConfigPatch> resolvedRuleConfigs;

  try {
    results = parser.parse(args);
    final String formatStr = results[CliOptions.formatOption] as String? ?? OutputFormat.text.name;
    format = OutputFormat.fromString(formatStr);

    if (results[CliOptions.versionFlag] as bool) {
      return const ShowVersion();
    }
    if (results[CliOptions.helpFlag] as bool) {
      return const ShowUsage();
    }
    resolvedRuleConfigs = resolveRuleConfigsFromCli(results);
  } on FormatException catch (e) {
    // ArgParserException (a FormatException) for unknown flags or disallowed
    // values, and FormatException from resolveRuleConfigsFromCli for invalid
    // rule parameter values.
    return CliUsageError(e.toString());
  }

  final _IncompatibleFlagSet? flagConflict = _findIncompatibleFlagSet(parser, results);
  if (flagConflict != null) {
    return CliUsageError(_formatIncompatibleFlagError(flagConflict));
  }

  final fixFlag = results[CliOptions.fixFlag] as bool;
  final dryRun = results[CliOptions.dryRunFlag] as bool;
  final fixApplyAlias = results[CliOptions.fixApplyFlag] as bool;

  // --fix writes fixes to disk; pair with --dry-run to preview without
  // writing. --fix-apply is a deprecated alias for --fix that writes fixes
  // (with a deprecation notice on stderr).
  final bool writeFixes = (fixFlag && !dryRun) || fixApplyAlias;
  final bool previewFixes = fixFlag && dryRun && !writeFixes;

  final String? ignoreFileOverride = results.wasParsed(CliOptions.ignoreFileOption)
      ? results[CliOptions.ignoreFileOption] as String?
      : null;

  return RunCli(
    CliOptions(
      format: format,
      skillDirPaths: List<String>.unmodifiable(
        results[CliOptions.skillsDirectoryFlag] as List<String>,
      ),
      individualSkillPaths: List<String>.unmodifiable(
        results[CliOptions.skillOption] as List<String>,
      ),
      printWarnings: results[CliOptions.printWarningsFlag] as bool,
      fastFail: results[CliOptions.fastFailFlag] as bool,
      quiet: results[CliOptions.quietFlag] as bool,
      generateBaseline: results[CliOptions.generateBaselineFlag] as bool,
      previewFixes: previewFixes,
      writeFixes: writeFixes,
      usedDeprecatedFixApply: fixApplyAlias,
      configPath: results[CliOptions.configOption] as String?,
      ignoreConfig: results[CliOptions.ignoreConfigFlag] as bool,
      allowMisconfiguredKeys: results[CliOptions.allowMisconfiguredKeysFlag] as bool,
      ignoreFileOverride: ignoreFileOverride,
      allowWrite: List<String>.unmodifiable(results[CliOptions.allowWriteOption] as List<String>),
      resolvedRuleConfigs: Map<String, RuleConfigPatch>.unmodifiable(resolvedRuleConfigs),
    ),
  );
}

/// Creates the [ArgParser] for the CLI, adding all supported flags and options.
///
/// Dynamically adds flags for all registered rules in [RuleRegistry].
@visibleForTesting
ArgParser createArgParser() {
  final parser = ArgParser()
    ..addFlag(CliOptions.helpFlag, abbr: 'h', negatable: false, help: 'Show usage information.')
    ..addFlag(
      CliOptions.versionFlag,
      negatable: false,
      help: 'Print the skills_lint version and exit. All other flags are ignored.',
    )
    ..addFlag(
      CliOptions.printWarningsFlag,
      abbr: 'w',
      defaultsTo: true,
      help: 'Print validation warnings.',
    );

  // Dynamically add flags for all registered rules.
  for (final CheckType check in RuleRegistry.allChecks) {
    parser.addFlag(
      check.name,
      defaultsTo: check.defaultSeverity != AnalysisSeverity.disabled,
      help: check.help,
    );

    if (RuleRegistry.fixableRuleNames.contains(check.name)) {
      parser.addFlag(
        check.parameterFlag(RuleConfig.keyFix),
        defaultsTo: RuleConfig.defaultMayFix,
        help: "Let --fix change files for rule '${check.name}'.",
      );
    }

    // Register namespaced delegated parameters
    for (final String paramName in check.parameterSchema.keys) {
      parser.addOption(
        check.parameterFlag(paramName),
        help: "Override parameter '$paramName' for rule '${check.name}'.",
      );
    }
  }

  parser
    ..addFlag(
      CliOptions.fastFailFlag,
      negatable: false,
      help:
          'Fail immediately on the first skill validation error. '
          'Cannot be combined with --${CliOptions.generateBaselineFlag}.',
    )
    ..addFlag(
      CliOptions.quietFlag,
      abbr: 'q',
      negatable: false,
      help: 'Quiet mode (only print errors and warnings).',
    )
    ..addMultiOption(
      CliOptions.skillsDirectoryFlag,
      abbr: 'd',
      help: 'Path to a skills directory to validate. Can be specified multiple times.',
    )
    ..addMultiOption(
      CliOptions.skillOption,
      abbr: 's',
      help: 'Path to an individual skill directory to validate. Can be specified multiple times.',
    )
    ..addOption(
      CliOptions.ignoreFileOption,
      help: 'Path to a JSON file listing lints to ignore for the run.',
    )
    ..addMultiOption(
      CliOptions.allowWriteOption,
      help:
          'A directory that --fix and --generate-baseline may write in, in addition to '
          'the directories being scanned. Takes a path, not a glob or pattern. The file '
          'system root, such as /, allows every path.',
    )
    ..addFlag(
      CliOptions.generateBaselineFlag,
      negatable: false,
      help: 'Write all current errors into $defaultIgnoreFileName to ignore on future runs.',
    )
    ..addFlag(
      CliOptions.ignoreConfigFlag,
      negatable: false,
      help: 'Ignore the YAML configuration file entirely.',
    )
    ..addFlag(
      CliOptions.fixFlag,
      negatable: false,
      help: 'Write fixes for failing lints to disk. Combine with --dry-run to preview.',
    )
    ..addFlag(
      CliOptions.dryRunFlag,
      negatable: false,
      help: 'When passed with --fix, preview proposed changes without writing.',
    )
    // help: omitted — flag is hide: true so --help skips it anyway.
    // Adopters who pass it receive the runtime deprecation notice on stderr
    // (see fixApplyDeprecationMsg in entry_point.dart).
    ..addFlag(CliOptions.fixApplyFlag, negatable: false, hide: true)
    ..addFlag(
      CliOptions.allowMisconfiguredKeysFlag,
      negatable: false,
      hide: true,
      help: 'Allow misconfigured keys in $defaultConfigFileName.',
    )
    ..addOption(
      CliOptions.configOption,
      abbr: 'c',
      help: 'Path to a custom configuration file (defaults to $defaultConfigFileName).',
    )
    ..addOption(
      CliOptions.formatOption,
      allowed: [for (final OutputFormat format in OutputFormat.values) format.name],
      defaultsTo: OutputFormat.text.name,
      help: 'Specifies the output format for validation diagnostics.',
      allowedHelp: {
        for (final OutputFormat format in OutputFormat.values) format.name: _formatHelp(format),
      },
    );

  return parser;
}

String _formatHelp(OutputFormat format) => switch (format) {
  OutputFormat.text => 'Standard human-readable terminal output.',
  OutputFormat.json => 'Machine-readable raw JSON array of validation results.',
  OutputFormat.sarif => 'Standard SARIF 2.1.0 JSON document for CI / GitHub Code Scanning.',
};

/// Resolves rule severity, parameter, and fix overrides from parsed CLI
/// [results].
@visibleForTesting
Map<String, RuleConfigPatch> resolveRuleConfigsFromCli(ArgResults results) {
  final configs = <String, RuleConfigPatch>{};
  for (final CheckType check in RuleRegistry.allChecks) {
    final RuleConfigPatch? patch = _resolveConfigForCheck(check, results);
    if (patch != null) {
      configs[check.name] = patch;
    }
  }
  return configs;
}

RuleConfigPatch? _resolveConfigForCheck(CheckType check, ArgResults results) {
  final String name = check.name;
  final bool? severityFlag = _parsedBoolOption(results, name);
  final AnalysisSeverity? severity = severityFlag == null
      ? null
      : (severityFlag ? AnalysisSeverity.error : AnalysisSeverity.disabled);

  final Map<String, Object?> checkOverrides = _resolveParametersForCheck(check, results);

  final bool? mayFix = RuleRegistry.fixableRuleNames.contains(name)
      ? _parsedBoolOption(results, check.parameterFlag(RuleConfig.keyFix))
      : null;

  if (severity == null && checkOverrides.isEmpty && mayFix == null) {
    return null;
  }
  return RuleConfigPatch(
    severity: severity,
    mayFix: mayFix,
    parameters: checkOverrides.isNotEmpty ? CustomRuleParameters(checkOverrides) : null,
  );
}

bool? _parsedBoolOption(ArgResults results, String name) {
  if (!results.options.contains(name) || !results.wasParsed(name)) {
    return null;
  }
  final Object? value = results[name];
  return value is bool ? value : null;
}

Map<String, Object?> _resolveParametersForCheck(CheckType check, ArgResults results) {
  final checkOverrides = <String, Object?>{};
  for (final String paramName in check.parameterSchema.keys) {
    final String paramFlag = check.parameterFlag(paramName);
    if (results.options.contains(paramFlag) && results.wasParsed(paramFlag)) {
      final RuleParameterType expectedType = check.parameterSchema[paramName]!;
      checkOverrides[paramName] = _parseParameterValue(paramFlag, results[paramFlag], expectedType);
    }
  }
  final List<String> errors = check.validateParameterValues(CustomRuleParameters(checkOverrides));
  if (errors.isNotEmpty) {
    throw FormatException(errors.join('\n'));
  }
  return checkOverrides;
}

/// Converts the value [rawValue] of the CLI flag [paramFlag] to the
/// [expectedType] of its rule parameter.
///
/// Integer and boolean values are read as YAML, so a flag accepts what
/// `skills_lint.yaml` accepts. Values of other types are kept as given, and an
/// empty [rawValue] gives `null`.
///
/// Throws a [FormatException] if an integer or boolean value has another type.
Object? _parseParameterValue(String paramFlag, Object? rawValue, RuleParameterType expectedType) {
  if (rawValue == '') {
    return null;
  }

  final String? expected = switch (expectedType) {
    RuleParameterType.integer => 'an integer',
    RuleParameterType.boolean => '"true" or "false"',
    _ => null,
  };
  if (expected == null) {
    return rawValue;
  }

  final invalid = FormatException(
    'Invalid value "$rawValue" for parameter "$paramFlag". Expected $expected.',
  );
  final Object? value;
  try {
    value = YamlLimits.loadYaml(rawValue.toString());
  } on YamlException {
    throw invalid;
  }
  if (!expectedType.isValid(value)) {
    throw invalid;
  }
  return value;
}
