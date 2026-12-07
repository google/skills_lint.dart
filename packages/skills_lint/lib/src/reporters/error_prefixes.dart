// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Prefixes that start an error message and say what kind of failure the
/// message reports.
abstract final class ErrorPrefixes {
  /// Prefix of a message for an internal tool failure: a bug in `skills_lint`
  /// or in a custom rule.
  static const String tool = 'skills_lint internal error:';

  /// Prefix of a message for a user error: a failure that the user's
  /// arguments, files or environment cause, such as a `--fix` rename onto an
  /// existing directory.
  static const String user = 'Error:';
}
