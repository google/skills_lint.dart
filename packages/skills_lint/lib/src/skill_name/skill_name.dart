// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:yaml/yaml.dart';

import '../models/skill_frontmatter.dart';

/// Maximum number of characters allowed in a skill name by the Agent Skills
/// specification.
const int maxSkillNameLength = 64;

final RegExp _allowedSkillNameCharacters = RegExp(r'^[a-z0-9-]+$');
final RegExp _whitespace = RegExp(r'\s+');
final RegExp _nonAlphanumeric = RegExp(r'[^a-z0-9]+');
final RegExp _edgeHyphens = RegExp(r'^-+|-+$');
final RegExp _trailingHyphens = RegExp(r'-+$');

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
  s = s.replaceAll(_nonAlphanumeric, '-');
  s = s.replaceAll(_edgeHyphens, '');
  if (s.length > maxLength) {
    s = s.substring(0, maxLength);
    s = s.replaceAll(_trailingHyphens, '');
  }
  return s;
}

/// Value node of the `name` key in [yaml].
///
/// Is `null` when [yaml] has no `name` key.
YamlNode? getNameNode(YamlMap yaml) => yaml.nodes[SkillFrontmatter.keyName];

/// Skill name text extracted from [nameNode], the value of the `name` key.
///
/// Is `null` when [nameNode] is `null` or holds no value, as in `name:`.
/// Non-scalar nodes such as [YamlList] and [YamlMap] fall back to
/// `nameNode.value?.toString()`.
///
/// Compare names with `skillNameOf` rather than `nameNode.value`: for
/// `name: 1e3` it gives `1e3`, where `nameNode.value` is the number
/// `1000.0`, and for `name: !!int 7` or `name: !!int "7"` it gives `7` without
/// the YAML tag or outer quotes.
String? skillNameOf(YamlNode? nameNode) => switch (nameNode) {
  YamlScalar(value: final String skillName) => skillName,
  YamlScalar(value: null) => null,
  // The spec defines a name as text, and a number or boolean is one token with
  // no whitespace inside. Trailing comments are outside the scalar's span;
  // slicing a quoted scalar or taking the last whitespace-separated token drops
  // any leading YAML tag and any comment lines between the tag and the value,
  // as well as trailing spaces.
  final YamlScalar scalar => _nonStringScalarText(scalar),
  _ => nameNode?.value?.toString(),
};

String _nonStringScalarText(YamlScalar scalar) {
  final String trimmed = scalar.span.text.trim();
  final String? quote = switch (scalar.style) {
    ScalarStyle.DOUBLE_QUOTED => '"',
    ScalarStyle.SINGLE_QUOTED => "'",
    _ => null,
  };
  if (quote != null && trimmed.length >= 2 && trimmed.endsWith(quote)) {
    final int open = trimmed.lastIndexOf(quote, trimmed.length - 2);
    if (open != -1) {
      return trimmed.substring(open + 1, trimmed.length - 1).trim();
    }
  }
  return trimmed.split(_whitespace).last;
}
