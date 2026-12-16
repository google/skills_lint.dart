// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:skills_lint/skills_lint.dart';
import 'package:skills_lint/src/models/config_notification.dart';
import 'package:skills_lint/src/models/sarif/sarif.dart';
import 'package:skills_lint/src/reporters/json_reporter.dart';
import 'package:skills_lint/src/reporters/sarif_reporter.dart';
import 'package:skills_lint/src/rule_registry.dart';
import 'package:test/test.dart';

import 'test_utils.dart';

void main() {
  group('SARIF 2.1.0 Data Models and Serialization', () {
    test('severityToSarifLevel maps severities correctly', () {
      expect(SarifSerializer.severityToSarifLevel(AnalysisSeverity.error), equals('error'));
      expect(SarifSerializer.severityToSarifLevel(AnalysisSeverity.warning), equals('warning'));
      expect(SarifSerializer.severityToSarifLevel(AnalysisSeverity.disabled), equals('none'));
    });

    test('SarifLog serializes to SARIF 2.1.0 JSON', () {
      const log = SarifLog(
        runs: [
          SarifRun(
            tool: SarifTool(
              driver: SarifDriver(
                rules: [
                  SarifRule(
                    id: 'valid-yaml-metadata',
                    shortDescription: SarifMessage(text: 'Check if YAML metadata is valid.'),
                    helpUri: 'https://github.com/google/skills_lint.dart',
                    defaultConfiguration: SarifReportingConfiguration(level: 'error'),
                  ),
                ],
              ),
            ),
            results: [
              SarifResult(
                ruleId: 'valid-yaml-metadata',
                level: 'error',
                message: SarifMessage(text: 'Missing YAML frontmatter'),
                ruleIndex: 0,
                locations: [
                  SarifLocation(
                    physicalLocation: SarifPhysicalLocation(
                      artifactLocation: SarifArtifactLocation(uri: 'skills/my-skill/SKILL.md'),
                      region: SourceRegion(startLine: 1, startColumn: 1, endLine: 2, endColumn: 5),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      );

      final Map<String, Object?> jsonMap = log.toJson();
      expect(
        jsonMap[SarifLog.keyDollarSchema],
        equals(
          'https://docs.oasis-open.org/sarif/sarif/v2.1.0/errata01/os/schemas/sarif-schema-2.1.0.json',
        ),
      );
      expect(jsonMap[SarifLog.keyVersion], equals('2.1.0'));
      expect(jsonMap[SarifLog.keyRuns], isA<List<Object?>>());

      final runs = jsonMap[SarifLog.keyRuns]! as List<Object?>;
      expect(runs.length, equals(1));
      final run = runs.first! as Map<String, Object?>;
      expect(run.containsKey(SarifRun.keyOriginalUriBaseIds), isFalse);
      final tool = run[SarifRun.keyTool]! as Map<String, Object?>;
      final driver = tool[SarifTool.keyDriver]! as Map<String, Object?>;
      expect(driver[SarifDriver.keyName], equals('skills_lint'));
      expect(driver[SarifDriver.keyInformationUri], equals(SarifDriver.defaultInformationUri));
      final rules = driver[SarifDriver.keyRules]! as List<Object?>;
      final firstRule = rules.first! as Map<String, Object?>;
      expect(firstRule[SarifRule.keyId], equals('valid-yaml-metadata'));
      expect(
        firstRule[SarifRule.keyShortDescription],
        equals({SarifMessage.keyText: 'Check if YAML metadata is valid.'}),
      );
      expect(firstRule[SarifRule.keyHelpUri], equals('https://github.com/google/skills_lint.dart'));
      expect(
        firstRule[SarifRule.keyDefaultConfiguration],
        equals({SarifReportingConfiguration.keyLevel: 'error'}),
      );

      final results = run[SarifRun.keyResults]! as List<Object?>;
      expect(results.length, equals(1));
      final firstResult = results.first! as Map<String, Object?>;
      expect(firstResult[SarifResult.keyRuleId], equals('valid-yaml-metadata'));
      expect(firstResult[SarifResult.keyLevel], equals('error'));
      expect(
        firstResult[SarifResult.keyMessage],
        equals({SarifMessage.keyText: 'Missing YAML frontmatter'}),
      );
      expect(firstResult[SarifResult.keyRuleIndex], equals(0));
      final locations = firstResult[SarifResult.keyLocations]! as List<Object?>;
      final firstLocation = locations.first! as Map<String, Object?>;
      final physicalLocation =
          firstLocation[SarifLocation.keyPhysicalLocation]! as Map<String, Object?>;
      final artifactLocation =
          physicalLocation[SarifPhysicalLocation.keyArtifactLocation]! as Map<String, Object?>;
      expect(artifactLocation[SarifArtifactLocation.keyUri], equals('skills/my-skill/SKILL.md'));
      expect(artifactLocation.containsKey(SarifArtifactLocation.keyUriBaseId), isFalse);
      final region = physicalLocation[SarifPhysicalLocation.keyRegion]! as Map<String, Object?>;
      expect(region[SourceRegion.keyStartLine], equals(1));
      expect(region[SourceRegion.keyStartColumn], equals(1));
      expect(region[SourceRegion.keyEndLine], equals(2));
      expect(region[SourceRegion.keyEndColumn], equals(5));
    });

    test('SarifRun serializes invocations and results before tool metadata', () {
      const run = SarifRun(
        tool: SarifTool(driver: SarifDriver()),
        invocations: [SarifInvocation(executionSuccessful: false)],
        originalUriBaseIds: {'%SRCROOT%': <String, Object?>{}},
      );

      final decoded = jsonDecode(jsonEncode(run.toJson())) as Map<String, Object?>;
      expect(decoded.keys.toList(), [
        SarifRun.keyInvocations,
        SarifRun.keyResults,
        SarifRun.keyOriginalUriBaseIds,
        SarifRun.keyTool,
      ]);
    });

    test('SarifDriver serializes optional fields and omits null or empty fields', () {
      const full = SarifDriver(
        name: 'custom_linter',
        version: '1.2.3',
        informationUri: 'https://example.com/docs',
        rules: [
          SarifRule(
            id: 'rule-1',
            shortDescription: SarifMessage(text: 'Rule summary'),
          ),
        ],
      );
      expect(
        full.toJson(),
        equals({
          'name': 'custom_linter',
          'version': '1.2.3',
          'informationUri': 'https://example.com/docs',
          'rules': [
            {
              'id': 'rule-1',
              'shortDescription': {'text': 'Rule summary'},
            },
          ],
        }),
      );

      const minimal = SarifDriver(name: 'custom_linter', informationUri: null);
      expect(minimal.toJson(), equals({'name': 'custom_linter'}));
    });

    test('SarifRule serializes optional fields and omits null fields', () {
      const full = SarifRule(
        id: 'rule-1',
        shortDescription: SarifMessage(text: 'Short summary'),
        fullDescription: SarifMessage(text: 'Full details', markdown: '**Full** details'),
        help: SarifMessage(text: 'Fix steps', markdown: '`Fix` steps'),
        helpUri: 'https://example.com/rules/rule-1',
        defaultConfiguration: SarifReportingConfiguration(level: 'warning'),
        properties: {
          'tags': ['lint', 'quality'],
          'problem.severity': 'recommendation',
          'precision': 'very-high',
        },
      );
      expect(
        full.toJson(),
        equals({
          'id': 'rule-1',
          'shortDescription': {'text': 'Short summary'},
          'fullDescription': {'text': 'Full details', 'markdown': '**Full** details'},
          'help': {'text': 'Fix steps', 'markdown': '`Fix` steps'},
          'helpUri': 'https://example.com/rules/rule-1',
          'defaultConfiguration': {'level': 'warning'},
          'properties': {
            'tags': ['lint', 'quality'],
            'problem.severity': 'recommendation',
            'precision': 'very-high',
          },
        }),
      );

      const minimal = SarifRule(
        id: 'rule-1',
        shortDescription: SarifMessage(text: 'Short summary'),
      );
      expect(
        minimal.toJson(),
        equals({
          'id': 'rule-1',
          'shortDescription': {'text': 'Short summary'},
        }),
      );
    });

    test('SarifMessage serializes optional markdown and omits null markdown', () {
      const full = SarifMessage(text: 'Plain message', markdown: '**Bold** message');
      expect(full.toJson(), equals({'text': 'Plain message', 'markdown': '**Bold** message'}));

      const minimal = SarifMessage(text: 'Plain message');
      expect(minimal.toJson(), equals({'text': 'Plain message'}));
    });

    test('SarifResult serializes optional fields and omits null or empty fields', () {
      const full = SarifResult(
        ruleId: 'rule-1',
        level: 'warning',
        message: SarifMessage(text: 'Found issue', markdown: '`Found` issue'),
        ruleIndex: 2,
        locations: [
          SarifLocation(
            physicalLocation: SarifPhysicalLocation(
              artifactLocation: SarifArtifactLocation(
                uri: 'skills/a/SKILL.md',
                uriBaseId: '%SRCROOT%',
              ),
            ),
          ),
        ],
      );
      expect(
        full.toJson(),
        equals({
          'ruleId': 'rule-1',
          'level': 'warning',
          'message': {'text': 'Found issue', 'markdown': '`Found` issue'},
          'ruleIndex': 2,
          'locations': [
            {
              'physicalLocation': {
                'artifactLocation': {'uri': 'skills/a/SKILL.md', 'uriBaseId': '%SRCROOT%'},
              },
            },
          ],
        }),
      );

      const minimal = SarifResult(
        ruleId: 'rule-1',
        level: 'error',
        message: SarifMessage(text: 'Found issue'),
      );
      expect(
        minimal.toJson(),
        equals({
          'ruleId': 'rule-1',
          'level': 'error',
          'message': {'text': 'Found issue'},
        }),
      );
    });

    test('SarifSerializer builds empty results for clean run', () {
      final SarifLog sarif = SarifSerializer.toSarifLog(
        [],
        checkTypes: RuleRegistry.allChecks,
        rootDirectory: Directory.current.path,
      );
      expect(sarif.runs.length, equals(1));
      expect(sarif.runs.first.results, isEmpty);
      expect(sarif.runs.first.tool.driver.rules, isNotEmpty);
      expect(sarif.runs.first.tool.driver.rules.any((r) => r.id == 'path-does-not-exist'), isTrue);
    });

    test('SarifSerializer uses explicit line and column coordinates from error object', () {
      final skillDir = Directory('/tmp/mock_skill');
      final context = SkillContext(directory: skillDir, rawContent: 'Line 1\nLine 2');

      final result = ValidationResult(
        context: context,
        validationErrors: [
          ValidationError(
            ruleId: 'check-trailing-whitespace',
            file: 'SKILL.md',
            message: 'Line 12 has 1 trailing space(s).',
            severity: AnalysisSeverity.warning,
            region: const SourceRegion(startLine: 12),
          ),
          ValidationError(
            ruleId: 'description-too-long',
            file: 'SKILL.md',
            message: 'Description exceeds 500 characters',
            severity: AnalysisSeverity.error,
            region: const SourceRegion(startLine: 5, startColumn: 10),
          ),
          ValidationError(
            ruleId: 'path-does-not-exist',
            file: 'SKILL.md',
            message: 'File not found',
            severity: AnalysisSeverity.error,
          ),
        ],
      );

      final SarifLog sarif = SarifSerializer.toSarifLog(
        [result],
        checkTypes: RuleRegistry.allChecks,
        rootDirectory: Directory.current.path,
      );
      expect(sarif.runs.first.results.length, equals(3));

      final SarifResult first = sarif.runs.first.results[0];
      expect(first.ruleId, equals('check-trailing-whitespace'));
      expect(first.level, equals('warning'));
      expect(first.locations.first.physicalLocation.region?.startLine, equals(12));

      final SarifResult second = sarif.runs.first.results[1];
      expect(second.ruleId, equals('description-too-long'));
      expect(second.level, equals('error'));
      expect(second.locations.first.physicalLocation.region?.startLine, equals(5));
      expect(second.locations.first.physicalLocation.region?.startColumn, equals(10));

      final SarifResult third = sarif.runs.first.results[2];
      expect(third.ruleId, equals('path-does-not-exist'));
      expect(third.locations.first.physicalLocation.region?.startLine, equals(1));
    });

    test('SarifSerializer omits ignored and disabled errors from results', () {
      final result = ValidationResult(
        validationErrors: [
          ValidationError(
            ruleId: 'check-trailing-whitespace',
            file: 'SKILL.md',
            message: 'Line 2 has trailing spaces',
            severity: AnalysisSeverity.warning,
            isIgnored: true,
          ),
          ValidationError(
            ruleId: 'disabled-rule',
            file: 'SKILL.md',
            message: 'Disabled rule error',
            severity: AnalysisSeverity.disabled,
          ),
          ValidationError(
            ruleId: 'invalid-skill-name',
            file: 'SKILL.md',
            message: 'Invalid skill name',
            severity: AnalysisSeverity.error,
          ),
        ],
      );

      final SarifLog sarif = SarifSerializer.toSarifLog(
        [result],
        checkTypes: RuleRegistry.allChecks,
        rootDirectory: Directory.current.path,
      );
      expect(sarif.runs.first.results.length, equals(1));
      expect(sarif.runs.first.results.first.ruleId, equals('invalid-skill-name'));
    });

    test(
      'SarifSerializer resolves URIs relative to rootDirectory with %SRCROOT% and handles external paths without uriBaseId',
      () {
        final String rootDir = p.normalize(p.absolute('/workspace/project'));
        final insideContext = SkillContext(
          directory: Directory(p.join(rootDir, 'skills', 'test-skill')),
          rawContent: 'test',
        );

        final insideResult = ValidationResult(
          context: insideContext,
          validationErrors: [
            ValidationError(
              ruleId: 'valid-yaml-metadata',
              file: 'SKILL.md',
              message: 'Error in skill',
              severity: AnalysisSeverity.error,
            ),
          ],
        );

        final externalResult = ValidationResult(
          validationErrors: [
            ValidationError(
              ruleId: 'path-does-not-exist',
              file: p.normalize(p.absolute('/tmp/external-location/SKILL.md')),
              message: 'External file error',
              severity: AnalysisSeverity.error,
            ),
          ],
        );

        final rootDirResult = ValidationResult(
          validationErrors: [
            ValidationError(
              ruleId: 'path-does-not-exist',
              file: rootDir,
              message: 'Root directory error',
              severity: AnalysisSeverity.error,
            ),
          ],
        );

        final SarifLog sarif = SarifSerializer.toSarifLog(
          [insideResult, externalResult, rootDirResult],
          checkTypes: RuleRegistry.allChecks,
          rootDirectory: rootDir,
        );

        expect(sarif.runs.first.results.length, equals(3));

        // 1. Inside file -> relative URI + %SRCROOT% uriBaseId
        final SarifResult res1 = sarif.runs.first.results[0];
        final SarifArtifactLocation loc1 = res1.locations.first.physicalLocation.artifactLocation;
        expect(loc1.uri, equals('skills/test-skill/SKILL.md'));
        expect(loc1.uriBaseId, equals('%SRCROOT%'));

        // 2. External file -> absolute URI + null uriBaseId (OASIS SARIF §3.4.4)
        final SarifResult res2 = sarif.runs.first.results[1];
        final SarifArtifactLocation loc2 = res2.locations.first.physicalLocation.artifactLocation;
        expect(loc2.uri, startsWith('file://'));
        expect(loc2.uri, contains('external-location/SKILL.md'));
        expect(loc2.uriBaseId, isNull);

        // 3. Root directory itself -> relative URI + %SRCROOT% uriBaseId
        final SarifResult res3 = sarif.runs.first.results[2];
        final SarifArtifactLocation loc3 = res3.locations.first.physicalLocation.artifactLocation;
        expect(loc3.uri, anyOf('.', './'));
        expect(loc3.uriBaseId, equals('%SRCROOT%'));
      },
    );

    test('SarifSerializer includes custom rules in driver rules list with tags', () {
      final customRule = _MockCustomRule();
      final SarifLog sarif = SarifSerializer.toSarifLog(
        [],
        checkTypes: RuleRegistry.allChecks,
        rootDirectory: Directory.current.path,
        customRules: [customRule],
      );

      final SarifDriver driver = sarif.runs.first.tool.driver;
      expect(driver.rules.any((r) => r.id == 'custom-test-rule'), isTrue);

      final SarifRule defaultRule = driver.rules.firstWhere((r) => r.id == 'path-does-not-exist');
      expect(defaultRule.properties, isNotNull);
      expect(defaultRule.properties![SarifRule.keyTags], equals(['lint', 'quality']));
      expect(defaultRule.properties![SarifRule.keyProblemSeverity], equals('recommendation'));
      expect(defaultRule.properties![SarifRule.keyPrecision], equals('very-high'));

      final SarifRule customSarifRule = driver.rules.firstWhere((r) => r.id == 'custom-test-rule');
      expect(customSarifRule.properties, isNotNull);
      expect(
        customSarifRule.properties![SarifRule.keyTags],
        equals(['lint', 'quality', 'custom-rule']),
      );
    });

    group('configuration notifications', () {
      final String rootDir = p.normalize(p.absolute('/workspace/project'));

      Map<String, Object?> invocationFor(List<ConfigNotification> notifications) {
        final SarifLog sarif = SarifSerializer.toSarifLog(
          [],
          checkTypes: RuleRegistry.allChecks,
          rootDirectory: rootDir,
          configNotifications: notifications,
        );
        return sarifInvocation(jsonEncode(sarif.toJson()));
      }

      test('a run without notifications succeeded and lists none', () {
        final Map<String, Object?> invocation = invocationFor([]);

        expect(invocation[SarifInvocation.keyExecutionSuccessful], isTrue);
        expect(invocation.containsKey(SarifInvocation.keyToolConfigurationNotifications), isFalse);
      });

      test('an error notification means the run failed', () {
        final Map<String, Object?> invocation = invocationFor([
          ConfigNotification(
            severity: AnalysisSeverity.error,
            message: 'unknown key "rulez".',
            file: p.join(rootDir, 'skills_lint.yaml'),
            region: const SourceRegion(startLine: 2, startColumn: 3),
          ),
        ]);

        expect(invocation[SarifInvocation.keyExecutionSuccessful], isFalse);
        expect(invocation[SarifInvocation.keyToolConfigurationNotifications], [
          {
            SarifNotification.keyLevel: 'error',
            SarifNotification.keyMessage: {SarifMessage.keyText: 'unknown key "rulez".'},
            SarifNotification.keyLocations: [
              {
                SarifLocation.keyPhysicalLocation: {
                  SarifPhysicalLocation.keyArtifactLocation: {
                    SarifArtifactLocation.keyUri: 'skills_lint.yaml',
                    SarifArtifactLocation.keyUriBaseId: '%SRCROOT%',
                  },
                  SarifPhysicalLocation.keyRegion: {
                    SourceRegion.keyStartLine: 2,
                    SourceRegion.keyStartColumn: 3,
                  },
                },
              },
            ],
          },
        ]);
      });

      test('whole-document configuration problem omits startColumn', () {
        final Map<String, Object?> invocation = invocationFor([
          ConfigNotification(
            severity: AnalysisSeverity.error,
            message: 'invalid YAML',
            file: p.join(rootDir, 'skills_lint.yaml'),
            region: SourceRegion.wholeFile,
          ),
        ]);

        expect(invocation[SarifInvocation.keyExecutionSuccessful], isFalse);
        expect(invocation[SarifInvocation.keyToolConfigurationNotifications], [
          {
            SarifNotification.keyLevel: 'error',
            SarifNotification.keyMessage: {SarifMessage.keyText: 'invalid YAML'},
            SarifNotification.keyLocations: [
              {
                SarifLocation.keyPhysicalLocation: {
                  SarifPhysicalLocation.keyArtifactLocation: {
                    SarifArtifactLocation.keyUri: 'skills_lint.yaml',
                    SarifArtifactLocation.keyUriBaseId: '%SRCROOT%',
                  },
                  SarifPhysicalLocation.keyRegion: {SourceRegion.keyStartLine: 1},
                },
              },
            ],
          },
        ]);
      });

      test('warning notifications leave the run successful', () {
        final Map<String, Object?> invocation = invocationFor([
          ConfigNotification(
            severity: AnalysisSeverity.warning,
            message: 'is not valid JSON.',
            file: p.join(rootDir, 'skills_lint_ignore.json'),
          ),
        ]);

        expect(invocation[SarifInvocation.keyExecutionSuccessful], isTrue);
        expect(invocation[SarifInvocation.keyToolConfigurationNotifications], [
          {
            SarifNotification.keyLevel: 'warning',
            SarifNotification.keyMessage: {SarifMessage.keyText: 'is not valid JSON.'},
            SarifNotification.keyLocations: [
              {
                SarifLocation.keyPhysicalLocation: {
                  SarifPhysicalLocation.keyArtifactLocation: {
                    SarifArtifactLocation.keyUri: 'skills_lint_ignore.json',
                    SarifArtifactLocation.keyUriBaseId: '%SRCROOT%',
                  },
                },
              },
            ],
          },
        ]);
      });

      test('a file outside the root gets an absolute URI', () {
        final String outside = p.normalize(p.absolute('/elsewhere/lint.yaml'));

        final Map<String, Object?> invocation = invocationFor([
          ConfigNotification(severity: AnalysisSeverity.error, message: 'bad', file: outside),
        ]);

        expect(invocation[SarifInvocation.keyToolConfigurationNotifications], [
          {
            SarifNotification.keyLevel: 'error',
            SarifNotification.keyMessage: {SarifMessage.keyText: 'bad'},
            SarifNotification.keyLocations: [
              {
                SarifLocation.keyPhysicalLocation: {
                  SarifPhysicalLocation.keyArtifactLocation: {
                    SarifArtifactLocation.keyUri: p.toUri(outside).toString(),
                  },
                },
              },
            ],
          },
        ]);
      });

      test('a problem from no file has no location', () {
        final Map<String, Object?> invocation = invocationFor([
          const ConfigNotification(severity: AnalysisSeverity.warning, message: 'unknown rule'),
        ]);

        expect(invocation[SarifInvocation.keyToolConfigurationNotifications], [
          {
            SarifNotification.keyLevel: 'warning',
            SarifNotification.keyMessage: {SarifMessage.keyText: 'unknown rule'},
          },
        ]);
      });
    });

    group('symlinked paths', () {
      late Directory sandbox;
      late Directory realRepo;
      late String linkedRepo;
      late Directory outsideDir;

      setUp(() async {
        sandbox = Directory(
          (await Directory.systemTemp.createTemp('sarif_symlink_test.')).resolveSymbolicLinksSync(),
        );
        addTearDown(() => sandbox.delete(recursive: true));
        realRepo = Directory(p.join(sandbox.path, 'real-repo'))..createSync();
        outsideDir = Directory(p.join(sandbox.path, 'outside'))..createSync();
        linkedRepo = p.join(sandbox.path, 'linked-repo');
        Link(linkedRepo).createSync(realRepo.path);
      });

      ValidationResult skillErrorResult(String skillDirPath) => ValidationResult(
        context: SkillContext(directory: Directory(skillDirPath), rawContent: 'No frontmatter'),
        validationErrors: [
          ValidationError(
            ruleId: 'valid-yaml-metadata',
            file: 'SKILL.md',
            message: 'Missing YAML metadata',
            severity: AnalysisSeverity.error,
          ),
        ],
      );

      test(
        'relativizes skill, missing file, and config paths reached through a symlinked root',
        () {
          final realSkill = Directory(p.join(realRepo.path, 'skills', 'my-skill'))
            ..createSync(recursive: true);
          File(p.join(realSkill.path, 'SKILL.md')).writeAsStringSync('No frontmatter');
          final configFile = File(p.join(realRepo.path, 'skills_lint.yaml'))..createSync();

          final String linkedSkillPath = p.join(linkedRepo, 'skills', 'my-skill');
          final String linkedMissingSkillPath = p.join(linkedRepo, 'skills', 'missing-skill');
          final String linkedConfigPath = p.join(linkedRepo, 'skills_lint.yaml');
          final String linkedMissingConfigPath = p.join(linkedRepo, 'missing.yaml');

          final SarifLog fromRealRoot = SarifSerializer.toSarifLog(
            [
              skillErrorResult(linkedSkillPath),
              ValidationResult(
                validationErrors: [
                  ValidationError(
                    ruleId: 'path-does-not-exist',
                    file: linkedMissingSkillPath,
                    message: 'Missing skill',
                    severity: AnalysisSeverity.error,
                  ),
                ],
              ),
            ],
            checkTypes: RuleRegistry.allChecks,
            rootDirectory: realRepo.path,
            configNotifications: [
              ConfigNotification(
                severity: AnalysisSeverity.error,
                message: 'bad config',
                file: linkedConfigPath,
              ),
              ConfigNotification(
                severity: AnalysisSeverity.error,
                message: 'Configuration file not found',
                file: linkedMissingConfigPath,
              ),
            ],
          );

          final SarifRun run = fromRealRoot.runs.single;
          final srcRoot = run.originalUriBaseIds!['%SRCROOT%']! as Map<String, Object?>;
          expect(
            srcRoot[SarifArtifactLocation.keyUri],
            equals(Uri.directory(realRepo.path).toString()),
          );

          final SarifArtifactLocation skillLoc =
              run.results[0].locations.single.physicalLocation.artifactLocation;
          expect(skillLoc.uri, equals('skills/my-skill/SKILL.md'));
          expect(skillLoc.uriBaseId, equals('%SRCROOT%'));

          final SarifArtifactLocation missingSkillLoc =
              run.results[1].locations.single.physicalLocation.artifactLocation;
          expect(missingSkillLoc.uri, equals('skills/missing-skill'));
          expect(missingSkillLoc.uriBaseId, equals('%SRCROOT%'));

          final List<SarifNotification> notifications =
              run.invocations.single.toolConfigurationNotifications;
          final SarifArtifactLocation configLoc =
              notifications[0].locations.single.physicalLocation.artifactLocation;
          expect(configLoc.uri, equals('skills_lint.yaml'));
          expect(configLoc.uriBaseId, equals('%SRCROOT%'));

          final SarifArtifactLocation missingConfigLoc =
              notifications[1].locations.single.physicalLocation.artifactLocation;
          expect(missingConfigLoc.uri, equals('missing.yaml'));
          expect(missingConfigLoc.uriBaseId, equals('%SRCROOT%'));

          // Symmetric direction: real paths against a symlinked rootDirectory.
          final SarifLog fromLinkedRoot = SarifSerializer.toSarifLog(
            [skillErrorResult(realSkill.path)],
            checkTypes: RuleRegistry.allChecks,
            rootDirectory: linkedRepo,
            configNotifications: [
              ConfigNotification(
                severity: AnalysisSeverity.error,
                message: 'bad config',
                file: configFile.path,
              ),
            ],
          );

          final SarifRun linkedRun = fromLinkedRoot.runs.single;
          final linkedSrcRoot = linkedRun.originalUriBaseIds!['%SRCROOT%']! as Map<String, Object?>;
          expect(
            linkedSrcRoot[SarifArtifactLocation.keyUri],
            equals(Uri.directory(realRepo.path).toString()),
          );
          final SarifArtifactLocation realSkillLoc =
              linkedRun.results.single.locations.single.physicalLocation.artifactLocation;
          expect(realSkillLoc.uri, equals('skills/my-skill/SKILL.md'));
          expect(realSkillLoc.uriBaseId, equals('%SRCROOT%'));

          final SarifArtifactLocation realConfigLoc = linkedRun
              .invocations
              .single
              .toolConfigurationNotifications
              .single
              .locations
              .single
              .physicalLocation
              .artifactLocation;
          expect(realConfigLoc.uri, equals('skills_lint.yaml'));
          expect(realConfigLoc.uriBaseId, equals('%SRCROOT%'));
        },
      );

      test('resolves an in-repository symlink to the target path under %SRCROOT%', () {
        final realSkill = Directory(p.join(realRepo.path, 'packages', 'pkg', 'skills', 'my-skill'))
          ..createSync(recursive: true);
        File(p.join(realSkill.path, 'SKILL.md')).writeAsStringSync('No frontmatter');
        final agentSkills = Directory(p.join(realRepo.path, '.agents', 'skills'))
          ..createSync(recursive: true);
        final String linkPath = p.join(agentSkills.path, 'my-skill');
        Link(linkPath).createSync(realSkill.path);

        final SarifLog sarif = SarifSerializer.toSarifLog(
          [
            skillErrorResult(linkPath),
            skillErrorResult(p.join(linkedRepo, '.agents', 'skills', 'my-skill')),
          ],
          checkTypes: RuleRegistry.allChecks,
          rootDirectory: realRepo.path,
        );

        for (final SarifResult result in sarif.runs.single.results) {
          final SarifArtifactLocation loc =
              result.locations.single.physicalLocation.artifactLocation;
          expect(loc.uri, equals('packages/pkg/skills/my-skill/SKILL.md'));
          expect(loc.uriBaseId, equals('%SRCROOT%'));
        }
      });

      test(
        'emits an external file URI without uriBaseId for a symlink pointing outside the root',
        () {
          final externalSkill = Directory(p.join(outsideDir.path, 'ext-skill'))..createSync();
          final externalSkillFile = File(p.join(externalSkill.path, 'SKILL.md'))
            ..writeAsStringSync('No frontmatter');
          final skillsDir = Directory(p.join(realRepo.path, 'skills'))..createSync();
          final String linkPath = p.join(skillsDir.path, 'ext-skill');
          Link(linkPath).createSync(externalSkill.path);

          final SarifLog sarif = SarifSerializer.toSarifLog(
            [
              skillErrorResult(linkPath),
              skillErrorResult(p.join(linkedRepo, 'skills', 'ext-skill')),
            ],
            checkTypes: RuleRegistry.allChecks,
            rootDirectory: realRepo.path,
          );

          final expectedUri = p.toUri(externalSkillFile.path).toString();
          for (final SarifResult result in sarif.runs.single.results) {
            final SarifArtifactLocation loc =
                result.locations.single.physicalLocation.artifactLocation;
            expect(loc.uri, equals(expectedUri));
            expect(loc.uriBaseId, isNull);
          }
        },
      );

      test('falls back to the normalized path on a symlink loop without throwing', () {
        final skillsDir = Directory(p.join(realRepo.path, 'skills'))..createSync();
        final String loopPath = p.join(skillsDir.path, 'loop');
        Link(loopPath).createSync('loop');

        final SarifLog sarif = SarifSerializer.toSarifLog(
          [
            ValidationResult(
              validationErrors: [
                ValidationError(
                  ruleId: 'skill-file-inaccessible',
                  file: p.join(loopPath, 'SKILL.md'),
                  message: 'Too many levels of symbolic links',
                  severity: AnalysisSeverity.error,
                ),
              ],
            ),
            ValidationResult(
              validationErrors: [
                ValidationError(
                  ruleId: 'skill-file-inaccessible',
                  file: p.join(linkedRepo, 'skills', 'loop', 'SKILL.md'),
                  message: 'Too many levels of symbolic links',
                  severity: AnalysisSeverity.error,
                ),
              ],
            ),
          ],
          checkTypes: RuleRegistry.allChecks,
          rootDirectory: realRepo.path,
        );

        final SarifArtifactLocation realLoopLoc =
            sarif.runs.single.results[0].locations.single.physicalLocation.artifactLocation;
        expect(realLoopLoc.uri, equals('skills/loop/SKILL.md'));
        expect(realLoopLoc.uriBaseId, equals('%SRCROOT%'));

        final SarifArtifactLocation linkedLoopLoc =
            sarif.runs.single.results[1].locations.single.physicalLocation.artifactLocation;
        expect(
          linkedLoopLoc.uri,
          equals(p.toUri(p.join(linkedRepo, 'skills', 'loop', 'SKILL.md')).toString()),
        );
        expect(linkedLoopLoc.uriBaseId, isNull);
      });
    });

    group('SarifReporter stderr summary', () {
      /// A clean, a broken, a warned, a missing-target and an unreadable skill.
      List<ValidationResult> mixedResults() {
        final cleanContext = SkillContext(
          directory: Directory(p.join('tmp', 'clean-skill')),
          rawContent: 'valid',
        );
        final brokenContext = SkillContext(
          directory: Directory(p.join('tmp', 'broken-skill')),
          rawContent: 'invalid',
        );
        final warnedContext = SkillContext(
          directory: Directory(p.join('tmp', 'warned-skill')),
          rawContent: 'warned',
        );

        return [
          ValidationResult(context: cleanContext),
          ValidationResult(
            context: brokenContext,
            validationErrors: [
              ValidationError(
                ruleId: 'valid-yaml-metadata',
                file: 'SKILL.md',
                message: 'Missing YAML frontmatter',
                severity: AnalysisSeverity.error,
              ),
            ],
          ),
          ValidationResult(
            context: warnedContext,
            validationErrors: [
              ValidationError(
                ruleId: 'check-trailing-whitespace',
                file: 'SKILL.md',
                message: 'Line 2 has 1 trailing space(s).',
                severity: AnalysisSeverity.warning,
              ),
            ],
          ),
          // Missing-target results (context == null, ruleId == path-does-not-exist)
          // are reported when discovered, so onSessionComplete skips them on err.
          ValidationResult(
            validationErrors: [
              ValidationError(
                ruleId: Validator.pathDoesNotExist,
                file: p.join('tmp', 'missing-dir'),
                message: 'Specified root directory does not exist',
                severity: AnalysisSeverity.error,
              ),
            ],
          ),
          // Unreadable SKILL.md results also have context == null, and must still
          // appear in the stderr summary under their parent skill directory name.
          ValidationResult(
            validationErrors: [
              ValidationError(
                ruleId: Validator.skillFileInaccessible,
                file: p.join('tmp', 'unreadable-skill', 'SKILL.md'),
                message: 'Failed to read SKILL.md: Permission denied',
                severity: AnalysisSeverity.error,
              ),
            ],
          ),
        ];
      }

      test('writes clean SARIF to out and only failing or warned skills to err', () {
        final List<ValidationResult> results = mixedResults();
        final out = StringBuffer();
        final err = StringBuffer();
        SarifReporter(out: out, err: err).onSessionComplete(results);

        expect(_sarifResults(out.toString()), hasLength(4));
        final errText = err.toString();
        expect(errText, isNot(contains('clean-skill')));
        expect(errText, isNot(contains('missing-dir')));
        expect(errText, contains('--- Validating skill: broken-skill ---'));
        expect(errText, contains('Missing YAML frontmatter'));
        expect(errText, contains('--- Validating skill: warned-skill ---'));
        expect(errText, contains('Line 2 has 1 trailing space(s).'));
        expect(errText, contains('--- Validating skill: unreadable-skill ---'));
        expect(errText, contains('Failed to read SKILL.md: Permission denied'));
      });

      test('leaves out skill headers and warnings with quiet and printWarnings false', () {
        final List<ValidationResult> results = mixedResults();
        final quietOut = StringBuffer();
        final quietErr = StringBuffer();
        SarifReporter(
          out: quietOut,
          err: quietErr,
          quiet: true,
          printWarnings: false,
        ).onSessionComplete(results);

        expect(_sarifResults(quietOut.toString()), hasLength(4));
        final quietErrText = quietErr.toString();
        expect(quietErrText, isNot(contains('--- Validating skill:')));
        expect(quietErrText, isNot(contains('warned-skill')));
        expect(quietErrText, contains('Missing YAML frontmatter'));
        expect(quietErrText, contains('Failed to read SKILL.md: Permission denied'));
      });
    });

    test('SarifReporter routes directory and discovery errors to err without touching out', () {
      final out = StringBuffer();
      final err = StringBuffer();
      SarifReporter(out: out, err: err)
        ..onNoSkillsFound('No skills found.')
        ..onIndividualSkillHint('Use --skill instead of -d.')
        ..onDirectoryError(p.join('tmp', 'root'), 'Failed to list children');

      expect(out.toString(), isEmpty);
      expect(
        err.toString(),
        allOf(
          contains('No skills found.'),
          contains('Use --skill instead of -d.'),
          contains('Directory error:'),
          contains('Failed to list children'),
        ),
      );
    });

    // ValidationSession also records each of these errors as a
    // path-does-not-exist result, which JsonReporter writes to stdout in
    // onSessionComplete. These callbacks would only print a second,
    // human-readable copy.
    test('JsonReporter does not print a second copy of directory and discovery errors', () {
      final out = StringBuffer();
      final err = StringBuffer();
      JsonReporter(out: out, err: err)
        ..onNoSkillsFound('No skills found.')
        ..onIndividualSkillHint('Use --skill instead of -d.')
        ..onDirectoryError(p.join('tmp', 'root'), 'Failed to list children');

      expect(out.toString(), isEmpty);
      expect(err.toString(), isEmpty);
    });
  });

  group('ValidationSession Format Integration', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('sarif_session_test.');
    });

    tearDown(() async {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('ValidationSession collects results and generates valid SARIF JSON', () async {
      final Directory skillDir = await Directory('${tempDir.path}/test-skill').create();
      await File('${skillDir.path}/SKILL.md').writeAsString('''
---
name: test-skill
description: A valid test skill
---
Body content
''');

      final ValidationSession session = createTestSession(format: OutputFormat.sarif);

      final bool proceed = await session.processIndividualSkill(skillDir.path);
      expect(proceed, isTrue);
      expect(session.anyFailed, isFalse);
      expect(session.results.length, equals(1));

      final String sarifJson = session.toSarifJson();
      final jsonMap = jsonDecode(sarifJson) as Map<String, dynamic>;
      expect(jsonMap['version'], equals('2.1.0'));
      expect(jsonMap['runs'], isA<List<dynamic>>());
      final runs = jsonMap['runs'] as List<dynamic>;
      expect(runs.length, equals(1));
      final run = runs.first as Map<String, dynamic>;
      expect(run['results'], isEmpty);
    });

    test('ValidationSession lists configuration problems as SARIF warnings', () {
      final ValidationSession session = createTestSession(
        config: const Configuration(
          parsingErrors: ['unknown key "rulez".'],
          ruleConfigs: {'not-a-rule': RuleConfigPatch(severity: AnalysisSeverity.error)},
        ),
        resolvedRuleConfigs: const {
          'also-not-a-rule': RuleConfigPatch(severity: AnalysisSeverity.warning),
        },
        format: OutputFormat.sarif,
      );

      final Map<String, Object?> invocation = sarifInvocation(session.toSarifJson());

      expect(invocation[SarifInvocation.keyExecutionSuccessful], isTrue);
      expect(invocation[SarifInvocation.keyToolConfigurationNotifications], [
        {
          SarifNotification.keyLevel: 'warning',
          SarifNotification.keyMessage: {SarifMessage.keyText: 'unknown key "rulez".'},
        },
        {
          SarifNotification.keyLevel: 'warning',
          SarifNotification.keyMessage: {SarifMessage.keyText: contains('not-a-rule')},
        },
        {
          SarifNotification.keyLevel: 'warning',
          SarifNotification.keyMessage: {SarifMessage.keyText: contains('also-not-a-rule')},
        },
      ]);
    });

    test('ValidationSession generates raw JSON array for --format=json', () async {
      final Directory skillDir = await Directory('${tempDir.path}/invalid-skill').create();
      await File('${skillDir.path}/SKILL.md').writeAsString('No frontmatter at all');

      final ValidationSession session = createTestSession(format: OutputFormat.json);

      await session.processIndividualSkill(skillDir.path);
      expect(session.anyFailed, isTrue);

      final String jsonOutput = session.toJsonOutput();
      final jsonList = jsonDecode(jsonOutput) as List<dynamic>;
      expect(jsonList.length, equals(1));

      final firstSkill = jsonList.first as Map<String, dynamic>;
      expect(firstSkill['skillName'], equals('invalid-skill'));
      expect(firstSkill['isValid'], isFalse);
      expect(firstSkill['errors'], isNotEmpty);
      expect(firstSkill['validationErrors'], isNotEmpty);
    });

    test('OutputFormat.fromString parses formats and throws on invalid values', () {
      expect(OutputFormat.fromString('text'), equals(OutputFormat.text));
      expect(OutputFormat.fromString('TEXT'), equals(OutputFormat.text));
      expect(OutputFormat.fromString('json'), equals(OutputFormat.json));
      expect(OutputFormat.fromString('Json'), equals(OutputFormat.json));
      expect(OutputFormat.fromString('sarif'), equals(OutputFormat.sarif));
      expect(OutputFormat.fromString('SARIF'), equals(OutputFormat.sarif));
      expect(
        () => OutputFormat.fromString('xml'),
        throwsA(
          isA<ArgumentError>()
              .having((e) => e.invalidValue, 'invalidValue', 'xml')
              .having((e) => e.name, 'name', 'value')
              .having(
                (e) => e.message,
                'message',
                'Unsupported output format "xml". Expected one of: text, json, sarif.',
              ),
        ),
      );
    });

    test('hasInvalidFixFormatCombination validates fix and format compatibility', () {
      expect(hasInvalidFixFormatCombination(fix: true, format: OutputFormat.text), isFalse);
      expect(hasInvalidFixFormatCombination(fix: false, format: OutputFormat.text), isFalse);
      expect(hasInvalidFixFormatCombination(fix: false, format: OutputFormat.sarif), isFalse);
      expect(hasInvalidFixFormatCombination(fix: false, format: OutputFormat.json), isFalse);
      expect(hasInvalidFixFormatCombination(fix: true, format: OutputFormat.sarif), isTrue);
      expect(hasInvalidFixFormatCombination(fix: true, format: OutputFormat.json), isTrue);
    });

    test(
      'ValidationSession emits SARIF URIs relative to execution root without ../ prefix',
      () async {
        final Directory skillDir = await Directory(
          '${tempDir.path}/skills/invalid-skill',
        ).create(recursive: true);
        await File(
          '${skillDir.path}/SKILL.md',
        ).writeAsString('Invalid YAML content without frontmatter');

        final ValidationSession session = createTestSession(format: OutputFormat.sarif);

        await session.processIndividualSkill(skillDir.path);
        expect(session.anyFailed, isTrue);

        final String sarifJson = session.toSarifJson();
        final jsonMap = jsonDecode(sarifJson) as Map<String, dynamic>;
        final runs = jsonMap['runs'] as List<dynamic>;
        final run = runs.first as Map<String, dynamic>;
        final results = run['results'] as List<dynamic>;
        expect(results, isNotEmpty);

        for (final result in results) {
          final resultMap = result as Map<String, dynamic>;
          final locations = resultMap['locations'] as List<dynamic>;
          for (final loc in locations) {
            final locMap = loc as Map<String, dynamic>;
            final phys = locMap['physicalLocation'] as Map<String, dynamic>;
            final artifactLoc = phys['artifactLocation'] as Map<String, dynamic>;
            final uri = artifactLoc['uri'] as String;
            expect(
              uri.startsWith('../'),
              isFalse,
              reason: 'SARIF URI "$uri" should not escape execution root',
            );
          }
        }
      },
    );

    test('ValidationSession uses explicit rootDirectory for %SRCROOT% in SARIF output', () async {
      final String rootPath = tempDir.resolveSymbolicLinksSync();
      final Directory skillDir = await Directory(
        p.join(rootPath, 'skills', 'invalid-skill'),
      ).create(recursive: true);
      await File(
        p.join(skillDir.path, 'SKILL.md'),
      ).writeAsString('Invalid YAML content without frontmatter');

      final ValidationSession session = createTestSession(format: OutputFormat.sarif);

      await session.processIndividualSkill(skillDir.path);
      final String sarifJson = session.toSarifJson(rootDirectory: rootPath);
      final jsonMap = jsonDecode(sarifJson) as Map<String, Object?>;
      final run = (jsonMap['runs']! as List<Object?>).first! as Map<String, Object?>;
      final baseIds = run['originalUriBaseIds']! as Map<String, Object?>;
      final srcRoot = baseIds['%SRCROOT%']! as Map<String, Object?>;
      expect(srcRoot['uri'], equals(Uri.directory(rootPath).toString()));
      final srcRootDescription = srcRoot['description']! as Map<String, Object?>;
      expect(srcRootDescription['text'], equals('The root directory for all project files.'));

      final firstResult = (run['results']! as List<Object?>).first! as Map<String, Object?>;
      final firstLoc = (firstResult['locations']! as List<Object?>).first! as Map<String, Object?>;
      final phys = firstLoc['physicalLocation']! as Map<String, Object?>;
      final artifactLoc = phys['artifactLocation']! as Map<String, Object?>;
      expect(artifactLoc['uri'], equals('skills/invalid-skill/SKILL.md'));
      expect(artifactLoc['uriBaseId'], equals('%SRCROOT%'));
    });
  });

  group('ValidationError and ValidationResult JSON methods', () {
    test('ValidationError toJson and fromJson round-trip', () {
      final error = ValidationError(
        ruleId: 'valid-yaml-metadata',
        file: 'SKILL.md',
        message: 'Invalid metadata',
        severity: AnalysisSeverity.error,
        region: const SourceRegion(startLine: 10, startColumn: 4, endLine: 12, endColumn: 8),
      );

      final Map<String, Object?> json = error.toJson();
      expect(json['ruleId'], equals('valid-yaml-metadata'));
      expect(json['file'], equals('SKILL.md'));
      expect(json['message'], equals('Invalid metadata'));
      expect(json['severity'], equals('error'));
      expect(json['isIgnored'], isFalse);
      expect(json['region'], isA<Map<String, Object?>>());
      final regionJson = json['region']! as Map<String, Object?>;
      expect(regionJson['startLine'], equals(10));
      expect(regionJson['startColumn'], equals(4));
      expect(regionJson['endLine'], equals(12));
      expect(regionJson['endColumn'], equals(8));

      final deserialized = ValidationError.fromJson(json);
      expect(deserialized.ruleId, equals(error.ruleId));
      expect(deserialized.file, equals(error.file));
      expect(deserialized.message, equals(error.message));
      expect(deserialized.severity, equals(error.severity));
      expect(deserialized.isIgnored, equals(error.isIgnored));
      expect(deserialized.region?.startLine, equals(error.region?.startLine));
      expect(deserialized.region?.startColumn, equals(error.region?.startColumn));
      expect(deserialized.region?.endLine, equals(error.region?.endLine));
      expect(deserialized.region?.endColumn, equals(error.region?.endColumn));
    });

    test('ValidationResult toJson and fromJson round-trip', () {
      final result = ValidationResult(
        validationErrors: [
          ValidationError(
            ruleId: 'check-trailing-whitespace',
            file: 'SKILL.md',
            message: 'Trailing whitespace',
            severity: AnalysisSeverity.warning,
          ),
        ],
        warnings: ['Manual warning note'],
      );

      final Map<String, dynamic> json = result.toJson();
      expect(json['isValid'], isTrue);
      expect(json['warnings'], contains('Manual warning note'));
      expect(json['validationErrors'], isA<List<dynamic>>());

      final deserialized = ValidationResult.fromJson(json);
      expect(deserialized.isValid, isTrue);
      expect(deserialized.warnings, contains('Manual warning note'));
      expect(deserialized.validationErrors.length, equals(1));
      expect(deserialized.validationErrors.first.ruleId, equals('check-trailing-whitespace'));
    });

    test('SourceRegion positive round-trip', () {
      const full = SourceRegion(startLine: 1, startColumn: 2, endLine: 3, endColumn: 4);
      expectJsonRoundTrip<SourceRegion>(
        instance: full,
        toJson: (r) => r.toJson(),
        fromJson: SourceRegion.fromJson,
      );

      const SourceRegion minimal = SourceRegion.wholeFile;
      expectJsonRoundTrip<SourceRegion>(
        instance: minimal,
        toJson: (r) => r.toJson(),
        fromJson: SourceRegion.fromJson,
      );
    });

    test('SourceRegion negative handling on malformed JSON', () {
      expect(() => SourceRegion.fromJson(const {'startLine': 'one'}), throwsA(isA<TypeError>()));
    });
  });
}

class _MockCustomRule extends SkillRule {
  @override
  String get name => 'custom-test-rule';

  @override
  AnalysisSeverity get severity => AnalysisSeverity.warning;

  @override
  Future<List<ValidationError>> validate(SkillContext context) async => [];
}

/// The results of the single run in the SARIF document [sarifJson].
List<Object?> _sarifResults(String sarifJson) {
  final jsonMap = jsonDecode(sarifJson) as Map<String, Object?>;
  final run = (jsonMap[SarifLog.keyRuns]! as List<Object?>).single! as Map<String, Object?>;
  return run[SarifRun.keyResults]! as List<Object?>;
}
