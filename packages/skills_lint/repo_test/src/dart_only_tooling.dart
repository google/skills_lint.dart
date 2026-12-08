// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Finds non-Dart script files in the repository outside an explicit table of
/// exceptions.
///
/// Repository tooling, test harnesses, evaluation harnesses, and developer
/// automation are written in Dart so every contributor and CI platform runs
/// them with the Dart SDK alone. Files under `third_party/` are skipped
/// because they are vendored code that this repository does not own.
///
/// Change this rule if the repository adopts another scripting runtime for
/// developer tooling or ships another non-Dart installer asset.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// File extensions treated as non-Dart scripts.
const Set<String> scriptExtensions = {
  '.py',
  '.sh',
  '.bash',
  '.zsh',
  '.js',
  '.mjs',
  '.cjs',
  '.ts',
  '.rb',
  '.pl',
  '.ps1',
  '.bat',
  '.cmd',
  '.mk',
};

/// Lowercased file names treated as non-Dart tooling files regardless of
/// extension.
const Set<String> scriptFileNames = {'makefile', 'gnumakefile', 'justfile'};

/// Whitespace separating tokens on a `#!` interpreter line.
final RegExp _whitespace = RegExp(r'\s+');

/// Maximum number of leading bytes inspected when checking for a `#!` line.
const int _shebangProbeBytes = 256;

/// The script paths that [checkDartOnlyTooling] reports, each sorted by path.
typedef DartOnlyToolingCheck = ({
  /// Each script file not covered by an exception.
  List<String> unexpected,

  /// Each exception entry that matched no script file.
  List<String> stale,
});

/// Checks repository-relative [paths] with `/` separators for non-Dart tooling
/// files outside [exceptions].
///
/// A file counts as non-Dart tooling when its extension is in
/// [scriptExtensions], its lowercased basename is in [scriptFileNames] (such
/// as `Makefile`, `GNUmakefile`, or `justfile`), or its first line returned by
/// [readFirstLine] starts with `#!` and does not invoke `dart`.
///
/// Keys in [exceptions] are exact repository-relative file paths or directory
/// prefixes ending in `/`, mapped to the reason each exception exists. Files
/// under `third_party/` are skipped as vendored code.
DartOnlyToolingCheck checkDartOnlyTooling(
  Iterable<String> paths, {
  required Map<String, String> exceptions,
  required String? Function(String path) readFirstLine,
}) {
  final List<String> scripts = [
    for (final String path in paths)
      if (!path.startsWith('third_party/') && _isNonDartScript(path, readFirstLine)) path,
  ];
  final Set<String> matchedExceptions = {};
  final List<String> unexpected = [];
  for (final path in scripts) {
    var covered = false;
    for (final String exception in exceptions.keys) {
      if (_matchesException(path, exception)) {
        matchedExceptions.add(exception);
        covered = true;
      }
    }
    if (!covered) {
      unexpected.add(path);
    }
  }
  final List<String> stale = [
    for (final String exception in exceptions.keys)
      if (!matchedExceptions.contains(exception)) exception,
  ];
  unexpected.sort();
  stale.sort();
  return (unexpected: unexpected, stale: stale);
}

/// Reads the first line of the regular file at [filePath] when that file starts
/// with `#!`, or returns `null` otherwise.
///
/// Reads only the leading bytes so binary files and large files are skipped
/// without decoding them as UTF-8.
String? readShebangLine(String filePath) {
  if (FileSystemEntity.typeSync(filePath, followLinks: false) != FileSystemEntityType.file) {
    return null;
  }
  final RandomAccessFile handle = File(filePath).openSync();
  final Uint8List bytes;
  try {
    bytes = handle.readSync(_shebangProbeBytes);
  } finally {
    handle.closeSync();
  }
  // ASCII '#' (0x23) followed by '!' (0x21).
  if (bytes.length < 2 || bytes[0] != 0x23 || bytes[1] != 0x21) {
    return null;
  }
  int end = bytes.length;
  for (var i = 2; i < bytes.length; i++) {
    if (bytes[i] == 0x0A || bytes[i] == 0x0D) {
      end = i;
      break;
    }
  }
  return utf8.decode(bytes.sublist(0, end), allowMalformed: true);
}

bool _isNonDartScript(String path, String? Function(String path) readFirstLine) {
  final String basename = p.posix.basename(path).toLowerCase();
  if (scriptFileNames.contains(basename)) {
    return true;
  }
  if (scriptExtensions.contains(p.posix.extension(path).toLowerCase())) {
    return true;
  }
  return _hasNonDartShebang(readFirstLine(path));
}

bool _hasNonDartShebang(String? firstLine) {
  if (firstLine == null || !firstLine.startsWith('#!')) {
    return false;
  }
  final String body = firstLine.substring(2).trim();
  if (body.isEmpty) {
    return true;
  }
  final List<String> tokens = body.split(_whitespace);
  final String command = p.posix.basename(tokens.first);
  if (command == 'dart') {
    return false;
  }
  if (command == 'env') {
    for (final String token in tokens.skip(1)) {
      if (token.startsWith('-') || token.contains('=')) {
        continue;
      }
      return p.posix.basename(token) != 'dart';
    }
    return true;
  }
  return true;
}

bool _matchesException(String path, String exception) =>
    exception.endsWith('/') ? path.startsWith(exception) : path == exception;
