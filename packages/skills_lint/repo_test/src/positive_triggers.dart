// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Validates `positive_triggers` entries in skill `triggers.json` files.
library;

/// Key of the prompt string in an object entry of `positive_triggers`.
const String keyPrompt = 'prompt';

/// Key of the skill-name list in an object entry of `positive_triggers`.
const String keyPermittedCoTriggers = 'permitted_co_triggers';

/// Result of [checkPositiveTriggers].
typedef PositiveTriggersCheck = ({Set<String> prompts, List<String> errors});

/// Checks a `positive_triggers` value from a `triggers.json` file.
///
/// Each entry is either a prompt string or an object with exactly the keys
/// [keyPrompt] and [keyPermittedCoTriggers]. Every name in
/// [keyPermittedCoTriggers] must be in [knownSkills] and must differ from
/// [skill].
///
/// Returns the trimmed prompts and one message per violation. `errors` is
/// empty when [raw] is valid.
PositiveTriggersCheck checkPositiveTriggers(
  Object? raw, {
  required String skill,
  required Set<String> knownSkills,
}) {
  final prompts = <String>{};
  final errors = <String>[];
  if (raw is! List<dynamic>) {
    return (prompts: prompts, errors: ['positive_triggers must be a List.']);
  }
  if (raw.isEmpty) {
    errors.add('positive_triggers must not be empty.');
  }
  for (final Object? item in raw) {
    final String? prompt = _entryPrompt(item, skill, knownSkills, errors);
    if (prompt == null) {
      continue;
    }
    if (prompt.isEmpty) {
      errors.add('Trigger prompt cannot be empty or whitespace.');
    } else if (!prompts.add(prompt)) {
      errors.add('Duplicate positive trigger prompt: "$prompt"');
    }
  }
  return (prompts: prompts, errors: errors);
}

/// Extracts the trimmed prompt of a `positive_triggers` entry, or `null` when
/// the entry has no usable prompt. Adds violations to [errors].
String? _entryPrompt(Object? item, String skill, Set<String> knownSkills, List<String> errors) {
  switch (item) {
    case final String prompt:
      return prompt.trim();
    case final Map<String, dynamic> entry:
      return _objectEntryPrompt(entry, skill, knownSkills, errors);
    default:
      errors.add(
        'Item in positive_triggers must be a String or an object with '
        '"$keyPrompt" and "$keyPermittedCoTriggers": $item',
      );
      return null;
  }
}

String? _objectEntryPrompt(
  Map<String, dynamic> entry,
  String skill,
  Set<String> knownSkills,
  List<String> errors,
) {
  const Set<String> expectedKeys = {keyPrompt, keyPermittedCoTriggers};
  final Set<String> keys = entry.keys.toSet();
  if (keys.length != expectedKeys.length || !keys.containsAll(expectedKeys)) {
    errors.add(
      'Object entry in positive_triggers must have exactly the keys '
      '"$keyPrompt" and "$keyPermittedCoTriggers": $entry',
    );
    return null;
  }
  final Object? prompt = entry[keyPrompt];
  if (prompt is! String) {
    errors.add('"$keyPrompt" in positive_triggers must be a String: $entry');
    return null;
  }
  _checkCoTriggers(entry[keyPermittedCoTriggers], skill, knownSkills, errors);
  return prompt.trim();
}

void _checkCoTriggers(Object? raw, String skill, Set<String> knownSkills, List<String> errors) {
  if (raw is! List<dynamic> || raw.isEmpty) {
    errors.add('"$keyPermittedCoTriggers" must be a non-empty list of skill names.');
    return;
  }
  final seen = <String>{};
  for (final Object? name in raw) {
    if (name is! String) {
      errors.add('"$keyPermittedCoTriggers" entries must be Strings: $name');
    } else if (name == skill) {
      errors.add('"$keyPermittedCoTriggers" must not list the target skill "$skill".');
    } else if (!seen.add(name)) {
      errors.add('"$keyPermittedCoTriggers" has duplicate skill "$name".');
    } else if (!knownSkills.contains(name)) {
      errors.add('"$keyPermittedCoTriggers" names unknown skill "$name".');
    }
  }
}
