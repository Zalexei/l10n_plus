@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:l10n_plus/l10n_plus.dart';
import 'package:l10n_plus_generator/l10n_plus_generator.dart';
import 'package:l10n_plus_generator/src/diagnostic.dart';
import 'package:l10n_plus_generator/src/interchange/po.dart';
import 'package:l10n_plus_generator/src/interchange/xliff.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/interchange_fixture.dart';

/// Text that breaks a careless encoder of one of the two formats.
const Map<String, String> awkward = {
  'quotes': 'Say "hi" to \'them\'',
  'backslash': r'C:\new\table \" end\',
  'lines': 'First\nSecond\n\nFourth',
  'trailingBreak': 'One line\n',
  'onlyBreak': '\n',
  'carriage': 'One\r\nTwo\rThree',
  'tab': 'a\tb',
  'markup': '<b>Terms</b> & <link>rules</link> &amp; ]]> done',
  'spaces': '  two before,  two inside, two after  ',
  'hebrew': 'שלום, \u2068{name}\u2069!',
  'emoji': '👩‍👩‍👧 e\u0301',
  'hash': '# not a comment',
  'icu':
      '{count, plural, =0{none} one{# day} other{{sex, select, '
      'male{his # days} other{their # days}}}}',
};

({InterchangeBundle? bundle, List<Diagnostic> diagnostics}) read(
  InterchangeFormat format,
  Map<String, String> files, {
  Set<String> known = const {},
}) {
  final diagnostics = DiagnosticCollector();
  final list = [
    for (final MapEntry(key: name, value: content) in files.entries)
      (uri: Uri.parse('memory:/$name'), content: content),
  ];
  final bundle = format == InterchangeFormat.po
      ? InterchangeBundle.readPo(
          files: list,
          diagnostics: diagnostics,
          knownLocales: known,
        )
      : InterchangeBundle.readXliff(
          files: list,
          diagnostics: diagnostics,
          knownLocales: known,
          baseLocale: L10nLocale.parse('en'),
        );
  return (bundle: bundle, diagnostics: diagnostics.diagnostics);
}

ImportResult plan(
  Project project,
  InterchangeBundle bundle,
  DiagnosticCollector diagnostics,
) => TranslationImporter.plan(
  catalog: project.catalog,
  bundle: bundle,
  diagnostics: diagnostics,
);

String po(String entries, {String language = 'ru'}) =>
    'msgid ""\nmsgstr ""\n"Language: $language\\n"\n\n$entries';

String xliff(
  String units, {
  String source = 'en',
  String target = 'ru',
  String version = '1.2',
}) =>
    '<?xml version="1.0"?>\n<xliff version="$version" '
    'xmlns="urn:oasis:names:tc:xliff:document:1.2">\n'
    '<file original="x" datatype="plaintext" source-language="$source" '
    'target-language="$target"><body>\n$units\n</body></file></xliff>\n';

void main() {
  const bilingual = [InterchangeFormat.po, InterchangeFormat.xliff];

  Project small() => makeProject(
    translations: {
      'en.json': '{"a": "A", "b": "B", "c": "C"}',
      'ru.json': '{"a": "А", "b": "Б"}',
    },
    configYaml: interchangeConfigYaml,
  );

  for (final format in bilingual) {
    group('${format.name}, both ways', () {
      test('awkward text survives, as source and as translation', () {
        final project = makeProject(
          translations: {
            'en.json': jsonEncode(awkward),
            'ru.json': jsonEncode(awkward),
          },
          configYaml: interchangeConfigYaml,
        );
        final exported = TranslationExporter.export(
          catalog: project.catalog,
          format: format,
        );
        final outcome = read(format, {
          for (final file in exported.files) file.name: file.contents,
        });
        expect(outcome.diagnostics, isEmpty);
        expect({
          for (final entry in outcome.bundle!.entries) entry.key: entry.text,
        }, awkward);
        expect({
          for (final entry in outcome.bundle!.entries)
            entry.key: entry.sourceText,
        }, awkward);
      });

      test('a checkout with CRLF line endings reads the same', () {
        final project = makeProject(
          translations: {
            'en.json': '{"a": "One\\nTwo", "b": "B"}',
            'ru.json': '{"a": "Раз\\nДва", "b": "Б"}',
          },
          configYaml: interchangeConfigYaml,
        );
        final file = TranslationExporter.export(
          catalog: project.catalog,
          format: format,
        ).files.single;
        final outcome = read(format, {
          file.name: file.contents.replaceAll('\n', '\r\n'),
        });
        expect(outcome.bundle!.entries.map((entry) => entry.text), [
          'Раз\nДва',
          'Б',
        ]);
      });

      test('writes a file per translation and none for the base locale', () {
        final result = TranslationExporter.export(
          catalog: small().catalog,
          format: format,
        );
        expect(result.files.map((file) => file.name), [
          'ru.${format.extensions.first}',
        ]);
        expect(
          result.coverage.firstWhere((l) => l.localeTag == 'ru').untranslated,
          1,
        );
      });

      test('exporting twice gives the same bytes', () {
        final project = small();
        String once() => TranslationExporter.export(
          catalog: project.catalog,
          format: format,
        ).files.single.contents;
        expect(once(), once());
      });

      test('the description and the placeholders go along as notes', () {
        final project = copyFixture('arb');
        final contents = TranslationExporter.export(
          catalog: project.catalog,
          format: format,
        ).files.first.contents;
        expect(contents, contains('Title of the login screen'));
      });
    });

    group('${format.name}, where the locale comes from', () {
      String fileFor(String tag) => format == InterchangeFormat.po
          ? po('msgctxt "a"\nmsgid "A"\nmsgstr "x"\n', language: tag)
          : xliff(
              '<trans-unit id="a"><source>A</source>'
              '<target>x</target></trans-unit>',
              target: tag,
            );

      List<String> tagsOf(String name, String tag, Set<String> known) =>
          read(format, {name: fileFor(tag)}, known: known).bundle!.localeTags;

      test('the file says so, whatever it is called', () {
        expect(tagsOf('download.x', 'pt-BR', {'pt_BR'}), ['pt_BR']);
      });

      test('a service that adds a country still means the project\'s own', () {
        expect(tagsOf('ru.x', 'ru_RU', {'ru'}), ['ru']);
        expect(tagsOf('ru.x', 'ru_RU', {'ru', 'ru_RU'}), ['ru_RU']);
      });

      test('the name decides when the file is silent', () {
        expect(tagsOf('de.x', '', {'de'}), ['de']);
      });

      test('neither is an error', () {
        final outcome = read(format, {'a file.x': fileFor('')});
        expect(outcome.bundle, isNull);
        expect(outcome.diagnostics.single.code, 'invalid_interchange');
      });
    });
  }

  group('po', () {
    test('looks like a PO file', () {
      final project = makeProject(
        translations: {
          'en.json': '{"home": {"title": "Home", "text": "One\\nTwo"}}',
          'ru.json': '{"home": {"title": "Главная"}}',
        },
        configYaml: interchangeConfigYaml,
      );
      expect(
        TranslationExporter.export(
          catalog: project.catalog,
          format: InterchangeFormat.po,
        ).files.single.contents,
        '''
msgid ""
msgstr ""
"Language: ru\\n"
"MIME-Version: 1.0\\n"
"Content-Type: text/plain; charset=UTF-8\\n"
"Content-Transfer-Encoding: 8bit\\n"
"X-Generator: l10n_plus\\n"

#, icu-message-format
msgctxt "home.title"
msgid "Home"
msgstr "Главная"

#, icu-message-format
msgctxt "home.text"
msgid ""
"One\\n"
"Two"
msgstr ""
''',
      );
    });

    test('is accepted by msgfmt', () {
      final ProcessResult found;
      try {
        found = Process.runSync('msgfmt', ['--version']);
      } on ProcessException {
        markTestSkipped('gettext is not installed');
        return;
      }
      expect(found.exitCode, 0);
      final project = makeProject(
        translations: {
          'en.json': jsonEncode(awkward),
          'ru.json': jsonEncode(awkward),
        },
        configYaml: interchangeConfigYaml,
      );
      final file = File(p.join(project.root, 'ru.po'))
        ..writeAsStringSync(
          TranslationExporter.export(
            catalog: project.catalog,
            format: InterchangeFormat.po,
          ).files.single.contents,
        );
      final result = Process.runSync('msgfmt', [
        '--check',
        '-o',
        p.join(project.root, 'ru.mo'),
        file.path,
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
    });

    test('strings split over lines, comments and obsolete entries', () {
      final outcome = read(InterchangeFormat.po, {
        'ru.po': po('''
# a translator's own remark
#. for the translator
#: lib/main.dart:12
#| msgid "Old"
#, icu-message-format
msgctxt "a"
msgid "A long "
"text"
msgstr ""
"Длинный "
"текст"
#, fuzzy
#~ msgctxt "gone"
#~ msgid "Gone"
#~ msgstr "Ушло"

msgctxt "b"
msgid "B"
msgstr "Б"
'''),
      });
      expect(outcome.diagnostics, isEmpty);
      expect(
        outcome.bundle!.entries.map((e) => (e.key, e.text, e.unfinished)),
        // The flag above an obsolete entry is that entry's.
        [('a', 'Длинный текст', null), ('b', 'Б', null)],
      );
      expect(outcome.bundle!.entries.first.sourceText, 'A long text');
    });

    test('without msgctxt the key is msgid, as in a monolingual file', () {
      final outcome = read(InterchangeFormat.po, {
        'ru.po': po('msgid "home.title"\nmsgstr "Главная"\n'),
      });
      final entry = outcome.bundle!.entries.single;
      expect(entry.key, 'home.title');
      expect(entry.sourceText, isNull);
    });

    test('gettext plural forms are reported and skipped', () {
      final outcome = read(InterchangeFormat.po, {
        'ru.po': po('''
msgctxt "days"
msgid "# day"
msgid_plural "# days"
msgstr[0] "# день"
msgstr[1] "# дня"

msgctxt "b"
msgid "B"
msgstr "Б"
'''),
      });
      expect(outcome.diagnostics.single.code, 'unsupported_interchange_entry');
      expect(outcome.diagnostics.single.span!.start.line, 4);
      expect(outcome.bundle!.entries.map((e) => e.key), ['b']);
    });

    final broken = {
      'an unterminated string': 'msgctxt "a\nmsgid "A"\nmsgstr "x"\n',
      'an unknown escape': 'msgctxt "a"\nmsgid "A"\nmsgstr "\\q"\n',
      'text after a string': 'msgctxt "a"\nmsgid "A" B\nmsgstr "x"\n',
      'something else entirely': '{"a": "A"}\n',
      'no msgstr': 'msgctxt "a"\nmsgid "A"\n',
      'a string on its own': '"A"\n',
    };
    broken.forEach((what, content) {
      test('$what is an error with a place', () {
        final outcome = read(InterchangeFormat.po, {'ru.po': content});
        expect(outcome.bundle, isNull);
        expect(outcome.diagnostics.single.code, 'invalid_interchange');
        expect(outcome.diagnostics.single.span, isNotNull);
      });
    });

    test('an empty file is an error', () {
      final outcome = read(InterchangeFormat.po, {'ru.po': ''});
      expect(outcome.bundle, isNull);
      expect(outcome.diagnostics.single.code, 'invalid_interchange');
    });
  });

  group('xliff', () {
    test('looks like an XLIFF 1.2 file', () {
      final project = makeProject(
        translations: {
          'en.json': '{"home": {"title": "Home & <b>away</b>", "b": "B"}}',
          'pt_BR.json': '{"home": {"title": "Casa"}}',
        },
        configYaml: interchangeConfigYaml,
      );
      expect(
        TranslationExporter.export(
          catalog: project.catalog,
          format: InterchangeFormat.xliff,
        ).files.single.contents,
        '''
<?xml version="1.0" encoding="UTF-8"?>
<xliff version="1.2" xmlns="urn:oasis:names:tc:xliff:document:1.2">
  <file original="l10n_plus" datatype="plaintext" source-language="en" target-language="pt-BR">
    <body>
      <trans-unit id="home.title" resname="home.title" xml:space="preserve">
        <source>Home &amp; &lt;b&gt;away&lt;/b&gt;</source>
        <target state="translated">Casa</target>
      </trans-unit>
      <trans-unit id="home.b" resname="home.b" xml:space="preserve">
        <source>B</source>
      </trans-unit>
    </body>
  </file>
</xliff>
''',
      );
    });

    test('resname is the key when id is only a number', () {
      final outcome = read(InterchangeFormat.xliff, {
        'ru.xlf': xliff(
          '<trans-unit id="17" resname="home.title">'
          '<source>Home</source><target>Главная</target></trans-unit>',
        ),
      });
      expect(outcome.bundle!.entries.single.key, 'home.title');
    });

    test('a suggestion, a segment mark and CDATA', () {
      final outcome = read(InterchangeFormat.xliff, {
        'ru.xlf': xliff(
          '<trans-unit id="a"><source>A</source>'
          '<target><mrk mtype="seg" mid="1">Да</mrk> '
          '<![CDATA[<b>&</b>]]></target>'
          '<alt-trans><source>Q</source><target>Нет</target></alt-trans>'
          '</trans-unit>',
        ),
      });
      expect(outcome.bundle!.entries.single.text, 'Да <b>&</b>');
      expect(outcome.bundle!.entries.single.sourceText, 'A');
    });

    test('an element in place of a placeholder is reported and skipped', () {
      final outcome = read(InterchangeFormat.xliff, {
        'ru.xlf': xliff(
          '<trans-unit id="a"><source>Hi {name}</source>'
          '<target>Привет, <x id="1"/></target></trans-unit>\n'
          '<trans-unit id="b"><source>B</source>'
          '<target>Б</target></trans-unit>',
        ),
      });
      expect(outcome.diagnostics.single.code, 'unsupported_interchange_entry');
      expect(outcome.bundle!.entries.map((e) => e.key), ['b']);
    });

    test(
      'a file translated from another language says nothing of the base',
      () {
        const unit =
            '<trans-unit id="a"><source>A</source>'
            '<target>x</target></trans-unit>';
        String? sourceTextFrom(String language) => read(
          InterchangeFormat.xliff,
          {'ru.xlf': xliff(unit, source: language)},
        ).bundle!.entries.single.sourceText;
        expect(sourceTextFrom('de'), isNull);
        expect(sourceTextFrom('en-US'), 'A');
      },
    );

    test('version 2 is refused by name', () {
      final outcome = read(InterchangeFormat.xliff, {
        'ru.xlf': xliff('', version: '2.0'),
      });
      expect(outcome.bundle, isNull);
      expect(outcome.diagnostics.single.message, contains('XLIFF 2.0'));
    });

    final broken = {
      'an unclosed tag': xliff('<trans-unit id="a"><source>A</source>'),
      'another XML document':
          '<resources><string name="a">A</string>'
          '</resources>',
      'something else entirely': '{"a": "A"}',
      'an empty file': '',
      'no messages': xliff(''),
    };
    broken.forEach((what, content) {
      test('$what is an error', () {
        final outcome = read(InterchangeFormat.xliff, {'ru.xlf': content});
        expect(outcome.bundle, isNull);
        expect(outcome.diagnostics.single.code, 'invalid_interchange');
      });
    });

    test('text XML cannot hold is left out and named', () {
      final project = makeProject(
        translations: {
          'en.json': r'{"a": "A", "b": "B"}',
          'ru.json': r'{"a": "А\u0001", "b": "Б"}',
        },
        configYaml: interchangeConfigYaml,
      );
      final result = TranslationExporter.export(
        catalog: project.catalog,
        format: InterchangeFormat.xliff,
      );
      expect(result.omitted, [(localeTag: 'ru', key: 'a')]);
      expect(
        Xliff.decode(result.files.single.contents).map((unit) => unit.id),
        ['b'],
      );
    });
  });

  group('what import does with it', () {
    test('an unfinished translation is listed and not written', () {
      final files = {
        InterchangeFormat.po: po('''
#, fuzzy, icu-message-format
msgctxt "a"
msgid "A"
msgstr "Угадано"

#, fuzzy
msgctxt "b"
msgid "B"
msgstr "Б"

msgctxt "c"
msgid "C"
msgstr "Ц"
'''),
        InterchangeFormat.xliff: xliff('''
<trans-unit id="a"><source>A</source>
<target state="needs-review-translation">Угадано</target></trans-unit>
<trans-unit id="b"><source>B</source><target state="new">Б</target></trans-unit>
<trans-unit id="c"><source>C</source><target state="final">Ц</target></trans-unit>
'''),
      };
      files.forEach((format, content) {
        final project = small();
        final diagnostics = DiagnosticCollector();
        final result = plan(
          project,
          read(format, {'ru.x': content}).bundle!,
          diagnostics,
        );
        expect(diagnostics.diagnostics, isEmpty);
        // "b" is a guess the project already has: nothing was left out.
        expect(result.unfinished.map((e) => e.key), ['a']);
        expect(result.locales.single.messages.map((m) => m.key), ['c']);
        expect(result.locales.single.unchanged, 1);
        expect(result.writes.single.contents, contains('"a": "А"'));
      });
    });

    test('a translation of an older base text is taken and named', () {
      final files = {
        InterchangeFormat.po: po('msgctxt "a"\nmsgid "Old A"\nmsgstr "Новое"'),
        InterchangeFormat.xliff: xliff(
          '<trans-unit id="a"><source>Old A</source>'
          '<target>Новое</target></trans-unit>',
        ),
      };
      files.forEach((format, content) {
        final diagnostics = DiagnosticCollector();
        final result = plan(
          small(),
          read(format, {'ru.x': content}).bundle!,
          diagnostics,
        );
        final warning = diagnostics.diagnostics.single;
        expect(warning.code, 'stale_translation');
        expect(warning.severity, Severity.warning);
        expect(warning.details, allOf(contains('Old A'), contains('A')));
        expect(result.locales.single.changed, 1);
      });
    });

    test('that warning can be turned off', () {
      final diagnostics = DiagnosticCollector(
        ignoredCodes: {'stale_translation'},
      );
      final result = plan(
        small(),
        read(InterchangeFormat.po, {
          'ru.po': po('msgctxt "a"\nmsgid "Old A"\nmsgstr "Новое"'),
        }).bundle!,
        diagnostics,
      );
      expect(diagnostics.diagnostics, isEmpty);
      expect(DiagnosticCodes.all, contains('stale_translation'));
      expect(result.locales.single.changed, 1);
    });

    test('a second translation of one message does not break the file', () {
      final diagnostics = DiagnosticCollector();
      final result = plan(
        small(),
        read(
          InterchangeFormat.po,
          {
            'ru.po': po('msgctxt "a"\nmsgid "A"\nmsgstr "Первый"'),
            'ru_RU.po': po('msgctxt "a"\nmsgid "A"\nmsgstr "Второй"'),
          },
          known: {'ru'},
        ).bundle!,
        diagnostics,
      );
      expect(diagnostics.diagnostics.single.code, 'duplicate_interchange_key');
      expect(result.writes.single.contents, contains('Первый'));
      expect(result.writes.single.contents, isNot(contains('Второй')));
    });
  });

  group('the CLI', () {
    const timeout = Timeout(Duration(minutes: 2));

    test('a directory goes out and comes back by what is in it', () {
      final project = small();
      final out = runCli(project.root, ['export', '--format=po']);
      expect(out.exitCode, 0, reason: '${out.stderr}');
      final file = File(p.join(project.root, 'l10n_plus_export', 'ru.po'));
      file.writeAsStringSync(
        file.readAsStringSync().replaceFirst(
          'msgid "C"\nmsgstr ""',
          'msgid "C"\nmsgstr "Ц"',
        ),
      );

      final dry = runCli(project.root, ['import', '--from=l10n_plus_export']);
      expect(dry.exitCode, 0, reason: '${dry.stderr}');
      expect('${dry.stdout}', contains('ru: 1 added, 0 changed, 2 unchanged.'));
      expect(
        project.translations['translations/ru.json'],
        isNot(contains('Ц')),
      );

      // A second format next to the first leaves the choice to the user.
      File(
        p.join(project.root, 'l10n_plus_export', 'ru.xlf'),
      ).writeAsStringSync(xliff(''));
      final mixed = runCli(project.root, ['import', '--from=l10n_plus_export']);
      expect(mixed.exitCode, 64);
      expect('${mixed.stderr}', contains('Pass --format'));

      final written = runCli(project.root, [
        'import',
        '--from=l10n_plus_export',
        '--format=po',
        '--write',
      ]);
      expect(written.exitCode, 0, reason: '${written.stderr}');
      expect(
        project.translations['translations/ru.json'],
        contains('"c": "Ц"'),
      );
    }, timeout: timeout);

    test('a single .xlf is recognised, and says what is unfinished', () {
      final project = small();
      project.write(
        'back.xlf',
        xliff(
          '<trans-unit id="c"><source>C</source>'
          '<target state="needs-translation">C</target></trans-unit>',
        ),
      );
      final result = runCli(project.root, ['import', '--from=back.xlf']);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect('${result.stdout}', contains('ru  c  (needs-translation)'));
      expect('${result.stdout}', contains('every finished message'));
    }, timeout: timeout);

    test('a file that is not UTF-8 is an error, not a crash', () {
      final project = small();
      File(p.join(project.root, 'ru.po')).writeAsBytesSync([
        ...'msgid "a"\nmsgstr "'.codeUnits,
        0xCF,
        0xF0,
        ...'"\n'.codeUnits,
      ]);
      final result = runCli(project.root, ['import', '--from=ru.po']);
      expect(result.exitCode, 1);
      expect('${result.stderr}${result.stdout}', contains('Save it in UTF-8'));
    }, timeout: timeout);

    test('only a base locale leaves nothing to export', () {
      final project = makeProject(
        translations: {'en.json': '{"a": "A"}'},
        configYaml: interchangeConfigYaml,
      );
      final result = runCli(project.root, ['export', '--format=xliff']);
      expect(result.exitCode, 1);
      expect(
        '${result.stderr}${result.stdout}',
        contains('only its base locale'),
      );
    }, timeout: timeout);
  });

  test('Po keeps an empty context apart from none', () {
    final entries = Po.decode(
      'msgctxt ""\nmsgid ""\nmsgstr "x"\n\nmsgid ""\nmsgstr "Language: ru\\n"',
    );
    expect(entries.map((entry) => entry.isHeader), [false, true]);
  });
}
