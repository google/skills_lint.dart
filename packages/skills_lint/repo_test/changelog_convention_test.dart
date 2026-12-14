// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'src/changelog.dart';

/// The lines of CHANGELOG.md, read on first use so that a read failure fails
/// a test instead of the whole suite.
final List<String> _lines = File('CHANGELOG.md').readAsLinesSync();

/// The index of the top `## ` heading in [_lines], or -1.
final int _start = _lines.indexWhere((String l) => l.startsWith('## '));

/// The version in the top `## ` heading.
final String _heading = _start == -1 ? '' : _lines[_start].substring(3).trim();

/// The lines of the top section, below its heading.
final List<String> _section = _start == -1
    ? const []
    : _lines.skip(_start + 1).takeWhile((String l) => !l.startsWith('## ')).toList();

/// The environment variable that names the git ref to compare released
/// sections against. CI sets it to the pull request's base commit.
const String baseRefVariable = 'CHANGELOG_BASE_REF';

/// Checks the top CHANGELOG section.
///
/// Only the section under the first `## ` heading is checked. Released
/// sections are not rewritten, so they are not checked. Each entry is a
/// `- ` bullet. In a `-wip` section, each bullet sits under one of the
/// [sectionHeadings].
///
/// When [baseRefVariable] is set, also checks that no released section
/// differs from the one at that ref.
void main() {
  test('CHANGELOG has a version heading', () {
    expect(_start, isNot(-1), reason: 'CHANGELOG.md has no "## " version heading.');
  });

  test('top CHANGELOG section entries tell users only what they need', () {
    final List<String> long = [
      for (final String bullet in changelogBullets(_section))
        if (bullet.length > maxBulletLength) bullet,
    ];
    expect(
      long,
      isEmpty,
      reason:
          'These entries in the "$_heading" section of CHANGELOG.md are longer than '
          '$maxBulletLength characters. Shorten each one to what a user needs to know '
          'about the change, and move the rest of the detail to the docs or the pull '
          'request:\n'
          '${long.map(changelogBulletPreview).join('\n')}',
    );
  });

  test('-wip CHANGELOG section groups entries under the listed headings', () {
    if (!_heading.endsWith('-wip')) {
      markTestSkipped('The top section, "$_heading", is released.');
      return;
    }
    final List<String> problems = changelogHeadingProblems(_section);
    expect(
      problems,
      isEmpty,
      reason:
          'The "$_heading" section of CHANGELOG.md must put each entry under one of '
          'these "### " headings, in this order, each at most once, leaving out empty '
          'ones: ${sectionHeadings.join(', ')}. See "Changelog sections" in '
          'CONTRIBUTING.md.\n'
          '${problems.join('\n')}',
    );
  });

  test('released CHANGELOG sections are unchanged', () {
    final String? ref = Platform.environment[baseRefVariable];
    if (ref == null || ref.isEmpty) {
      markTestSkipped('Set $baseRefVariable to a git ref to compare against.');
      return;
    }
    final ProcessResult result = Process.runSync('git', [
      'show',
      '$ref:packages/skills_lint/CHANGELOG.md',
    ]);
    expect(result.exitCode, 0, reason: 'git show failed: ${result.stderr}');
    final List<String> base = const LineSplitter().convert(result.stdout as String);
    expect(
      releasedSectionsUnchanged(base, _lines),
      isTrue,
      reason:
          'A released section of CHANGELOG.md differs from the one at $ref. '
          'Change only the -wip section. Released sections stay as published, '
          'whitespace included. Add the "override: released changelog" label to '
          'the pull request if the edit is intentional.',
    );
  });
}
