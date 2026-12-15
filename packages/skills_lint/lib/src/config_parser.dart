// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:source_span/source_span.dart';
import 'package:yaml/yaml.dart';

import 'config_serializer.dart';
import 'config_source.dart';
import 'feature/yaml/yaml_limits.dart';
import 'models/analysis_severity.dart';
import 'models/check_type.dart';
import 'models/config_problem.dart';
import 'models/custom_rule_parameters.dart';
import 'models/rule_config.dart';
import 'models/source_region.dart';
import 'models/target_declaration.dart';
import 'path_utils.dart';
import 'rule_registry.dart';
import 'suggestions/did_you_mean.dart';
import 'unknown_rule_names.dart';

/// Parses and loads YAML configuration for skills_lint.
///
/// Target paths (`directories`, `individual_skills`) and `ignore_file` paths
/// are resolved as the file is read, against the directory holding that file.
/// A configuration therefore selects the same skills no matter which directory
/// the process runs in, which is what lets a subpackage declare
/// `../../.agents/skills` and lets one configuration at the repository root
/// serve every package under it.
///
/// Serializing a configuration that came from a file reproduces the paths as
/// the author typed them, so a tool that reads, edits, and writes a
/// configuration does not replace portable relative paths with absolute ones.
class ConfigParser {
  static const String skillsLintKey = 'skills_lint';
  static const String rulesKey = 'rules';
  static const String directoriesKey = 'directories';
  static const String individualSkillsKey = 'individual_skills';
  static const String pathKey = 'path';
  static const String ignoreFileKey = 'ignore_file';
  static const String writeAllowKey = 'write_allow';

  @Deprecated('Use RuleConfig.keySeverity')
  static const String severityKey = RuleConfig.keySeverity;

  @Deprecated('Use RuleConfig.keyFix')
  static const String fixKey = RuleConfig.keyFix;

  static const Set<String> _allowedTopLevelKeys = {rulesKey, directoriesKey, individualSkillsKey};
  static const Set<String> _allowedDirectoryKeys = {
    pathKey,
    rulesKey,
    ignoreFileKey,
    writeAllowKey,
  };

  static final Map<String, AnalysisSeverity> _severityNameMap = AnalysisSeverity.values.asNameMap();

  static AnalysisSeverity? _parseSeverity(
    YamlNode? node,
    String ruleName,
    String contextLabel,
    _ParsingErrors parsingErrors,
  ) {
    final Object? value = node?.value;
    if (value == null) {
      return null;
    }
    final AnalysisSeverity? severity = _severityNameMap[value.toString()];
    if (severity != null) {
      return severity;
    }
    final String hint =
        didYouMeanClosest(value.toString(), _severityNameMap.keys) ??
        'Expected one of: ${_severityNameMap.keys.join(', ')}.';
    parsingErrors.add(
      node,
      'invalid severity "$value" for "$ruleName". $hint',
      context: contextLabel,
    );
    return null;
  }

  /// Parses configuration settings from raw YAML [content].
  ///
  /// [configSource] identifies either the file containing [content] or the
  /// directory used to resolve paths in content without a backing file.
  ///
  /// Callers that supply no source anchor paths to [Directory.current].
  /// Without [configSource], callers can supply both deprecated [sourcePath] and
  /// [baseDirectory]: [baseDirectory] sets the anchor and [sourcePath] labels diagnostics.
  /// Throws [ArgumentError] if [configSource] is combined with either deprecated argument.
  // TODO(reidbaker): Remove sourcePath and baseDirectory in 0.6.0. #71
  static Configuration parse(
    String content, {
    ConfigSource? configSource,
    @Deprecated('Use configSource: ConfigSource.file(path)') String? sourcePath,
    @Deprecated('Use configSource: ConfigSource.directory(path)') String? baseDirectory,
  }) {
    _checkSourceArguments(configSource, sourcePath, baseDirectory);
    try {
      final Object? yaml = YamlLimits.loadYaml(content);
      return fromYaml(
        yaml,
        configSource: configSource,
        sourcePath: sourcePath,
        baseDirectory: baseDirectory,
      );
    } on YamlException catch (e) {
      final String? sourceFile = _absoluteSourceFile(configSource?.filePath ?? sourcePath);
      final SourceSpan? span = e.span;
      final problem = sourceFile == null || span == null
          ? ConfigProblem('Failed to parse ${sourceFile ?? 'content'}: $e', file: sourceFile)
          : ConfigProblem.at('invalid YAML: ${e.message}', file: sourceFile, span: span);
      return Configuration._parsed(problems: [problem]);
    }
  }

  /// Parses a [Configuration] from an already loaded [yaml] object structure.
  ///
  /// Use this when the YAML is already decoded, such as a configuration nested
  /// inside a larger document. [parse] handles raw text.
  ///
  /// Target paths and ignore files resolve from [configSource], or from
  /// [Directory.current] when no source is supplied.
  /// Without [configSource], callers can supply both deprecated [sourcePath] and
  /// [baseDirectory]: [baseDirectory] sets the anchor and [sourcePath] labels diagnostics.
  /// Throws [ArgumentError] if [configSource] is combined with either deprecated argument.
  static Configuration fromYaml(
    Object? yaml, {
    ConfigSource? configSource,
    @Deprecated('Use configSource: ConfigSource.file(path)') String? sourcePath,
    @Deprecated('Use configSource: ConfigSource.directory(path)') String? baseDirectory,
  }) {
    _checkSourceArguments(configSource, sourcePath, baseDirectory);
    final String? filePath = configSource?.filePath ?? sourcePath;
    final String? directory = configSource?.directoryPath ?? baseDirectory;
    if (yaml == null) {
      return const Configuration();
    }
    final String? sourceFile = _absoluteSourceFile(filePath);
    final parsingErrors = _ParsingErrors(sourceFile);
    if (yaml is! YamlMap) {
      // The problem is about the whole document. A scalar document loads as
      // a plain value without a span, so its problem is on line 1.
      final message = 'Top-level configuration must be a YAML map, found: ${yaml.runtimeType}.';
      return Configuration._parsed(
        problems: [
          switch (sourceFile) {
            null => ConfigProblem(message),
            final String file => ConfigProblem.inDocument(
              message,
              file: file,
              line: yaml is YamlNode ? yaml.span.start.line + 1 : 1,
            ),
          },
        ],
      );
    }
    if (yaml.containsKey(skillsLintKey)) {
      final Object? toolConfig = yaml[skillsLintKey];
      if (toolConfig is! YamlMap) {
        parsingErrors.add(
          yaml.nodes[skillsLintKey],
          'Expected "$skillsLintKey" to be a YAML map, found: ${toolConfig.runtimeType}.',
        );
        return Configuration._parsed(problems: parsingErrors.problems);
      }
      // The directory source anchors paths inside the configuration. A relative
      // file source resolves against the working directory, as loadConfig does.
      final String anchor = _resolveAnchorDirectory(
        sourceFile: sourceFile,
        baseDirectory: directory,
      );

      _validateTopLevelKeys(toolConfig, parsingErrors);
      final Map<String, RuleConfigPatch> rulesResult = _parseDefaultRules(
        toolConfig,
        parsingErrors,
      );
      final List<LintTargetConfig> directoryConfigs = _parseConfigList(
        toolConfig,
        directoriesKey,
        parsingErrors,
        anchor,
        sourceFile,
      );
      final List<LintTargetConfig> individualSkillConfigs = _parseConfigList(
        toolConfig,
        individualSkillsKey,
        parsingErrors,
        anchor,
        sourceFile,
      );

      return Configuration._parsed(
        directoryConfigs: directoryConfigs,
        individualSkillConfigs: individualSkillConfigs,
        ruleConfigs: rulesResult,
        problems: parsingErrors.problems,
      );
    }
    return const Configuration();
  }

  /// [filePath] made absolute against the working directory, as [loadConfig]
  /// does, or `null` for content without a file.
  static String? _absoluteSourceFile(String? filePath) =>
      filePath == null ? null : canonicalizePath(filePath, baseDirectory: Directory.current.path);

  static void _checkSourceArguments(
    ConfigSource? configSource,
    String? sourcePath,
    String? baseDirectory,
  ) {
    if (configSource != null && (sourcePath != null || baseDirectory != null)) {
      throw ArgumentError('configSource cannot be combined with sourcePath or baseDirectory');
    }
  }

  /// Resolves the absolute directory that target paths and ignore files
  /// resolve against.
  ///
  /// Uses [baseDirectory] when supplied, otherwise the directory holding
  /// [sourceFile], otherwise [Directory.current].
  ///
  /// [sourceFile] is the configuration file, already canonicalized.
  static String _resolveAnchorDirectory({String? sourceFile, String? baseDirectory}) {
    final String cwd = Directory.current.path;
    if (baseDirectory != null) {
      return canonicalizePath(baseDirectory, baseDirectory: cwd);
    }
    if (sourceFile != null) {
      return p.dirname(sourceFile);
    }
    return p.normalize(p.absolute(cwd));
  }

  /// Loads the configuration from the specified [path], or from the default
  /// `skills_lint.yaml` relative to the current working directory if no path is provided.
  ///
  /// Target paths and ignore files in the returned [Configuration] are anchored
  /// to the directory that contains the loaded configuration file.
  ///
  /// If an explicit [path] is provided and the file does not exist, this method throws
  /// a [FileSystemException]. If no path is provided and the default `skills_lint.yaml`
  /// file does not exist in the current working directory, an empty [Configuration] is returned.
  static Future<Configuration> loadConfig({String? path}) async {
    final String resolvedPath = resolveConfigPath(path: path);
    final configFile = File(resolvedPath);

    if (!configFile.existsSync()) {
      if (path != null) {
        throw FileSystemException('Configuration file not found', resolvedPath);
      }
      return const Configuration();
    }

    try {
      final String content = await configFile.readAsString();
      return parse(content, configSource: ConfigSource.file(resolvedPath));
    } catch (e) {
      if (e is FileSystemException) {
        rethrow;
      }
      final message = 'Failed to parse $resolvedPath: $e';
      return Configuration(parsingErrors: <String>[message]);
    }
  }

  /// Validates that all keys at the top level of the `skills_lint` configuration map are recognized.
  /// Appends error messages to `parsingErrors` for any unrecognized keys.
  static void _validateTopLevelKeys(YamlMap toolConfig, _ParsingErrors parsingErrors) {
    for (final Object? key in toolConfig.nodes.keys) {
      final keyStr = key.toString();
      if (!_allowedTopLevelKeys.contains(keyStr)) {
        parsingErrors.add(
          _keyNode(key),
          _unknownKeyMessage(keyStr, 'in "$skillsLintKey"', _allowedTopLevelKeys),
        );
      }
    }
  }

  /// Parses the project-wide default rule configurations from the top-level `rules` map.
  ///
  /// The settings parsed here serve as the global defaults that apply to all
  /// validated skills in the project. Any target-specific settings defined
  /// under `directories` or `individual_skills` will override these global defaults.
  ///
  /// Extracts both default severities and parameters, appending any type, key,
  /// or parameter validation errors to [parsingErrors].
  static Map<String, RuleConfigPatch> _parseDefaultRules(
    YamlMap toolConfig,
    _ParsingErrors parsingErrors,
  ) {
    if (!toolConfig.containsKey(rulesKey)) {
      return const <String, RuleConfigPatch>{};
    }
    final Object? rules = toolConfig[rulesKey];
    if (rules is YamlMap) {
      return _parseRulesMap(rules, parsingErrors, 'Global rules');
    }
    parsingErrors.add(
      toolConfig.nodes[rulesKey],
      '"$rulesKey" must be a map of rule names to settings; got ${_yamlValueKind(rules)}.',
    );
    return const <String, RuleConfigPatch>{};
  }

  /// Iterates a YAML rules map and converts each entry into a [RuleConfigPatch].
  ///
  /// Validates that parameter keys and value types match their definitions in the registry,
  /// appending any validation errors to [parsingErrors] labeled by [contextLabel].
  /// A rule name that is not in [configurableRuleNames] is an error, and its
  /// entry is left out.
  static Map<String, RuleConfigPatch> _parseRulesMap(
    YamlMap rulesMap,
    _ParsingErrors parsingErrors,
    String contextLabel,
  ) {
    final ruleConfigs = <String, RuleConfigPatch>{};

    for (final MapEntry<Object?, YamlNode> entry in rulesMap.nodes.entries) {
      final Object? key = entry.key;
      final ruleName = key.toString();

      if (!configurableRuleNames.contains(ruleName)) {
        parsingErrors.add(_keyNode(key), _unknownRuleError(key, ruleName), context: contextLabel);
        continue;
      }

      final CheckType? check = RuleRegistry.findCheck(ruleName);

      ruleConfigs[ruleName] = _parseRuleConfigPatch(
        entry.value,
        ruleName,
        check,
        parsingErrors,
        contextLabel,
      );
    }

    return ruleConfigs;
  }

  /// Describes [ruleName], the rule name in [key] that is not in
  /// [configurableRuleNames], for a parsing error.
  static String _unknownRuleError(Object? key, String ruleName) {
    // package:yaml does not support merge keys, so `<<: *anchor` arrives as
    // a rule named "<<". A quoted "<<" is an ordinary name.
    final bool isMergeKey = key is YamlScalar && key.style == ScalarStyle.PLAIN && ruleName == '<<';
    if (isMergeKey) {
      return mergeKeyMessage();
    }
    return unknownRuleNameMessage(ruleName);
  }

  /// Parses a single rule's configuration value into a [RuleConfigPatch].
  ///
  /// Supports simple scalar severity declarations (e.g., `rule-name: error`) as
  /// well as map declarations containing custom parameter overrides and severity
  /// settings (e.g., `rule-name: { severity: error, param: value }`). Validates
  /// any custom parameters against [check], appending schema validation errors
  /// to [parsingErrors] labeled with [contextLabel].
  static RuleConfigPatch _parseRuleConfigPatch(
    YamlNode node,
    String ruleName,
    CheckType? check,
    _ParsingErrors parsingErrors,
    String contextLabel,
  ) {
    if (node is! YamlMap) {
      final AnalysisSeverity? severity = _parseSeverity(
        node,
        ruleName,
        contextLabel,
        parsingErrors,
      );
      return RuleConfigPatch(severity: severity);
    }

    final bool? mayFix = _parseFix(node, ruleName, contextLabel, parsingErrors);

    final AnalysisSeverity? severity = _parseSeverity(
      node.nodes[RuleConfig.keySeverity],
      ruleName,
      contextLabel,
      parsingErrors,
    );

    final CustomRuleParameters? customParams = _parseParameters(
      node,
      ruleName,
      check,
      contextLabel,
      parsingErrors,
    );

    return RuleConfigPatch(severity: severity, parameters: customParams, mayFix: mayFix);
  }

  /// Parses rule parameters from [node], omitting recognized parameters whose
  /// values fail validation so callers that continue on [parsingErrors] fall
  /// back to the inherited or default value.
  ///
  /// Each parameter is validated on its own so that its errors point at its
  /// own key in the file.
  static CustomRuleParameters? _parseParameters(
    YamlMap node,
    String ruleName,
    CheckType? check,
    String contextLabel,
    _ParsingErrors parsingErrors,
  ) {
    final Iterable<String> known = check?.parameterSchema.keys ?? const <String>[];
    final validParameters = <String, Object?>{};
    for (final MapEntry<Object?, YamlNode>(:key, value: valueNode) in node.nodes.entries) {
      final name = key.toString();
      if (name == RuleConfig.keySeverity || name == RuleConfig.keyFix) {
        continue;
      }
      final Object? paramValue = valueNode.value;
      if (check == null || !check.parameterSchema.containsKey(name)) {
        parsingErrors.add(
          _keyNode(key),
          _unknownKeyMessage(name, 'for "$ruleName"', known, kind: 'parameter'),
          context: contextLabel,
        );
        validParameters[name] = paramValue;
        continue;
      }
      final String? error = check.validateParameterValue(name, paramValue);
      if (error != null) {
        parsingErrors.add(_keyNode(key), error, context: contextLabel);
        continue;
      }
      validParameters[name] = paramValue;
    }
    return validParameters.isNotEmpty ? CustomRuleParameters(validParameters) : null;
  }

  /// Iterates a top-level YAML target list (`directories` or `individual_skills`)
  /// and parses each element into a [LintTargetConfig].
  ///
  /// Delegates validation of an individual list element to [_parseTargetEntry].
  /// Every parsed path is anchored to [anchorDirectory] and records that it
  /// was declared in [sourceFile]. Records a parsing error and returns an empty
  /// list when [configKey] is present and not a list, and records a parsing
  /// error while skipping any list element that is not a map or lacks a valid
  /// `path`.
  static List<LintTargetConfig> _parseConfigList(
    YamlMap toolConfig,
    String configKey,
    _ParsingErrors parsingErrors,
    String anchorDirectory,
    String? sourceFile,
  ) {
    if (!toolConfig.containsKey(configKey)) {
      return const <LintTargetConfig>[];
    }
    final Object? items = toolConfig[configKey];
    if (items is! YamlList) {
      final hint = items is Map
          ? 'Prefix each entry with "- ".'
          : 'Use "- $pathKey: <path>" entries.';
      parsingErrors.add(
        toolConfig.nodes[configKey],
        '"$configKey" must be a list of entries; got ${_yamlValueKind(items)}. $hint',
      );
      return const <LintTargetConfig>[];
    }

    final entryLabelCap = configKey == directoriesKey
        ? 'Directory entry'
        : 'Individual skill entry';
    final entryLabelLower = configKey == directoriesKey
        ? 'a directory entry'
        : 'an individual skill entry';

    final configs = <LintTargetConfig>[];
    for (final YamlNode entryNode in items.nodes) {
      if (entryNode is! YamlMap) {
        parsingErrors.add(
          entryNode,
          '$entryLabelCap must be a map with a "$pathKey" key; '
          'got ${_yamlValueKind(entryNode.value)}. Write "- $pathKey: <path>".',
        );
        continue;
      }
      final LintTargetConfig? config = _parseTargetEntry(
        entryNode,
        entryLabelCap,
        entryLabelLower,
        parsingErrors,
        anchorDirectory,
        sourceFile,
      );
      if (config != null) {
        configs.add(config);
      }
    }
    return configs;
  }

  /// Parses a single dictionary element from a target list (`directories` or `individual_skills`).
  ///
  /// Validates the `path` string, anchors it to [anchorDirectory], and checks
  /// for unrecognized keys. Delegates parsing of sub-keys to
  /// [_parseLocalRulesForTarget] (`rules`) and [_parseIgnoreFileForTarget]
  /// (`ignore_file`). Returns `null` if `path` is invalid or missing.
  ///
  /// Diagnostics quote the path as authored so that error messages match the
  /// configuration file. The returned target also records where it was
  /// declared, read back with [declarationOf].
  static LintTargetConfig? _parseTargetEntry(
    YamlMap dir,
    String entryLabelCap,
    String entryLabelLower,
    _ParsingErrors parsingErrors,
    String anchorDirectory,
    String? sourceFile,
  ) {
    if (!dir.containsKey(pathKey)) {
      parsingErrors.add(
        dir,
        '$entryLabelCap is missing required "$pathKey" key. Add "$pathKey: <path>".',
      );
      return null;
    }
    final Object? pathValue = dir[pathKey];
    if (pathValue is! String) {
      parsingErrors.add(
        dir.nodes[pathKey],
        '$entryLabelCap "$pathKey" must be a string; got "$pathValue" '
        '(${pathValue.runtimeType}). Skipping entry.',
      );
      return null;
    }
    final String path = pathValue;

    for (final Object? key in dir.nodes.keys) {
      final keyStr = key.toString();
      if (!_allowedDirectoryKeys.contains(keyStr)) {
        parsingErrors.add(
          _keyNode(key),
          _unknownKeyMessage(keyStr, 'in $entryLabelLower', _allowedDirectoryKeys),
          context: '$entryLabelCap "$path"',
        );
      }
    }

    final Map<String, RuleConfigPatch> ruleConfigs = _parseLocalRulesForTarget(
      dir,
      path,
      entryLabelCap,
      parsingErrors,
    );

    final ({String? authored, String? resolved}) ignoreFile = _parseIgnoreFileForTarget(
      dir,
      path,
      entryLabelCap,
      parsingErrors,
      anchorDirectory,
    );

    final ({List<String> authored, List<String> resolved}) writeAllow = _parseWriteAllowForTarget(
      dir,
      path,
      entryLabelCap,
      parsingErrors,
      anchorDirectory,
    );

    final ({String file, SourceRegion region})? source = sourceFile == null
        ? null
        : (file: sourceFile, region: SourceRegion.fromSpan((dir.nodes[pathKey] ?? dir).span));
    return LintTargetConfig._parsed(
      path: canonicalizePath(path, baseDirectory: anchorDirectory),
      ruleConfigs: ruleConfigs,
      ignoreFile: ignoreFile.resolved,
      authoredPath: path,
      authoredIgnoreFile: ignoreFile.authored,
      writeAllow: writeAllow.resolved,
      authoredWriteAllow: writeAllow.authored,
      declaration: TargetDeclaration(
        declaredPath: path,
        anchorDirectory: anchorDirectory,
        source: source,
      ),
    );
  }

  /// Describes [name], a key that is not one of [known], with the closest
  /// known name when one is close.
  ///
  /// [where] says where the key is, such as `in "skills_lint"`. [kind] names
  /// what the key should be, such as `parameter`.
  static String _unknownKeyMessage(
    String name,
    String where,
    Iterable<String> known, {
    String kind = 'key',
  }) {
    final String? hint = didYouMeanClosest(name, known);
    return 'unknown $kind "$name" $where.${hint == null ? '' : ' $hint'}';
  }

  /// [key] from [YamlMap.nodes] as a [YamlNode].
  ///
  /// Is `null` if [key] is not a [YamlNode].
  static YamlNode? _keyNode(Object? key) => key is YamlNode ? key : null;

  /// Plain-language YAML kind of [value] for configuration error messages.
  static String _yamlValueKind(Object? value) => switch (value) {
    null => 'null',
    Map() => 'a map',
    List() => 'a list',
    String() => 'a string',
    bool() => 'a boolean',
    num() => 'a number',
    _ => '${value.runtimeType}',
  };

  /// Parses path-specific rule overrides under a target entry's `rules` key.
  ///
  /// Unlike [_parseDefaultRules], which sets global baselines, configurations
  /// parsed here apply only to skills within this specific target path.
  /// Delegates to [_parseRulesMap].
  static Map<String, RuleConfigPatch> _parseLocalRulesForTarget(
    YamlMap dir,
    String path,
    String entryLabelCap,
    _ParsingErrors parsingErrors,
  ) {
    if (!dir.containsKey(rulesKey)) {
      return const <String, RuleConfigPatch>{};
    }
    final Object? localRules = dir[rulesKey];
    if (localRules is YamlMap) {
      return _parseRulesMap(localRules, parsingErrors, '$entryLabelCap rules for "$path"');
    }
    parsingErrors.add(
      dir.nodes[rulesKey],
      '$entryLabelCap "$rulesKey" for "$path" must be a map; '
      'got "$localRules" (${localRules.runtimeType}). Ignoring local rules.',
    );
    return const <String, RuleConfigPatch>{};
  }

  /// Parses the directories under a target entry's `write_allow` key, each
  /// anchored to [anchorDirectory].
  ///
  /// Each must be a string naming [anchorDirectory] or a directory inside it,
  /// both as written and after symlinks are resolved; any other entry is left
  /// out with an error in [parsingErrors].
  static ({List<String> authored, List<String> resolved}) _parseWriteAllowForTarget(
    YamlMap dir,
    String path,
    String entryLabelCap,
    _ParsingErrors parsingErrors,
    String anchorDirectory,
  ) {
    final authored = <String>[];
    final resolved = <String>[];
    final Object? value = dir[writeAllowKey];
    if (value == null) {
      return (authored: authored, resolved: resolved);
    }
    if (value is! YamlList) {
      parsingErrors.add(
        dir.nodes[writeAllowKey],
        '$entryLabelCap "$writeAllowKey" for "$path" must be a list of paths; '
        'got "$value" (${value.runtimeType}). Ignoring it.',
      );
      return (authored: authored, resolved: resolved);
    }
    for (final YamlNode entryNode in value.nodes) {
      final Object? entry = entryNode.value;
      if (entry is! String) {
        parsingErrors.add(
          entryNode,
          '$entryLabelCap "$writeAllowKey" for "$path" has $entry, which must be a string. '
          'Ignoring it.',
        );
        continue;
      }
      final String anchored = canonicalizePath(entry, baseDirectory: anchorDirectory);
      if (isAtOrWithin(anchorDirectory, anchored)) {
        final String? escapeReason = configDirectoryEscapeReason(anchorDirectory, anchored);
        if (escapeReason != null) {
          parsingErrors.add(
            entryNode,
            '$entryLabelCap "$writeAllowKey" for "$path" has "$entry", which $escapeReason. '
            'Ignoring it.',
          );
          continue;
        }
        authored.add(entry);
        resolved.add(anchored);
        continue;
      }
      parsingErrors.add(
        entryNode,
        '$entryLabelCap "$writeAllowKey" for "$path" has "$entry", which is not a '
        'path inside the directory of the configuration file. Ignoring it. '
        'Pass --allow-write to write there.',
      );
    }
    return (authored: authored, resolved: resolved);
  }

  /// The `fix` value in the rule map [value] for [ruleName].
  ///
  /// Is `null` when `fix` is absent, not a boolean, or set on a rule without a
  /// fix; the invalid cases append an error to [parsingErrors].
  static bool? _parseFix(
    YamlMap value,
    String ruleName,
    String contextLabel,
    _ParsingErrors parsingErrors,
  ) {
    final Object? fix = value[RuleConfig.keyFix];
    if (fix != null && !RuleRegistry.fixableRuleNames.contains(ruleName)) {
      // `fix` is set, so a key named `fix` exists and firstWhere finds it.
      final Object? fixKeyNode = value.nodes.keys.firstWhere(
        (Object? key) => key.toString() == RuleConfig.keyFix,
      );
      parsingErrors.add(
        _keyNode(fixKeyNode),
        'rule "$ruleName" has no fix, so "${RuleConfig.keyFix}" does not apply.',
        context: contextLabel,
      );
      return null;
    }
    if (fix == null || fix is bool) {
      return fix as bool?;
    }
    parsingErrors.add(
      value.nodes[RuleConfig.keyFix],
      '"${RuleConfig.keyFix}" for rule "$ruleName" must be true or false; '
      'got "$fix" (${fix.runtimeType}). Using the inherited value.',
      context: contextLabel,
    );
    return null;
  }

  /// Parses the custom ignore file path under a target entry's `ignore_file` key.
  ///
  /// Both are `null` when the key is absent or holds a non-string, in which
  /// case the default ignore file applies. If present but not a string, a type
  /// error is appended to [parsingErrors].
  static ({String? authored, String? resolved}) _parseIgnoreFileForTarget(
    YamlMap dir,
    String path,
    String entryLabelCap,
    _ParsingErrors parsingErrors,
    String anchorDirectory,
  ) {
    const ({String? authored, String? resolved}) absent = (authored: null, resolved: null);
    if (!dir.containsKey(ignoreFileKey)) {
      return absent;
    }
    final Object? ignoreFileValue = dir[ignoreFileKey];
    if (ignoreFileValue is String) {
      return (
        authored: ignoreFileValue,
        resolved: canonicalizePath(ignoreFileValue, baseDirectory: anchorDirectory),
      );
    }
    if (ignoreFileValue != null) {
      parsingErrors.add(
        dir.nodes[ignoreFileKey],
        '$entryLabelCap "$ignoreFileKey" for "$path" must be a string; '
        'got "$ignoreFileValue" (${ignoreFileValue.runtimeType}). '
        'Falling back to the default ignore file.',
      );
    }
    return absent;
  }
}

/// Collects the problems behind [Configuration.parsingErrors], locating each
/// at the offending node when the configuration came from a file.
class _ParsingErrors {
  _ParsingErrors(this._sourceFile);

  /// The absolute path of the configuration file.
  ///
  /// Is `null` for content that did not come from a file.
  final String? _sourceFile;

  final List<ConfigProblem> _recorded = <ConfigProblem>[];

  /// The recorded problems: those without a location first, in the order
  /// they were recorded, then the rest in line order.
  ///
  /// Problems on the same line keep the order they were recorded in.
  List<ConfigProblem> get problems {
    // List.sort is not stable, so the recording order breaks ties.
    final order = List<int>.generate(_recorded.length, (int i) => i)
      ..sort((int a, int b) {
        final int byLine = (_recorded[a].region?.startLine ?? 0).compareTo(
          _recorded[b].region?.startLine ?? 0,
        );
        return byLine != 0 ? byLine : a.compareTo(b);
      });
    return [for (final int i in order) _recorded[i]];
  }

  /// Records [message] about [node].
  ///
  /// A `null` [node] records [message] without a location. A message without
  /// a location starts with [context], which says where in the configuration
  /// the problem is, such as `Global rules`.
  void add(YamlNode? node, String message, {String? context}) {
    final String? file = _sourceFile;
    if (file == null || node == null) {
      _recorded.add(ConfigProblem(context == null ? message : '$context: $message'));
      return;
    }
    _recorded.add(ConfigProblem.at(message, file: file, span: node.span));
  }
}

/// Configuration for a specific directory containing skills, or an individual skill.
///
/// Allows overriding rules and specifying a custom ignore file for skills
/// located within or at this path.
@immutable
class LintTargetConfig {
  const LintTargetConfig({
    required this.path,
    this.ruleConfigs = const <String, RuleConfigPatch>{},
    this.ignoreFile,
    this.writeAllow = const <String>[],
  }) : _authoredPath = null,
       _authoredIgnoreFile = null,
       _authoredWriteAllow = null,
       _declaration = null;

  /// Builds a target that remembers the path text it was declared with.
  ///
  /// [ConfigParser] reaches the private fields through this constructor.
  const LintTargetConfig._parsed({
    required this.path,
    required this.ruleConfigs,
    required this.ignoreFile,
    required this._authoredPath,
    required this._authoredIgnoreFile,
    required this.writeAllow,
    required List<String> this._authoredWriteAllow,
    required TargetDeclaration this._declaration,
  });

  /// The path to the directory containing skills, or to an individual skill.
  ///
  /// Instances produced by [ConfigParser] hold an absolute, normalized path
  /// anchored to the directory of the configuration file that declared it.
  /// Instances constructed directly, such as configurations that are written
  /// back out as YAML, may hold a relative path and support tilde expansion
  /// (for example, `~/...`).
  final String path;
  final Map<String, RuleConfigPatch> ruleConfigs;

  /// The ignore file that applies to [path].
  ///
  /// Absolute on a target [ConfigParser] produced, and whatever the caller
  /// supplied on a target built directly.
  final String? ignoreFile;

  /// Directories outside [path] that `--fix` and `--generate-baseline` may
  /// also write in for this target.
  ///
  /// On a target [ConfigParser] produced, absolute and inside the directory
  /// of the configuration file. Whatever the caller supplied on a target built
  /// directly. A configuration has no top-level `write_allow`, so it can't
  /// widen the boundary of a directory named on the command line.
  final List<String> writeAllow;

  /// [path] as spelled in the configuration file, or `null` for a target built
  /// by a caller rather than read from a file.
  ///
  /// [path] alone cannot produce this text. `skills` anchored to `/repo/pkg`
  /// and `pkg/skills` anchored to `/repo` both resolve to `/repo/pkg/skills`,
  /// so [toYaml] emits this text instead and rewriting a configuration file
  /// leaves its paths as the author typed them.
  final String? _authoredPath;

  /// [ignoreFile] as spelled in the configuration file, or `null` for a target
  /// built by a caller rather than read from a file.
  final String? _authoredIgnoreFile;

  /// [writeAllow] as spelled in the configuration file, or `null` for a
  /// target built by a caller rather than read from a file.
  final List<String>? _authoredWriteAllow;

  /// Where this target was declared, or `null` for a target built by a caller
  /// rather than read from a configuration. Read with [declarationOf].
  final TargetDeclaration? _declaration;

  /// Converts this target configuration into its YAML representation.
  Map<String, Object?> toYaml() {
    final map = <String, Object?>{ConfigParser.pathKey: _authoredPath ?? path};
    if (ruleConfigs.isNotEmpty) {
      map[ConfigParser.rulesKey] = <String, Object?>{
        for (final MapEntry<String, RuleConfigPatch> entry in ruleConfigs.entries)
          entry.key: entry.value.toYaml(),
      };
    }
    final String? targetIgnoreFile = _authoredIgnoreFile ?? ignoreFile;
    if (targetIgnoreFile != null) {
      map[ConfigParser.ignoreFileKey] = targetIgnoreFile;
    }
    final List<String> targetWriteAllow = _authoredWriteAllow ?? writeAllow;
    if (targetWriteAllow.isNotEmpty) {
      map[ConfigParser.writeAllowKey] = targetWriteAllow;
    }
    return map;
  }

  /// Converts this target configuration into a formatted YAML string.
  String toYamlString() => ConfigSerializer.toYamlString(toYaml());

  // TODO(reidbaker): https://github.com/google/skills_lint.dart/issues/75
  @Deprecated('Use ruleConfigs instead')
  Map<String, AnalysisSeverity> get rules {
    final resolvedSeverities = <String, AnalysisSeverity>{};
    for (final MapEntry<String, RuleConfigPatch> entry in ruleConfigs.entries) {
      final AnalysisSeverity? severity = entry.value.severity;
      if (severity != null) {
        resolvedSeverities[entry.key] = severity;
      }
    }
    return resolvedSeverities;
  }
}

/// The location where [target] was declared, or `null` for a target built by a
/// caller rather than read by [ConfigParser].
///
/// Internal to skills_lint: `package:skills_lint/skills_lint.dart` does not
/// export this function, so the shape of [TargetDeclaration] can change
/// freely.
TargetDeclaration? declarationOf(LintTargetConfig target) => target._declaration;

/// The problems behind [Configuration.parsingErrors] of [config].
///
/// A configuration built by a caller rather than read by [ConfigParser] has
/// one problem without a location for each of its parsing errors.
///
/// Internal to skills_lint: `package:skills_lint/skills_lint.dart` does not
/// export this function, so the shape of [ConfigProblem] can change freely.
List<ConfigProblem> configProblemsOf(Configuration config) =>
    config._problems ?? [for (final String error in config.parsingErrors) ConfigProblem(error)];

/// The absolute path of the configuration file that
/// [ConfigParser.loadConfig] reads for [path], or for the default
/// [defaultConfigFileName] when [path] is `null`.
///
/// Relative paths resolve against the current working directory.
String resolveConfigPath({String? path}) =>
    canonicalizePath(path ?? defaultConfigFileName, baseDirectory: Directory.current.path);

/// Structured configuration for the linter.
@immutable
class Configuration {
  const Configuration({
    this.directoryConfigs = const <LintTargetConfig>[],
    this.individualSkillConfigs = const <LintTargetConfig>[],
    this.ruleConfigs = const <String, RuleConfigPatch>{},
    this.parsingErrors = const <String>[],
  }) : _problems = null;

  /// Builds a configuration that keeps the structured [problems] behind
  /// [parsingErrors], read back with [configProblemsOf].
  Configuration._parsed({
    this.directoryConfigs = const <LintTargetConfig>[],
    this.individualSkillConfigs = const <LintTargetConfig>[],
    this.ruleConfigs = const <String, RuleConfigPatch>{},
    required List<ConfigProblem> problems,
  }) : parsingErrors = [for (final ConfigProblem problem in problems) problem.text],
       _problems = problems;

  final List<LintTargetConfig> directoryConfigs;
  final List<LintTargetConfig> individualSkillConfigs;
  final Map<String, RuleConfigPatch> ruleConfigs;

  /// Problems in the configuration file, such as invalid YAML, an unknown
  /// key, or a rule name that matches no built-in rule. Entries under an
  /// unknown key or rule name are left out of the configuration.
  /// An error about a configuration file starts with the `<file>:<line>` of
  /// the entry it is about. The file is relative to the working directory
  /// when it is inside it.
  /// Errors without a location come first, then the rest in line order.
  ///
  /// The `skills_lint` command fails on these; `validateSkills` only warns
  /// ([#152](https://github.com/google/skills_lint.dart/issues/152) makes it
  /// fail).
  final List<String> parsingErrors;

  /// The problems behind [parsingErrors], or `null` for a configuration built
  /// by a caller. Read with [configProblemsOf].
  final List<ConfigProblem>? _problems;

  /// Converts this configuration into its YAML representation.
  Map<String, Object?> toYaml() {
    final skillsLintMap = <String, Object?>{};

    if (ruleConfigs.isNotEmpty) {
      skillsLintMap[ConfigParser.rulesKey] = <String, Object?>{
        for (final MapEntry<String, RuleConfigPatch> entry in ruleConfigs.entries)
          entry.key: entry.value.toYaml(),
      };
    }

    if (directoryConfigs.isNotEmpty) {
      skillsLintMap[ConfigParser.directoriesKey] = <Map<String, Object?>>[
        for (final LintTargetConfig dir in directoryConfigs) dir.toYaml(),
      ];
    }

    if (individualSkillConfigs.isNotEmpty) {
      skillsLintMap[ConfigParser.individualSkillsKey] = <Map<String, Object?>>[
        for (final LintTargetConfig skill in individualSkillConfigs) skill.toYaml(),
      ];
    }

    return <String, Object?>{ConfigParser.skillsLintKey: skillsLintMap};
  }

  /// Converts this configuration into a formatted YAML string.
  String toYamlString() => ConfigSerializer.toYamlString(toYaml());

  // TODO(reidbaker): https://github.com/google/skills_lint.dart/issues/75
  @Deprecated('Use ruleConfigs instead')
  Map<String, AnalysisSeverity> get configuredRules {
    final resolvedSeverities = <String, AnalysisSeverity>{};
    for (final MapEntry<String, RuleConfigPatch> entry in ruleConfigs.entries) {
      final AnalysisSeverity? severity = entry.value.severity;
      if (severity != null) {
        resolvedSeverities[entry.key] = severity;
      }
    }
    return resolvedSeverities;
  }
}
