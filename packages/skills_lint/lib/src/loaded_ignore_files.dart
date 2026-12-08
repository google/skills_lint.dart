// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'models/skills_ignores.dart';
import 'write/write_boundary.dart';

/// An ignore file that a validation session has loaded, and what the session
/// still has to do with it.
class LoadedIgnoreFile {
  LoadedIgnoreFile(this.ignores);

  /// The entries read from the file.
  final SkillsIgnores ignores;

  /// Whether a skills root was validated with this file. Its entries for
  /// skills that were not validated are then reported as stale too.
  bool usedBySkillsRoot = false;

  /// Whether `--fix` renamed a skill in [ignores] since the file was last
  /// saved, so the file must be saved even without `--generate-baseline`.
  bool needsSave = false;

  /// The [WriteBoundary] of every target that loaded this file.
  ///
  /// Targets can share an ignore file, so saving it must stay inside all of
  /// their boundaries.
  final List<WriteBoundary> boundaries = [];
}

/// The ignore files loaded in one validation session, keyed by the path each
/// was loaded from.
///
/// Paths that reach the same file through a symlink share one
/// [LoadedIgnoreFile], so every target sees the same entries and each stale
/// entry is reported once.
class LoadedIgnoreFiles {
  final Map<String, LoadedIgnoreFile> _byPath = {};

  /// The key in [_byPath] of each file, by its path with symlinks resolved.
  final Map<String, String> _keyByResolvedPath = {};

  /// The file loaded from [path], or `null` if none was.
  LoadedIgnoreFile? operator [](String path) => _byPath[path];

  /// Every loaded file, by the path it was loaded from.
  Iterable<MapEntry<String, LoadedIgnoreFile>> get entries => _byPath.entries;

  /// The path that the file at [path] was loaded from, which differs from
  /// [path] when the two reach the same file through a symlink. Returns
  /// [path] when no loaded file matches.
  String keyFor(String path) {
    if (_byPath.containsKey(path)) {
      return path;
    }
    final String? resolved = _resolveLinks(path);
    return resolved == null ? path : _keyByResolvedPath[resolved] ?? path;
  }

  /// Records [file] as loaded from [path].
  void add(String path, LoadedIgnoreFile file) {
    _byPath[path] = file;
    recordOnDisk(path);
  }

  /// Rekeys the file loaded from [from] to [to], after `--fix` moved it.
  void move({required String from, required String to}) {
    if (from == to) {
      return;
    }
    final LoadedIgnoreFile? file = _byPath.remove(from);
    if (file != null) {
      _byPath[to] = file;
    }
    _keyByResolvedPath.removeWhere((_, String key) => key == from);
    recordOnDisk(to);
  }

  /// Lets [keyFor] match [path] through symlinks once a file exists there,
  /// such as after a baseline is first written to it.
  void recordOnDisk(String path) {
    final String? resolved = _resolveLinks(path);
    if (resolved != null) {
      _keyByResolvedPath.putIfAbsent(resolved, () => path);
    }
  }

  static String? _resolveLinks(String path) {
    try {
      return File(path).resolveSymbolicLinksSync();
    } on FileSystemException {
      return null;
    }
  }
}
