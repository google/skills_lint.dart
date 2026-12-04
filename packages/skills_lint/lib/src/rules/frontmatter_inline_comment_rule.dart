// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:yaml/yaml.dart';

import '../models/analysis_severity.dart';
import '../models/skill_context.dart';
import '../models/skill_rule.dart';
import '../models/source_region.dart';
import '../models/validation_error.dart';

/// Enforces that YAML frontmatter does not place inline `#` comments on the
/// same line as an unquoted value.
///
/// YAML treats whitespace followed by `#` on an unquoted scalar line as a
/// comment, which silently truncates values such as `description: fix #123`.
class FrontmatterInlineCommentRule extends SkillRule {
  FrontmatterInlineCommentRule({this.severity = defaultSeverity});

  static const String ruleName = 'frontmatter-inline-comment';
  static const AnalysisSeverity defaultSeverity = AnalysisSeverity.disabled;

  @override
  String get name => ruleName;

  @override
  final AnalysisSeverity severity;

  static final RegExp _trailingCommentRegex = RegExp(r'([ \t]+)(#[^\r\n]*)');

  @override
  Future<List<ValidationError>> validate(SkillContext context) async {
    final YamlMap? yaml = context.parsedYaml;
    if (yaml == null) {
      return const [];
    }

    final ({String content, int offset})? frontmatter = context.frontmatterSlice;
    if (frontmatter == null) {
      return const [];
    }

    final errors = <ValidationError>[];
    _checkNode(yaml, frontmatter.content, frontmatter.offset, context, errors);
    return errors;
  }

  void _checkNode(
    YamlNode node,
    String yamlStr,
    int yamlOffset,
    SkillContext context,
    List<ValidationError> errors,
  ) {
    if (node is YamlMap) {
      for (final YamlNode value in node.nodes.values) {
        _checkNode(value, yamlStr, yamlOffset, context, errors);
      }
      return;
    }
    if (node is YamlList) {
      for (final YamlNode item in node.nodes) {
        _checkNode(item, yamlStr, yamlOffset, context, errors);
      }
      return;
    }
    if (node is YamlScalar && node.style == ScalarStyle.PLAIN) {
      _checkPlainScalar(node, yamlStr, yamlOffset, context, errors);
    }
  }

  void _checkPlainScalar(
    YamlScalar node,
    String yamlStr,
    int yamlOffset,
    SkillContext context,
    List<ValidationError> errors,
  ) {
    int scanOffset = node.span.end.offset;
    int scanColumn = node.span.end.column;
    if (scanOffset < 0 || scanOffset >= yamlStr.length) {
      return;
    }
    // For an empty scalar after `:` or `-` (for example `description: #123`),
    // package:yaml places the zero-length span on the `:` or `-` itself.
    if (node.span.length == 0 && (yamlStr[scanOffset] == ':' || yamlStr[scanOffset] == '-')) {
      scanOffset += 1;
      scanColumn += 1;
      if (scanOffset >= yamlStr.length) {
        return;
      }
    }
    final Match? commentMatch = _trailingCommentRegex.matchAsPrefix(yamlStr, scanOffset);
    if (commentMatch == null) {
      return;
    }
    final String leadingSpace = commentMatch.group(1)!;
    final String comment = commentMatch.group(2)!;
    final int commentOffset = scanOffset + leadingSpace.length;
    final int line = context.offsetToLine(yamlOffset + commentOffset);
    final int startColumn = scanColumn + leadingSpace.length + 1;
    final int endColumn = startColumn + comment.length;

    errors.add(
      ValidationError(
        ruleId: name,
        severity: severity,
        file: SkillContext.skillFileName,
        message:
            "Inline YAML comment on an unquoted frontmatter value. Move the comment to its own line, or quote the value if '#' is literal text.",
        markdownMessage:
            '**Inline YAML comment on unquoted frontmatter value**\n\n'
            '**How to fix:**\n'
            '- Move the comment to its own line above the field.\n'
            '- Or wrap the value in quotes if `#` is literal text.',
        region: SourceRegion(
          startLine: line,
          startColumn: startColumn,
          endLine: line,
          endColumn: endColumn,
        ),
      ),
    );
  }
}
