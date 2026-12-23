import 'package:l10n_plus_generator/src/diagnostic.dart';
import 'package:l10n_plus/l10n_plus.dart' show L10nLocale;
import 'package:l10n_plus_generator/l10n_plus_generator.dart'
    show GenerationResult;
import 'package:test/test.dart';

import 'support/fixture.dart';

/// `ignore_diagnostics` turns off warnings a project has decided about.
///
/// At three thousand keys and ten locales, one plural written without a `few`
/// branch is two thousand identical warnings. A report that long is not read,
/// so the warnings that matter are lost with the ones that do not.
String _config(String? ignore) =>
    '''
input_directory: translations
output_directory: lib/generated
base_locale: en
fallback_locale: en
flutter:
  enabled: false
${ignore ?? ''}
''';

/// A Russian plural that declares only `other`, which warns four times over:
/// `one`, `few` and `many` are all missing.
const Map<String, String> _incomplete = {
  'en.json': '{"n": "{count, plural, other{# items}}"}',
  'ru.json': '{"n": "{count, plural, other{# штук}}"}',
};

void main() {
  group('configuration', () {
    test('accepts a list of warning codes', () {
      final result = runGenerator(
        _incomplete,
        configYaml: _config(
          'ignore_diagnostics: [missing_plural_category, '
          'unused_plural_category]',
        ),
      );
      expect(codesOf(result), isEmpty);
    });

    test('an unknown code is reported rather than accepted', () {
      final result = runGenerator(
        _incomplete,
        configYaml: _config('ignore_diagnostics: [missing_plural_categories]'),
      );

      final diagnostic = result.diagnostics.firstWhere(
        (d) => d.code == 'invalid_config',
      );
      expect(diagnostic.severity, Severity.warning);
      expect(diagnostic.message, contains('Unknown diagnostic code'));
      expect(diagnostic.details, contains('missing_plural_category'));
      // The entry silenced nothing, so the warnings are still there.
      expect(codesOf(result), contains('missing_plural_category'));
    });

    test('an error code cannot be silenced', () {
      final result = runGenerator({
        'en.json': '{"a": "A"}',
        'ru.json': '{"a": "А", "b": "Б"}',
      }, configYaml: _config('ignore_diagnostics: [extra_key, invalid_json]'));

      final diagnostic = result.diagnostics.firstWhere(
        (d) => d.code == 'invalid_config' && d.message.contains('invalid_json'),
      );
      expect(diagnostic.severity, Severity.warning);
      expect(diagnostic.message, contains('is an error and cannot be ignored'));
      // `extra_key` is accepted by the config — it is a warning under
      // `extra_keys: warn` — but it is an error here, so it still shows.
      expect(errorsOf(result), contains('extra_key'));
    });

    test('a scalar instead of a list is reported', () {
      final result = runGenerator(
        _incomplete,
        configYaml: _config('ignore_diagnostics: missing_plural_category'),
      );

      final diagnostic = result.diagnostics.firstWhere(
        (d) => d.code == 'invalid_config',
      );
      expect(diagnostic.message, contains('must be a list'));
      expect(codesOf(result), contains('missing_plural_category'));
    });

    test('a non string entry is reported and the rest still apply', () {
      final result = runGenerator(
        _incomplete,
        configYaml: _config('ignore_diagnostics: [7, missing_plural_category]'),
      );

      expect(
        result.diagnostics.where((d) => d.code == 'invalid_config'),
        hasLength(1),
      );
      expect(codesOf(result), isNot(contains('missing_plural_category')));
    });
  });

  group('filtering', () {
    test('the warnings are gone, and are counted', () {
      final noisy = runGenerator(_incomplete, configYaml: _config(null));
      expect(codesOf(noisy), contains('missing_plural_category'));
      expect(noisy.ignoredCount, 0);

      final quiet = runGenerator(
        _incomplete,
        configYaml: _config('ignore_diagnostics: [missing_plural_category]'),
      );
      expect(codesOf(quiet), isEmpty);
      // Counted rather than merely dropped: the CLI says how much of the
      // report a project is choosing not to see.
      expect(quiet.ignoredCount, greaterThan(0));
    });

    test('ignoring one code leaves the others alone', () {
      final result = runGenerator({
        'en.json': '{"n": "{count, plural, one{# item} other{# items}}"}',
        'ru.json': '{"n": "{count, plural, other{# штук}}"}',
        'ja.json': '{"n": "{count, plural, one{#} other{#}}"}',
      }, configYaml: _config('ignore_diagnostics: [unused_plural_category]'));

      expect(codesOf(result), contains('missing_plural_category'));
      expect(codesOf(result), isNot(contains('unused_plural_category')));
    });

    test('generation still succeeds and writes the same file', () {
      final noisy = runGenerator(_incomplete, configYaml: _config(null));
      final quiet = runGenerator(
        _incomplete,
        configYaml: _config('ignore_diagnostics: [missing_plural_category]'),
      );
      // Silencing a warning changes the report, never the output.
      expect(quiet.files.single.contents, noisy.files.single.contents);
    });
  });

  group('for named keys', () {
    // A Russian plural whose `few` and `many` read exactly as `other` — "по
    // {n} карточкам" — is a decision for that message, and silencing the code
    // for the whole project would hide it where it is still a mistake.
    const project = {
      'en.json':
          '{"cards": {"by": "{n, plural, one{by # card} other{by # cards}}", '
          '"left": "{n, plural, one{# card left} other{# cards left}}"}}',
      'ru.json':
          '{"cards": {"by": "{n, plural, one{по # карточке} other{по # карточкам}}", '
          '"left": "{n, plural, one{осталась # карточка} other{осталось # карточек}}"}}',
      'uk.json':
          '{"cards": {"by": "{n, plural, one{по # картці} other{по # карткам}}", '
          '"left": "{n, plural, one{# картка} other{# карток}}"}}',
    };

    List<String> missingFor(GenerationResult result, String key) => [
      for (final d in result.diagnostics)
        if (d.code == 'missing_plural_category' && d.translationKey == key)
          d.locale!.toLanguageTag(),
    ];

    test('silences the named key in every locale, and nothing else', () {
      final result = runGenerator(
        project,
        configYaml: _config('''
ignore_diagnostics:
  - code: missing_plural_category
    keys: [cards.by]'''),
      );
      expect(missingFor(result, 'cards.by'), isEmpty);
      expect(missingFor(result, 'cards.left'), unorderedEquals(['ru', 'uk']));
      expect(result.ignoredCount, 2);
    });

    test('narrows to the named locales', () {
      final result = runGenerator(
        project,
        configYaml: _config('''
ignore_diagnostics:
  - code: missing_plural_category
    keys: [cards.by]
    locales: [ru]'''),
      );
      // A Ukrainian plural written the same way later is still reported.
      expect(missingFor(result, 'cards.by'), ['uk']);
    });

    test('a language covers its regional files', () {
      final result = runGenerator(
        {'en.json': project['en.json']!, 'ru_RU.json': project['ru.json']!},
        configYaml: _config('''
ignore_diagnostics:
  - code: missing_plural_category
    keys: [cards.by]
    locales: [ru]'''),
      );
      expect(missingFor(result, 'cards.by'), isEmpty);
    });

    test('reports locales on a warning that names none', () {
      // `missing_key` is not reported per locale, so "locales" could never
      // match, and the entry would silence nothing while reading as if it did.
      final result = runGenerator(
        {'en.json': '{"a": "A", "b": "B"}', 'ru.json': '{"a": "А"}'},
        configYaml: _config(
          '''
ignore_diagnostics:
  - code: missing_key
    keys: [b]
    locales: [ru]''',
        ).replaceFirst('flutter:', 'fill_missing_from_base: true\nflutter:'),
      );
      expect(codesOf(result), contains('missing_key'));
      final report = result.diagnostics.singleWhere(
        (d) => d.code == 'unused_ignore',
      );
      expect(report.message, contains('not reported per locale'));
    });

    test('mixes with codes ignored everywhere', () {
      final result = runGenerator(
        project,
        configYaml: _config('''
ignore_diagnostics:
  - unused_plural_category
  - code: missing_plural_category
    keys: [cards.by, cards.left]'''),
      );
      expect(codesOf(result), isEmpty);
    });

    test('reports a key no message has, with the nearest one', () {
      final result = runGenerator(
        project,
        configYaml: _config('''
ignore_diagnostics:
  - code: missing_plural_category
    keys: [cards.bye]'''),
      );
      final report = result.diagnostics.singleWhere(
        (d) => d.code == 'unused_ignore',
      );
      expect(report.severity, Severity.warning);
      expect(report.message, contains('"cards.bye"'));
      expect(report.details, contains('"cards.by"'));
      expect(report.span, isNotNull);
    });

    test('does not report a key that exists but has nothing to silence', () {
      // The plural may have been completed since; the entry is then merely
      // unnecessary, and reporting it would fight the next translator who
      // writes the branches out again.
      final result = runGenerator(
        project,
        configYaml: _config('''
ignore_diagnostics:
  - code: format_style_mismatch
    keys: [cards.by]'''),
      );
      expect(codesOf(result), isNot(contains('unused_ignore')));
    });

    test('never drops an error', () {
      final collector = DiagnosticCollector()
        ..ignore(
          const [],
          forKeys: [
            KeyedIgnore('missing_key', keys: {'a'}),
          ],
        )
        ..add(
          const Diagnostic.error(
            code: 'missing_key',
            message: 'e',
            translationKey: 'a',
          ),
        );
      expect(collector.diagnostics, hasLength(1));
    });

    test('a warning naming no locale is not matched by a locale list', () {
      final collector = DiagnosticCollector()
        ..ignore(
          const [],
          forKeys: [
            KeyedIgnore(
              'missing_key',
              keys: {'a'},
              locales: {L10nLocale.parse('ru')},
            ),
          ],
        )
        ..add(
          const Diagnostic.warning(
            code: 'missing_key',
            message: 'w',
            translationKey: 'a',
          ),
        );
      expect(collector.diagnostics, hasLength(1));
    });

    group('refuses a malformed entry, and applies nothing of it', () {
      for (final (name, entry) in [
        ('no keys', '  - code: missing_plural_category'),
        ('empty keys', '  - code: missing_plural_category\n    keys: []'),
        ('no code', '  - keys: [cards.by]'),
        ('an error code', '  - code: argument_collision\n    keys: [cards.by]'),
        ('an unknown code', '  - code: nope\n    keys: [cards.by]'),
        (
          'an unknown field',
          '  - code: missing_plural_category\n    keys: [cards.by]\n    key: x',
        ),
        (
          'a bad locale',
          '  - code: missing_plural_category\n    keys: [cards.by]\n    locales: ["!!"]',
        ),
      ]) {
        test(name, () {
          final result = runGenerator(
            project,
            configYaml: _config('ignore_diagnostics:\n$entry'),
          );
          expect(codesOf(result), contains('invalid_config'));
          expect(missingFor(result, 'cards.by'), unorderedEquals(['ru', 'uk']));
        });
      }
    });
  });

  group('the collector itself', () {
    test('never drops an error, whatever the list says', () {
      // `missing_key` is a warning under `fill_missing_from_base` and an error
      // without it, so the same code arrives at both severities.
      final collector = DiagnosticCollector(ignoredCodes: {'missing_key'})
        ..add(const Diagnostic.warning(code: 'missing_key', message: 'w'))
        ..add(const Diagnostic.error(code: 'missing_key', message: 'e'));

      expect(collector.diagnostics, hasLength(1));
      expect(collector.diagnostics.single.severity, Severity.error);
      expect(collector.ignoredCount, 1);
    });
  });

  group('the code registry', () {
    test('lists every code the generator can report', () {
      // A code missing from the registry is a code no project can configure,
      // and `ignore_diagnostics` would call it a typo. The check is textual
      // because some codes are chosen by an expression rather than written as
      // a literal at the call site.
      final missing = <String>[];
      for (final code in _codesInSource()) {
        if (!DiagnosticCodes.all.contains(code)) missing.add(code);
      }
      expect(
        missing,
        isEmpty,
        reason:
            'Add these to DiagnosticCodes:\n'
            '${missing.join('\n')}',
      );
    });

    test('a code reported as a warning can be turned off', () {
      final reported = <String>{};
      final warning = RegExp(
        r'Diagnostic\.warning\(\s*code:(.*?)message:',
        dotAll: true,
      );
      for (final file in libSources()) {
        for (final match in warning.allMatches(file)) {
          reported.addAll(
            RegExp(
              "'([a-z][a-z_]*)'",
            ).allMatches(match.group(1)!).map((code) => code.group(1)!),
          );
        }
      }
      expect(reported, contains('stale_translation'));
      expect(reported.intersection(DiagnosticCodes.alwaysErrors), isEmpty);
    });

    test('no code is both always an error and suppressible', () {
      expect(
        DiagnosticCodes.alwaysErrors.intersection(DiagnosticCodes.suppressible),
        isEmpty,
      );
    });
  });
}

/// Every diagnostic code literal in the generator's own sources.
///
/// Read from `code:` to the `message:` that always follows it, rather than
/// with one expression: a couple of sites choose the code with a conditional,
/// and matching conditionals anywhere would pick up unrelated strings.
Set<String> _codesInSource() {
  final codes = <String>{};
  final literal = RegExp(r"'([a-z][a-z_]*)'");
  for (final file in libSources()) {
    for (final match in 'code:'.allMatches(file)) {
      final stop = file.indexOf('message:', match.end);
      if (stop == -1) continue;
      for (final code in literal.allMatches(file.substring(match.end, stop))) {
        codes.add(code.group(1)!);
      }
    }
  }
  return codes;
}
