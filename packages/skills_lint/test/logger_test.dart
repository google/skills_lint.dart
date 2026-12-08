// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';

import 'package:logging/logging.dart';
import 'package:skills_lint/src/logger.dart';
import 'package:test/test.dart';

void main() {
  group('skillsLintLogger', () {
    test('uses the stable skills_lint logger name contract', () {
      expect(skillsLintLogger.name, equals('skills_lint'));
      expect(skillsLintLogger.fullName, equals('skills_lint'));
      expect(skillsLintLogger, same(Logger('skills_lint')));
    });

    test('delivers records to listeners subscribed on Logger("skills_lint")', () {
      final records = <LogRecord>[];
      final StreamSubscription<LogRecord> subscription = Logger(
        'skills_lint',
      ).onRecord.listen(records.add);
      addTearDown(subscription.cancel);

      skillsLintLogger.warning('sample warning');

      expect(records, hasLength(1));
      expect(records.single.loggerName, equals('skills_lint'));
      expect(records.single.level, equals(Level.WARNING));
      expect(records.single.message, equals('sample warning'));
    });
  });
}
