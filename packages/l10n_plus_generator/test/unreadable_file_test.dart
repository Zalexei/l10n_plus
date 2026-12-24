@TestOn('vm')
library;

import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// Files that are not UTF-8, through every command that reads them.
///
/// Run as a process, because what is tested is that the CLI ends with a
/// message and not with a stack trace.
void main() {
  final packageRoot = p.dirname(
    p.dirname(
      Isolate.resolvePackageUriSync(
        Uri.parse('package:l10n_plus_generator/l10n_plus_generator.dart'),
      )!.toFilePath(),
    ),
  );
  const timeout = Timeout(Duration(minutes: 3));

  /// "Пр" in windows-1251, which no UTF-8 text contains.
  const cp1251 = [0xCF, 0xF0];

  const config = '''
input_directory: translations
output_directory: lib/l10n
base_locale: en
fallback_locale: en
flutter:
  enabled: false
''';

  late Directory root;

  File file(String path) => File(p.join(root.path, path));

  void write(String path, String contents) => file(path)
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(contents);

  void writeBroken(String path, String before, String after) => file(path)
    ..parent.createSync(recursive: true)
    ..writeAsBytesSync([...before.codeUnits, ...cp1251, ...after.codeUnits]);

  ProcessResult run(List<String> arguments) =>
      Process.runSync(Platform.resolvedExecutable, [
        'run',
        p.join(packageRoot, 'bin/l10n_plus_generator.dart'),
        ...arguments,
        '--no-highlight',
      ], workingDirectory: root.path);

  /// Ends as an error that names [names], once each.
  void expectNamed(ProcessResult result, List<String> names) {
    final output = '${result.stderr}${result.stdout}';
    expect(result.exitCode, 1, reason: output);
    expect(output, isNot(contains('Unhandled exception')));
    expect(output, contains('Save it in UTF-8'));
    expect(
      'error[unreadable_file]'.allMatches(output),
      hasLength(names.length),
      reason: output,
    );
    for (final name in names) {
      expect(output, contains('Could not read "$name"'));
    }
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('l10n_plus_unreadable');
    write('pubspec.yaml', 'name: probe\n');
    write('l10n_plus.yaml', config);
    write('translations/en.json', '{"a": "A", "b": "B"}');
    write('translations/ru.json', '{"a": "A", "b": "B"}');
    write('lib/main.dart', 'void main() => print(l10n.a);\n');
  });

  tearDown(() => root.deleteSync(recursive: true));

  for (final command in ['generate', 'analyze', 'stats', 'unused']) {
    test('$command names a translation file it cannot read', () {
      writeBroken('translations/ru.json', '{"a": "', '", "b": "B"}');
      expectNamed(run([command]), ['translations/ru.json']);
      expect(file('lib/l10n').existsSync(), isFalse);
    }, timeout: timeout);
  }

  test('every unreadable translation file is named', () {
    writeBroken('translations/en.json', '{"a": "', '"}');
    writeBroken('translations/ru.json', '{"a": "', '"}');
    expectNamed(run(['generate']), [
      'translations/en.json',
      'translations/ru.json',
    ]);
  }, timeout: timeout);

  test(
    'without a configuration no base locale is guessed around it',
    () {
      // `ru` used to become the base: the only file left with messages.
      file('l10n_plus.yaml').deleteSync();
      writeBroken('translations/en.json', '{"a": "', '", "b": "B"}');
      final result = run(['generate']);
      expectNamed(result, ['translations/en.json']);
      expect('${result.stderr}', isNot(contains('base locale')));
    },
    timeout: timeout,
  );

  test('the configuration file', () {
    writeBroken('l10n_plus.yaml', '# ', '\n$config');
    expectNamed(run(['generate']), ['l10n_plus.yaml']);
  }, timeout: timeout);

  test('an override bundle', () {
    write('l10n_plus.yaml', '${config}runtime_overrides: true\n');
    writeBroken('bundle.json', '{"a": "', '"}');
    expectNamed(run(['check-overrides', '--from=bundle.json']), [
      'bundle.json',
    ]);
  }, timeout: timeout);

  group('a comment in an old encoding does not stop', () {
    test('unused and stats in a Dart source', () {
      writeBroken('lib/main.dart', '// ', '\nvoid main() => print(l10n.a);\n');
      final unused = run(['unused']);
      final output = '${unused.stderr}${unused.stdout}';
      expect(output, isNot(contains('Unhandled exception')));
      // The use after the comment is still seen, and only that one.
      expect(output, contains('"b"'));
      expect(output, isNot(contains('"a"')));

      final stats = run(['stats', '--key=a']);
      expect(stats.exitCode, 0, reason: '${stats.stderr}');
      expect('${stats.stdout}', contains('lib/main.dart:2'));
    }, timeout: timeout);

    test('generate in pubspec.yaml or in the file it replaces', () {
      writeBroken('pubspec.yaml', '# ', '\nname: probe\n');
      writeBroken('lib/l10n/app_localizations.g.dart', '// ', '\n');
      final result = run(['generate']);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(
        file('lib/l10n/app_localizations.g.dart').readAsStringSync(),
        contains('GENERATED BY l10n_plus'),
      );
    }, timeout: timeout);
  });
}
