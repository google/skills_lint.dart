// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:logging/logging.dart';

/// Shared `package:logging` logger for `skills_lint`.
///
/// The `'skills_lint'` logger name is a contract: library callers subscribe to
/// `Logger('skills_lint')` (or filter `Logger.root` records by
/// `record.loggerName`) to capture diagnostic and operational log events.
/// Changing the name breaks downstream listeners.
final Logger skillsLintLogger = Logger('skills_lint');
