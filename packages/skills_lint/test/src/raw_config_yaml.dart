// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Marks a raw `skills_lint:` YAML string literal as intentional for parser
/// error-handling or YAML syntax edge-case tests.
///
/// The repo convention check in `repo_test/raw_config_yaml_convention_test.dart`
/// exempts the first argument of `rawConfigYaml` calls so tests that cannot use
/// `Configuration.toYamlString()` document why in [reason].
String rawConfigYaml(String yaml, {required String reason}) => yaml;
