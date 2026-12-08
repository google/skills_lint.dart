// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

// The public names of package:skills_lint. A top-level declaration is public
// only when a `show` list in this file names it.
// Exported for backwards compatibility despite being @visibleForTesting.
// TODO(reidbaker-agent): https://github.com/google/skills_lint.dart/issues/261
export 'src/cli_options.dart' show resolveRuleConfigsFromCli;
export 'src/config_parser.dart' show ConfigParser, Configuration, LintTargetConfig;
export 'src/config_source.dart' show ConfigSource;
// validateSkillsInternal is exported for backwards compatibility despite being
// @visibleForTesting.
// TODO(reidbaker-agent): https://github.com/google/skills_lint.dart/issues/261
export 'src/entry_point.dart'
    show firstRunGuideMsg, fixApplyDeprecationMsg, runApp, validateSkills, validateSkillsInternal;
export 'src/missing_defaults_exception.dart' show MissingDefaultsException;
export 'src/models/analysis_severity.dart' show AnalysisSeverity;
export 'src/models/custom_rule_parameters.dart' show CustomRuleParameters;
export 'src/models/output_format.dart' show OutputFormat, hasInvalidFixFormatCombination;
export 'src/models/pub_archive.dart'
    show PubArchive, PubArchiveFiles, PubArchiveNotApplicable, PubArchiveUnavailable;
export 'src/models/rule_config.dart' show RuleConfig, RuleConfigPatch;
export 'src/models/skill_context.dart' show SkillContext;
export 'src/models/skill_rule.dart' show SkillRule;
export 'src/models/skills_ignores.dart' show defaultIgnoreFileName;
export 'src/models/source_region.dart' show SourceRegion;
export 'src/models/validation_error.dart' show ValidationError;
export 'src/models/validation_result.dart' show ValidationResult;
export 'src/validation_session.dart' show IgnorePathFor, ValidationSession;
export 'src/validator.dart' show Validator;
