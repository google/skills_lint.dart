// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:source_span/source_span.dart';
import 'package:yaml/yaml.dart';

import '../models/skill_context.dart';
import '../models/skill_frontmatter.dart';
import 'skill_name.dart';

/// Whether [skillName] is [prefix] or starts with [prefix] followed by a
/// hyphen.
bool hasNamePrefix(String skillName, String prefix) =>
    skillName == prefix || skillName.startsWith('$prefix-');

/// A valid skill name that starts with [prefix] and keeps the rest of
/// [currentName].
///
/// Both names are split into lowercase words (skill names must be lowercase
/// per https://agentskills.io/specification#name-field). If the words of
/// [prefix] appear in [currentName], the words after them are kept, or the
/// words before them when nothing follows.
///
/// Examples:
/// * `suggestPrefixedName(currentName: 'setup', prefix: 'skills_lint')` -> `'skills-lint-setup'`
/// * `suggestPrefixedName(currentName: 'dart-skills-lint-setup', prefix: 'skills_lint')` -> `'skills-lint-setup'`
/// * `suggestPrefixedName(currentName: 'skills_lint_setup', prefix: 'skills_lint')` -> `'skills-lint-setup'`
/// * `suggestPrefixedName(currentName: 'skills_lint', prefix: 'skills_lint')` -> `'skills-lint'`
String suggestPrefixedName({required String currentName, required String prefix}) {
  final List<String> prefixTokens = _tokenize(prefix);
  final List<String> skillTokens = _tokenize(currentName);

  // If the prefix has no alphanumeric words, fall back to normalizing the
  // current name as-is.
  if (prefixTokens.isEmpty) {
    return normalizeSkillNameToken(currentName);
  }

  // Locate the first contiguous occurrence of prefixTokens inside skillTokens
  // so we avoid duplicating the prefix when it already appears in currentName.
  var matchStart = -1;
  for (var i = 0; i <= skillTokens.length - prefixTokens.length; i++) {
    var match = true;
    for (var j = 0; j < prefixTokens.length; j++) {
      if (skillTokens[i + j] != prefixTokens[j]) {
        match = false;
        break;
      }
    }
    if (match) {
      matchStart = i;
      break;
    }
  }

  // Choose the suffix to append after the prefix: when the prefix appears in
  // currentName, prefer the words after it (or the words before it if nothing
  // follows); otherwise keep all words from currentName.
  final List<String> suffixTokens;
  if (matchStart >= 0) {
    final int matchEnd = matchStart + prefixTokens.length;
    final List<String> after = skillTokens.sublist(matchEnd);
    final List<String> before = skillTokens.sublist(0, matchStart);
    suffixTokens = after.isNotEmpty ? after : before;
  } else {
    suffixTokens = skillTokens;
  }

  // Reassemble as `<prefix>-<suffix>` and normalize to a valid skill name.
  final resultTokens = [...prefixTokens, ...suffixTokens];
  final String candidate = resultTokens.join('-');
  return normalizeSkillNameToken(candidate);
}

List<String> _tokenize(String input) =>
    input.toLowerCase().split(RegExp(r'[^a-z0-9]+')).where((token) => token.isNotEmpty).toList();

/// A copy of [SkillContext.rawContent] on [context] with the frontmatter `name`
/// replaced by the value returned by [rename] for the trimmed current name.
///
/// Unchanged when [rename] returns `null`, when [SkillContext.parsedYaml] is
/// `null`, or when the frontmatter has no non-empty scalar `name`.
String renameSkillInFrontmatter(SkillContext context, String? Function(String currentName) rename) {
  final String rawContent = context.rawContent;
  final YamlMap? parsedYaml = context.parsedYaml;
  if (parsedYaml == null) {
    return rawContent;
  }
  final FrontmatterBlock? block = SkillFrontmatter.find(rawContent);
  if (block == null) {
    return rawContent;
  }

  final YamlNode? nameNode = getNameNode(parsedYaml);
  if (nameNode is! YamlScalar) {
    return rawContent;
  }
  final String? currentName = skillNameOf(nameNode)?.trim();
  if (currentName == null || currentName.isEmpty) {
    return rawContent;
  }

  final String? newName = rename(currentName);
  if (newName == null) {
    return rawContent;
  }

  final int yamlOffset = block.yamlOffset;
  final SourceSpan span = nameNode.span;
  final String before = rawContent.substring(0, yamlOffset + span.start.offset);
  final String after = rawContent.substring(yamlOffset + span.end.offset);

  return '$before$newName$after';
}
