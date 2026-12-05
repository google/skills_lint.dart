// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:yaml/yaml.dart';

import '../feature/yaml/frontmatter_parser.dart';
import '../models/skill_frontmatter.dart';

/// Maximum number of characters allowed in a skill name by the Agent Skills
/// specification.
const int maxSkillNameLength = 64;

final RegExp _allowedSkillNameCharacters = RegExp(r'^[a-z0-9-]+$');

// Matches a leading YAML tag (`!<verbatim>`, `!!int`, `!local`, or `!`) plus
// the horizontal whitespace and any `#` comment lines before the scalar text.
final RegExp _leadingYamlTag = RegExp(
  r'^(?:!<[^>]+>|!\S*)(?:[ \t]+(?:#[^\r\n]*)?\r?\n|\r?\n|[ \t]+)(?:[ \t]*#[^\r\n]*\r?\n|[ \t]*\r?\n)*',
);

/// A format rule of the Agent Skills specification that a skill name breaks.
enum SkillNameProblem { uppercase, tooLong, invalidCharacters, edgeHyphen, consecutiveHyphens }

/// Format rules that [skillName] breaks, in diagnostic order.
List<SkillNameProblem> skillNameProblems(String skillName) {
  final String lowercased = skillName.toLowerCase();
  return [
    if (skillName != lowercased) SkillNameProblem.uppercase,
    if (skillName.length > maxSkillNameLength) SkillNameProblem.tooLong,
    // Checked in lowercase so that uppercase letters, already reported,
    // are not reported again as invalid characters.
    if (!_allowedSkillNameCharacters.hasMatch(lowercased)) SkillNameProblem.invalidCharacters,
    if (skillName.startsWith('-') || skillName.endsWith('-')) SkillNameProblem.edgeHyphen,
    if (skillName.contains('--')) SkillNameProblem.consecutiveHyphens,
  ];
}

/// Whether [skillName] is a valid skill name: lowercase ASCII letters,
/// digits and hyphens, from 1 to [maxSkillNameLength] characters, with no
/// leading, trailing or consecutive hyphens.
bool isValidSkillName(String skillName) =>
    skillName.isNotEmpty && skillNameProblems(skillName).isEmpty;

/// Normalizes [input] into a valid skill name token.
///
/// Replaces invalid characters and underscores with hyphens, deduplicates
/// consecutive hyphens, strips leading and trailing hyphens, and truncates
/// to [maxLength].
String normalizeSkillNameToken(String input, {int maxLength = maxSkillNameLength}) {
  String s = input.toLowerCase();
  s = s.replaceAll(RegExp(r'[^a-z0-9\-]+'), '-');
  s = s.replaceAll(RegExp(r'-+'), '-');
  s = s.replaceAll(RegExp(r'^-+|-+$'), '');
  if (s.length > maxLength) {
    s = s.substring(0, maxLength);
    s = s.replaceAll(RegExp(r'-+$'), '');
  }
  return s;
}

/// Value node of the `name` key in [yaml].
///
/// Is `null` when [yaml] has no `name` key.
YamlNode? getNameNode(YamlMap yaml) {
  for (final MapEntry<dynamic, YamlNode> entry in yaml.nodes.entries) {
    if (entry.key is YamlNode && (entry.key as YamlNode).value == SkillFrontmatter.keyName) {
      return entry.value;
    }
  }
  return null;
}

/// Skill name text extracted from [nameNode], the value of the `name` key.
///
/// Is `null` when there is no name, as in `name:`.
///
/// Compare names with this rather than with `nameNode.value`: for
/// `name: 1e3` it gives `1e3`, where `nameNode.value` is the number
/// `1000.0`, and for `name: !!int 7` it gives `7` without the YAML tag.
String? skillNameOf(YamlNode? nameNode) => switch (nameNode) {
  YamlScalar(value: final String skillName) => skillName,
  YamlScalar(value: null) => null,
  // The spec defines a name as text, so read a number or boolean from the
  // source as written, stripping any leading YAML tag and surrounding quotes.
  // A scalar that ends the document spans its trailing spaces, hence the trim.
  final YamlScalar scalar => _untaggedScalarText(scalar),
  _ => nameNode?.value?.toString(),
};

String _untaggedScalarText(YamlScalar scalar) {
  final String text = scalar.span.text.replaceFirst(_leadingYamlTag, '').trim();
  final bool isQuoted =
      scalar.style == ScalarStyle.SINGLE_QUOTED || scalar.style == ScalarStyle.DOUBLE_QUOTED;
  if (isQuoted && text.length >= 2) {
    return text.substring(1, text.length - 1);
  }
  return text;
}

/// Value node of the `name` key in the frontmatter of `SKILL.md` [content].
///
/// Is `null` when [content] has no frontmatter, the frontmatter is not a
/// valid YAML map, or the frontmatter has no `name`.
YamlNode? nameNodeOf(String content) => switch (parseFrontmatter(content)) {
  ParsedFrontmatter(:final YamlMap yaml) => getNameNode(yaml),
  _ => null,
};
