// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:skills_lint/skills_lint.dart';
import 'package:skills_lint/src/reporters/reporter.dart';
import 'package:skills_lint/src/write/skill_writer.dart';
import 'package:skills_lint/src/write/write_boundary.dart';

/// A [SkillWriter] that reports a write failure without modifying disk.
class WriteFailingWriter extends SkillWriter {
  WriteFailingWriter(this._reporter) : super(_reporter);

  final Reporter _reporter;

  @override
  Future<ApplyResult> apply(
    Directory skill,
    String content,
    String wantedName,
    WriteBoundary boundary,
  ) async {
    const error = FileSystemException('Cannot open file');
    _reporter.onWriteFailed(
      skillMdPath: p.join(skill.path, SkillContext.skillFileName),
      error: error,
    );
    return WriteFailed(error, dir: skill);
  }
}

/// A [SkillWriter] that renames the skill directory, then fails as if both
/// writing `SKILL.md` and undoing the rename failed.
class RenamesThenFailsWriter extends SkillWriter {
  RenamesThenFailsWriter(this._reporter) : super(_reporter);

  final Reporter _reporter;

  @override
  Future<ApplyResult> apply(
    Directory skill,
    String content,
    String wantedName,
    WriteBoundary boundary,
  ) async {
    final Directory renamed = await skill.rename(p.join(skill.parent.path, wantedName));
    const writeError = FileSystemException('Cannot open file');
    const undoError = FileSystemException('Permission denied');
    _reporter.onRenamedButNotWritten(
      fromPath: skill.path,
      toPath: renamed.path,
      writeError: writeError,
      undoError: undoError,
    );
    return WriteFailed(writeError, dir: renamed);
  }
}
