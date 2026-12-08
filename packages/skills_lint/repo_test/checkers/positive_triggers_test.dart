// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:test/test.dart';

import '../src/positive_triggers.dart';

void main() {
  group('positive_triggers entry checks', () {
    const skill = 'target-skill';
    const knownSkills = {'target-skill', 'peer-skill', 'other-skill'};

    List<String> errorsFor(Object? entries) {
      return checkPositiveTriggers(entries, skill: skill, knownSkills: knownSkills).errors;
    }

    test('accepts plain string entries', () {
      final PositiveTriggersCheck result = checkPositiveTriggers(
        ['Run the checks'],
        skill: skill,
        knownSkills: knownSkills,
      );

      expect(result.errors, isEmpty);
      expect(result.prompts, {'Run the checks'});
    });

    test('accepts an object entry with known permitted_co_triggers', () {
      final PositiveTriggersCheck result = checkPositiveTriggers(
        [
          'Run the checks',
          {
            keyPrompt: 'Author a rule',
            keyPermittedCoTriggers: ['peer-skill', 'other-skill'],
          },
        ],
        skill: skill,
        knownSkills: knownSkills,
      );

      expect(result.errors, isEmpty);
      expect(result.prompts, {'Run the checks', 'Author a rule'});
    });

    test('rejects an unknown skill in permitted_co_triggers', () {
      expect(
        errorsFor([
          {
            keyPrompt: 'Author a rule',
            keyPermittedCoTriggers: ['missing-skill'],
          },
        ]),
        [contains('unknown skill "missing-skill"')],
      );
    });

    test('rejects the target skill in permitted_co_triggers', () {
      expect(
        errorsFor([
          {
            keyPrompt: 'Author a rule',
            keyPermittedCoTriggers: [skill],
          },
        ]),
        [contains('must not list the target skill')],
      );
    });

    test('rejects duplicate skills in permitted_co_triggers', () {
      expect(
        errorsFor([
          {
            keyPrompt: 'Author a rule',
            keyPermittedCoTriggers: ['peer-skill', 'peer-skill'],
          },
        ]),
        [contains('duplicate skill "peer-skill"')],
      );
    });

    test('rejects an empty permitted_co_triggers list', () {
      expect(
        errorsFor([
          {keyPrompt: 'Author a rule', keyPermittedCoTriggers: <String>[]},
        ]),
        [contains('non-empty list')],
      );
    });

    test('rejects an object entry with missing or unexpected keys', () {
      expect(
        errorsFor([
          {keyPrompt: 'Author a rule', 'distractors': <String>[]},
        ]),
        [contains('must have exactly the keys')],
      );
    });

    test('rejects an object entry whose prompt is blank', () {
      expect(
        errorsFor([
          {
            keyPrompt: '  ',
            keyPermittedCoTriggers: ['peer-skill'],
          },
        ]),
        [contains('cannot be empty or whitespace')],
      );
    });

    test('rejects an object entry with a non-String prompt', () {
      expect(
        errorsFor([
          {
            keyPrompt: 42,
            keyPermittedCoTriggers: ['peer-skill'],
          },
        ]),
        [contains('must be a String')],
      );
    });

    test('rejects an object entry whose permitted_co_triggers is not a List', () {
      expect(
        errorsFor([
          {keyPrompt: 'Author a rule', keyPermittedCoTriggers: 'peer-skill'},
        ]),
        [contains('non-empty list')],
      );
    });

    test('rejects non-String entries inside permitted_co_triggers', () {
      expect(
        errorsFor([
          {
            keyPrompt: 'Author a rule',
            keyPermittedCoTriggers: [42],
          },
        ]),
        [contains('entries must be Strings')],
      );
    });

    test('rejects a duplicate prompt across string and object entries', () {
      expect(
        errorsFor([
          'Author a rule',
          {
            keyPrompt: 'Author a rule',
            keyPermittedCoTriggers: ['peer-skill'],
          },
        ]),
        [contains('Duplicate positive trigger prompt')],
      );
    });

    test('rejects entries that are neither a string nor an object', () {
      expect(errorsFor([42]), [contains('must be a String or an object')]);
    });

    test('rejects an empty or non-list positive_triggers value', () {
      expect(errorsFor(<Object?>[]), [contains('must not be empty')]);
      expect(errorsFor('x'), [contains('must be a List')]);
    });
  });
}
