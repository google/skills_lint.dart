// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:skills_lint/src/loaded_ignore_files.dart';
import 'package:skills_lint/src/models/skills_ignores.dart';
import 'package:test/test.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('loaded_ignore_files_test');
  });

  tearDown(() {
    tempDir.deleteSync(recursive: true);
  });

  String writeIgnoreFile(String name) {
    final String path = p.join(tempDir.path, name);
    File(path).writeAsStringSync('{"skills": {}}');
    return path;
  }

  /// Creates a symlink at [link] to [target], or marks the test skipped and
  /// returns `false` when this platform cannot create one here.
  bool tryCreateLink(String link, String target) {
    try {
      Link(link).createSync(target);
      return true;
    } on FileSystemException {
      markTestSkipped('This platform cannot create a file symlink here.');
      return false;
    }
  }

  LoadedIgnoreFile newFile() => LoadedIgnoreFile(SkillsIgnores(skills: {}));

  group('LoadedIgnoreFiles.keyFor', () {
    test('returns the path a file was loaded from for a symlink to it', () {
      final String real = writeIgnoreFile('real.json');
      final String link = p.join(tempDir.path, 'link.json');
      if (!tryCreateLink(link, real)) {
        return;
      }
      final files = LoadedIgnoreFiles()..add(real, newFile());

      expect(files.keyFor(link), real);
    });

    test('returns the path itself when no loaded file matches', () {
      final String other = writeIgnoreFile('other.json');
      final files = LoadedIgnoreFiles()..add(writeIgnoreFile('real.json'), newFile());

      expect(files.keyFor(other), other);
      expect(
        files.keyFor(p.join(tempDir.path, 'missing.json')),
        p.join(tempDir.path, 'missing.json'),
      );
    });

    test('matches a symlink once recordOnDisk sees a file created after loading', () {
      final String path = p.join(tempDir.path, 'later.json');
      final files = LoadedIgnoreFiles()..add(path, newFile());
      writeIgnoreFile('later.json');
      final String link = p.join(tempDir.path, 'link.json');
      if (!tryCreateLink(link, path)) {
        return;
      }

      expect(files.keyFor(link), link, reason: 'the file did not exist when it was added');
      files.recordOnDisk(path);
      expect(files.keyFor(link), path);
    });
  });

  group('LoadedIgnoreFiles.move', () {
    test('rekeys the same file and its state to the new path', () {
      final String from = writeIgnoreFile('from.json');
      final String to = writeIgnoreFile('to.json');
      final LoadedIgnoreFile file = newFile()..usedBySkillsRoot = true;
      final files = LoadedIgnoreFiles()..add(from, file);

      files.move(from: from, to: to);

      expect(files[from], isNull);
      expect(files[to], same(file));
      expect(files[to]!.usedBySkillsRoot, isTrue);
      expect(files.entries.map((e) => e.key), [to]);
    });
  });

  group('LoadedIgnoreFile.takeNeedsSave', () {
    test('is true once after markNeedsSave', () {
      final LoadedIgnoreFile file = newFile();

      expect(file.takeNeedsSave(), isFalse);
      file.markNeedsSave();
      expect(file.takeNeedsSave(), isTrue);
      expect(file.takeNeedsSave(), isFalse);
    });
  });
}
