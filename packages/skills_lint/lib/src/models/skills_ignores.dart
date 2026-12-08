// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'ignore_entry.dart';

/// Default filename for the per-run ignore baseline file.
const defaultIgnoreFileName = 'skills_lint_ignore.json';

/// Represents the top-level structure of the skills ignore JSON file.
class SkillsIgnores {
  SkillsIgnores({required this.skills});

  static const String skillsKey = 'skills';

  /// Map of skill names to their list of ignore entries.
  final Map<String, List<IgnoreEntry>> skills;

  /// Moves any ignore entries stored under [oldSkillName] to [newSkillName].
  ///
  /// Returns `true` if [oldSkillName] had entries and was moved.
  bool renameSkill(String oldSkillName, String newSkillName) {
    if (oldSkillName == newSkillName) {
      return false;
    }
    final List<IgnoreEntry>? moved = skills.remove(oldSkillName);
    if (moved == null) {
      return false;
    }
    final List<IgnoreEntry>? existing = skills[newSkillName];
    if (existing == null) {
      skills[newSkillName] = moved;
      return true;
    }
    // An entry with a different subject covers different findings, so it
    // stays.
    final seen = <(String, String, String?)>{
      for (final IgnoreEntry entry in existing) entry.identity,
    };
    for (final IgnoreEntry entry in moved) {
      if (seen.add(entry.identity)) {
        existing.add(entry);
      }
    }
    return true;
  }

  /// Converts the ignore set to a JSON map.
  Map<String, dynamic> toJson() => <String, dynamic>{
    skillsKey: {
      for (final MapEntry<String, List<IgnoreEntry>>(:key, :value) in skills.entries)
        key: [for (final IgnoreEntry entry in value) entry.toJson()],
    },
  };
}
