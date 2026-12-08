// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:meta/meta.dart';

import 'models/analysis_severity.dart';
import 'models/check_type.dart';
import 'models/rule_config.dart';
import 'path_utils.dart';
import 'rule_registry.dart';

/// A configuration target whose paths are already anchored to absolute paths.
@immutable
class AnchoredLintTarget {
  const AnchoredLintTarget({
    required this.path,
    this.ruleConfigs = const {},
    this.ignoreFile,
    this.configDirectory,
  });

  /// Absolute, normalized path of the directory or individual skill this target covers.
  final String path;

  /// Rule patches declared on this target.
  final Map<String, RuleConfigPatch> ruleConfigs;

  /// Absolute, normalized path to this target's ignore file, or `null` when unset.
  final String? ignoreFile;

  /// Absolute path of the directory that holds the configuration file that
  /// declared this target, or `null` for a target built in code.
  final String? configDirectory;
}

/// Resolves effective rule settings and ignore-file paths for anchored skill paths.
///
/// Layers settings in deterministic precedence order: built-in defaults,
/// [globalRuleConfigs], each entry in [targets] that covers the skill path in
/// order, and finally [overrides]. All paths supplied to this resolver must
/// already be absolute and normalized.
@immutable
class RuleConfigResolver {
  const RuleConfigResolver({
    this.globalRuleConfigs = const {},
    this.targets = const [],
    this.overrides = const {},
    this.ignoreFileOverride,
  });

  /// Repository-wide rule patches layered directly over built-in defaults.
  final Map<String, RuleConfigPatch> globalRuleConfigs;

  /// Anchored directory and individual-skill targets applied in order.
  final List<AnchoredLintTarget> targets;

  /// Caller-supplied rule patches (such as CLI flags) applied last.
  final Map<String, RuleConfigPatch> overrides;

  /// Absolute, normalized ignore-file override that wins over every target, or
  /// `null` when unset.
  final String? ignoreFileOverride;

  /// Computes the effective [RuleConfig] for every configured rule at [skillPath].
  ///
  /// [skillPath] must be an absolute, normalized path.
  Map<String, RuleConfig> resolveRuleConfigs(String skillPath) {
    final resolvedConfigs = <String, RuleConfig>{
      for (final CheckType check in RuleRegistry.allChecks)
        check.name: RuleConfig(severity: check.defaultSeverity),
    };

    void applyPatchMap(Map<String, RuleConfigPatch> patches) {
      for (final MapEntry<String, RuleConfigPatch> entry in patches.entries) {
        final String ruleName = entry.key;
        final RuleConfigPatch patch = entry.value;
        final RuleConfig base =
            resolvedConfigs[ruleName] ?? const RuleConfig(severity: AnalysisSeverity.disabled);
        resolvedConfigs[ruleName] = patch.applyTo(base);
      }
    }

    // 1. Global configuration.
    applyPatchMap(globalRuleConfigs);

    // 2. Path-specific targets in declaration order.
    for (final AnchoredLintTarget target in targets) {
      if (isAtOrWithin(target.path, skillPath)) {
        applyPatchMap(target.ruleConfigs);
      }
    }

    // 3. Caller overrides take highest precedence.
    applyPatchMap(overrides);

    return resolvedConfigs;
  }

  /// Resolves the ignore-file path that applies to [skillPath], or `null` when
  /// neither [ignoreFileOverride] nor any covering target sets one.
  ///
  /// [skillPath] must be an absolute, normalized path.
  String? resolveIgnoreFile(String skillPath) => resolveIgnoreFileSource(skillPath)?.path;

  /// The ignore file that [resolveIgnoreFile] picks for [skillPath], paired
  /// with the [AnchoredLintTarget.configDirectory] of the target that set it.
  ///
  /// `configDirectory` is `null` when [ignoreFileOverride] or a target built
  /// in code named the file.
  ({String path, String? configDirectory})? resolveIgnoreFileSource(String skillPath) {
    final String? override = ignoreFileOverride;
    if (override != null) {
      return (path: override, configDirectory: null);
    }
    ({String path, String? configDirectory})? source;
    for (final AnchoredLintTarget target in targets) {
      final String? ignoreFile = target.ignoreFile;
      if (ignoreFile != null && isAtOrWithin(target.path, skillPath)) {
        source = (path: ignoreFile, configDirectory: target.configDirectory);
      }
    }
    return source;
  }
}
