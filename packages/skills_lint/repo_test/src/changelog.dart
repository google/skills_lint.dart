// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Checks `CHANGELOG.md` bullet lengths, `-wip` section headings, and released
/// section immutability.
library;

/// The longest bullet allowed in the top CHANGELOG section.
///
/// This is a proxy. The goal is that each entry tells a user what they need
/// to know about a change, briefly. An entry longer than this is likely
/// carrying detail that belongs in the docs or the pull request.
const int maxBulletLength = 300;

/// The `### ` headings allowed in a `-wip` section, in the order they must appear.
///
/// CONTRIBUTING.md says what belongs under each one.
const List<String> sectionHeadings = [
  'Breaking changes',
  'New rules',
  'Behavior changes',
  'New features',
  'Bug fixes',
];

/// Whether the released sections of [base] appear unchanged at the end of
/// [head].
///
/// Released sections start at the first `## ` heading that does not end in
/// `-wip`. [head] may add sections above them.
bool releasedSectionsUnchanged(List<String> base, List<String> head) {
  final List<String> before = _released(base);
  final List<String> after = _released(head);
  if (after.length < before.length) {
    return false;
  }
  final int offset = after.length - before.length;
  for (var i = 0; i < before.length; i++) {
    if (after[offset + i] != before[i]) {
      return false;
    }
  }
  return true;
}

/// The part of [lines] from the first released `## ` heading down.
List<String> _released(List<String> lines) {
  final int start = lines.indexWhere((String l) => l.startsWith('## ') && !l.endsWith('-wip'));
  return start == -1 ? const [] : lines.sublist(start);
}

/// Describes each heading problem in [section].
List<String> changelogHeadingProblems(List<String> section) {
  final problems = <String>[];
  var lastIndex = -1;
  String? current;
  var currentHasBullets = false;
  var sawHeading = false;
  void closeHeading() {
    if (current != null && !currentHasBullets) {
      problems.add('- "### $current" has no entries. Leave it out.');
    }
  }

  for (final line in section) {
    if (line.startsWith('#')) {
      closeHeading();
      sawHeading = true;
      current = line.startsWith('### ') ? line.substring(4).trim() : line;
      currentHasBullets = false;
      final int index = sectionHeadings.indexOf(current);
      if (index == -1) {
        problems.add('- "$line" is not one of the "### " headings.');
        current = null;
      } else if (index <= lastIndex) {
        problems.add('- "$line" is out of order or repeated.');
      } else {
        lastIndex = index;
      }
    } else if (line.startsWith('- ')) {
      if (!sawHeading) {
        problems.add('${changelogBulletPreview(line.substring(2).trim())} is not under a heading.');
      }
      currentHasBullets = true;
    }
  }
  closeHeading();
  return problems;
}

/// Collects the bullets in [lines], joining wrapped lines.
///
/// `### ` headings end the bullet before them.
List<String> changelogBullets(Iterable<String> lines) {
  final bullets = <String>[];
  var inBullet = false;
  for (final line in lines) {
    if (line.startsWith('- ')) {
      bullets.add(line.substring(2).trim());
      inBullet = true;
    } else if (line.startsWith('#')) {
      inBullet = false;
    } else if (line.trim().isNotEmpty && inBullet) {
      bullets.last = '${bullets.last} ${line.trim()}';
    }
  }
  return bullets;
}

/// Formats [bullet] with its character length for failure output.
String changelogBulletPreview(String bullet) =>
    '- (${bullet.length} chars) "${bullet.length > 80 ? '${bullet.substring(0, 80)}...' : bullet}"';
