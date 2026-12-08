// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:skills_lint/src/models/config_location.dart';
import 'package:skills_lint/src/models/source_region.dart';
import 'package:source_span/source_span.dart';
import 'package:test/test.dart';

void main() {
  final String cwd = p.normalize(p.absolute(Directory.current.path));

  group('formatConfigLocation', () {
    test('shows a file inside the working directory relative to it', () {
      final String file = p.join(cwd, 'nested', 'skills_lint.yaml');

      expect(
        formatConfigLocation(file, const SourceRegion(startLine: 3, startColumn: 5)),
        '${p.join('nested', 'skills_lint.yaml')}:3',
      );
    });

    test('shows a file outside the working directory as an absolute path', () {
      final String file = p.join(p.dirname(cwd), 'elsewhere', 'skills_lint.yaml');

      expect(formatConfigLocation(file, SourceRegion.wholeFile), '$file:1');
    });
  });

  group('regionOf', () {
    test('reads the 1-based line and column of the start of the span', () {
      final source = SourceFile.fromString('a: 1\nkey: value\n');

      final SourceRegion region = regionOf(source.span(10, 15));

      expect((region.startLine, region.startColumn), (2, 6));
    });
  });
}
