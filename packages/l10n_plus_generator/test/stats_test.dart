import 'dart:io';

import 'package:l10n_plus_generator/l10n_plus_generator.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// Writes a project to disk. [files] is keyed by path relative to its root.
String _project(
  Map<String, String> files, {
  String config = 'base_locale: en\nflutter: {enabled: true}\n',
}) {
  final root = Directory.systemTemp.createTempSync('l10n_plus_stats');
  addTearDown(() => root.deleteSync(recursive: true));
  for (final MapEntry(:key, :value) in {
    'l10n_plus.yaml': config,
    ...files,
  }.entries) {
    File(p.join(root.path, key))
      ..createSync(recursive: true)
      ..writeAsStringSync(value);
  }
  return root.path;
}

TranslationStats _stats(
  Map<String, String> files, {
  String config = 'base_locale: en\nflutter: {enabled: true}\n',
}) {
  final root = _project(files, config: config);
  final generator = L10nPlusGenerator(
    config: L10nPlusConfig.parse(
      config,
      uri: Uri.file(p.join(root, 'l10n_plus.yaml')),
      diagnostics: DiagnosticCollector(),
    )!,
    projectRoot: root,
  );
  final result = generator.run();
  expect(
    result.hasErrors,
    isFalse,
    reason: result.diagnostics.map((d) => d.format(highlight: false)).join(),
  );
  generator.write(result.files);
  return generator.collectStats(result);
}

String _length(
  String message, {
  String locale = 'en',
  String others = '',
  String config = 'base_locale: en\n',
}) =>
    '${_stats({'translations/en.json': '{"m": "$message"$others}'}, config: config).messageFor('m')!.lengths[locale]}';

const String _translations = '''
{
  "auth": {
    "login": {"title": "Log in", "subtitle": "Hello, {name}"},
    "title": "Account"
  },
  "wallet": {"title": "Wallet", "rows": {"title": "Rows"}},
  "title": "App"
}
''';

/// Lines of [code], as `key:line`, in the order of the keys.
List<String> _places(String code) {
  final stats = _stats({
    'translations/en.json': _translations,
    'lib/a.dart': code,
  });
  return [
    for (final message in stats.messages)
      for (final place in message.places) '${message.key}:${place.line}',
  ];
}

void main() {
  group('length', () {
    test('counts what a reader sees', () {
      expect(_length('Log in'), '6');
      // A family emoji, and a letter with a combining accent.
      expect(_length('👨‍👩‍👧 e\u0301'), '3');
    });

    test('counts inserted values beside the text', () {
      expect(_length('Hi, {name}! {name}'), '6+2');
    });

    test('takes the longest branch, nested ones included', () {
      expect(
        _length(
          'You have {n, plural, =0{nothing} one{# item} other{# items '
          '{g, select, a{x} other{long}}}}',
        ),
        '${'You have  items long'.length}+1',
      );
    });

    test('includes the text of a linked message', () {
      expect(
        _length('Open @:brand.name now', others: ', "brand": {"name": "Acme"}'),
        '${'Open Acme now'.length}',
      );
    });

    test('leaves rich tags out', () {
      final stats = _stats({
        'translations/en.json': '{"m(rich)": "Read <b>the <i>terms</i></b>"}',
      });
      expect('${stats.messageFor('m')!.longest}', '14');
    });

    test('a collection is as long as its longest element', () {
      final stats = _stats({
        'translations/en.json': '{"steps": ["One", "Three", "Two"]}',
        'lib/a.dart': 'f(context) => context.l10n.steps[1];',
      });
      expect(stats.messageFor('steps')!.longest.characters, 5);
      expect('${stats.messageFor('steps')!.places}', '[lib/a.dart:1]');
    });

    test('a locale without the message has no length', () {
      final stats = _stats({
        'translations/en.json': '{"a": "Yes", "b": "No"}',
        'translations/de.json': '{"a": "Ja"}',
      }, config: 'base_locale: en\nfill_missing_from_base: true\n');
      expect(
        stats.messageFor('a')!.lengths.keys,
        unorderedEquals(['en', 'de']),
      );
      expect(stats.messageFor('b')!.lengths.keys, ['en']);
      expect(stats.locales, ['en', 'de']);
    });
  });

  group('lists', () {
    final stats = _stats;
    test('growth is against the base text, the largest first', () {
      final grown = stats({
        'translations/en.json': '{"a": "Skip", "b": "Send", "c": "Settings"}',
        'translations/ru.json':
            '{"a": "Пропустить", "b": "Отправить", "c": "Настройки"}',
      }).grown;
      expect(grown.map((g) => '${g.key} ${g.locale} ${g.ratio}'), [
        'a ru 2.5',
        'b ru 2.25',
      ]);
    });

    test('an empty base text is not divided by', () {
      final result = stats({
        'translations/en.json': r'{"a": "{x}"}',
        'translations/ru.json': r'{"a": "вот {x}"}',
      });
      expect(result.grown, isEmpty);
    });

    test('a linked message is not listed as having no place', () {
      final result = stats({
        'translations/en.json': '{"a": "@:b", "b": "B", "c": "C"}',
        'lib/a.dart': 'f(context) => context.l10n.a;',
      });
      expect(result.unplaced.map((m) => m.key), ['c']);
      expect(result.messageFor('b')!.isLinked, isTrue);
    });
  });

  group('places', () {
    test('through the context, the class and the locale', () {
      expect(
        _places(
          'f(context) {\n'
          '  context.l10n.auth.login.title;\n'
          '  AppLocalizations.of(null).wallet.title;\n'
          '  AppLocalizations.forLocale(AppLocale.en)\n'
          '      .wallet\n'
          '      .rows.title;\n'
          '  AppLocale.en.translations.title;\n'
          '  context.read<Map<int, String>>().l10n.auth.title;\n'
          '}',
        ),
        [
          'title:7',
          'auth.title:8',
          'auth.login.title:2',
          'wallet.title:3',
          'wallet.rows.title:6',
        ],
      );
    });

    test('a method call and null aware access', () {
      expect(
        _places('f(c) => c?.l10n!.auth.login.subtitle(name: c.l10n.title);'),
        ['title:1', 'auth.login.subtitle:1'],
      );
    });

    test('through a variable, and a variable made from it', () {
      expect(
        _places(
          'f(context) {\n'
          '  final t = context.l10n;\n'
          '  final login = t.auth.login;\n'
          '  t.title;\n'
          '  login.title;\n'
          '}',
        ),
        ['title:4', 'auth.login.title:5'],
      );
    });

    test('a variable ends with its block', () {
      expect(
        _places(
          'a(context) {\n'
          '  final t = context.l10n.auth;\n'
          '  t.title;\n'
          '}\n'
          'b(context) {\n'
          '  final t = context.l10n.wallet;\n'
          '  t.title;\n'
          '}\n'
          'c(t) { t.title; }',
        ),
        ['auth.title:3', 'wallet.title:7'],
      );
    });

    test('a name declared as something else is not followed', () {
      expect(
        _places(
          'class A {\n'
          '  final AppLocalizations t;\n'
          '  a() => t.title;\n'
          '  b(Book t) => t.title;\n'
          '  c() { final t = open(); t.title; }\n'
          '  d() { for (final t in books) { t.title; } }\n'
          '  e() => t.wallet.title;\n'
          '}',
        ),
        ['title:3', 'wallet.title:7'],
      );
    });

    test('through a parameter with a generated type', () {
      expect(
        _places(
          r'String a(AppLocalizations l) => l.title;'
          '\n'
          r'String b({required $AuthLogin login}) { return login.title; }'
          '\n'
          r'String c($Wallet? w, int n) async { w?.title; }',
        ),
        ['title:1', 'auth.login.title:2', 'wallet.title:3'],
      );
    });

    test('through a field or a getter declared further down', () {
      expect(
        _places(
          'class A {\n'
          '  a() => t.auth.title;\n'
          '  b() => this.t.title;\n'
          '  c() => w.title;\n'
          '  AppLocalizations get t => load();\n'
          '  get w => context.l10n.wallet;\n'
          '}\n'
          'class B { d() => widget.t.wallet.rows.title; }',
        ),
        ['title:3', 'auth.title:2', 'wallet.title:4', 'wallet.rows.title:8'],
      );
    });

    test('inside a string interpolation, and not in text or comments', () {
      expect(
        _places(
          'f(context) {\n'
          r"  '${context.l10n.title} ${{'a': context.l10n.auth.title}}';"
          '\n'
          "  'context.l10n.wallet.title';\n"
          r"  r'${context.l10n.wallet.title}';"
          '\n'
          '  // context.l10n.wallet.title\n'
          '  /* a /* b */ context.l10n.wallet.title */\n'
          "  '''\n"
          "it's context.l10n.wallet.title''';\n"
          '  context.l10n.wallet.rows.title;\n'
          '}',
        ),
        ['title:2', 'auth.title:2', 'wallet.rows.title:9'],
      );
    });

    test('a similar path on another object is not a place', () {
      expect(
        _places(
          'f(state, context) {\n'
          '  state.wallet.title;\n'
          '  Theme.of(context).title;\n'
          '  final l10n = open();\n'
          '  l10n.title;\n'
          '}',
        ),
        isEmpty,
      );
    });

    test('a file that is not valid Dart does not stop the search', () {
      expect(_places("f() { ) ] 'open\n context.l10n.title; }}} {(["), [
        'title:2',
      ]);
    });

    test('a rich message counts through its wrapper', () {
      final stats = _stats({
        'translations/en.json': '{"terms(rich)": "Read <b>it</b>"}',
        'lib/a.dart': 'f(context) => context.l10n.termsRich(b: null);',
      });
      expect('${stats.messages.single.places}', '[lib/a.dart:1]');
    });
  });

  group('the command', () {
    late String root;
    setUp(() {
      root = _project({
        'translations/en.json': '{"skip": "Skip", "old": "Old, \\"one\\""}',
        'translations/ru.json': '{"skip": "Пропустить", "old": "Старое"}',
        'lib/a.dart': 'f(context) => context.l10n.skip;',
      });
    });
    ProcessResult run(List<String> options) =>
        Process.runSync(Platform.resolvedExecutable, [
          'run',
          'bin/l10n_plus_generator.dart',
          'stats',
          '--config=${p.join(root, 'l10n_plus.yaml')}',
          ...options,
        ]);

    test('prints a summary, and writes nothing', () {
      final result = run([]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      final output = '${result.stdout}';
      expect(output, contains('2 message(s) in 2 locale(s): en, ru.'));
      expect(output, contains('x2.5  en 4, ru 10  skip'));
      expect(output, contains('No place found'));
      expect(Directory(p.join(root, 'lib', 'generated')).existsSync(), isFalse);
    });

    test('--key describes one message', () {
      final result = run(['--key=skip']);
      expect(result.exitCode, 0);
      expect('${result.stdout}', contains('lib/a.dart:1'));

      final typo = run(['--key=skp']);
      expect(typo.exitCode, 64);
      expect('${typo.stderr}', contains('Did you mean "skip"?'));
    });

    test('--out writes the table', () {
      final out = p.join(root, 'reports', 'stats.csv');
      expect(run(['--out=$out']).exitCode, 0);
      expect(File(out).readAsLinesSync(), [
        'key,max,max_locale,en,ru,placeholders,uses,places',
        'skip,10,ru,4,10,0,1,lib/a.dart:1',
        'old,10,en,10,6,0,0,',
      ]);
      expect(run(['--out=$root']).exitCode, 64);
      expect(run(['--out=$out', '--key=skip']).exitCode, 64);
    });
  });
}
