@TestOn('vm')
library;

import 'dart:io';
import 'dart:isolate';

import 'package:l10n_plus/l10n_plus.dart';
import 'package:l10n_plus_generator/l10n_plus_generator.dart';
import 'package:l10n_plus_generator/src/diagnostic.dart' show DiagnosticCodes;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// A project with no `l10n_plus.yaml` is configured from its files: where the
/// translations are, and which locale is the base.
void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('l10n_plus_infer'));
  tearDown(() => root.deleteSync(recursive: true));

  void write(String relative, String contents) {
    final file = File(p.join(root.path, relative));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(contents);
  }

  ({InferredConfig? inferred, List<Diagnostic> diagnostics}) infer() {
    final diagnostics = DiagnosticCollector();
    final inferred = inferConfig(root.path, diagnostics);
    return (inferred: inferred, diagnostics: diagnostics.diagnostics);
  }

  group('inferConfig', () {
    test('translations/ with en: en is the base', () {
      write('translations/en.json', '{}');
      write('translations/ru.json', '{}');

      final config = infer().inferred!.config;
      expect(config.inputDirectory, 'translations');
      expect(config.baseLocale, const L10nLocale('en'));
      expect(config.fallbackLocale, const L10nLocale('en'));
      // Everything else is what a file that leaves the key out gets.
      expect(config.outputDirectory, 'lib/generated');
      expect(config.flutter.enabled, isNull);
    });

    test('the only locale is the base, whatever it is', () {
      write('assets/i18n/de.yaml', 'a: b\n');

      final inferred = infer().inferred!;
      expect(inferred.config.inputDirectory, 'assets/i18n');
      expect(inferred.config.baseLocale, const L10nLocale('de'));
      expect(inferred.explanation, contains('the only one'));
    });

    test("gen_l10n's lib/l10n, with the locale from @@locale", () {
      write('lib/l10n/app_en.arb', '{"@@locale": "en", "a": "A"}');
      write('lib/l10n/app_he.arb', '{"@@locale": "he", "a": "א"}');

      final config = infer().inferred!.config;
      expect(config.inputDirectory, 'lib/l10n');
      expect(config.baseLocale, const L10nLocale('en'));
    });

    test('translations/ wins over the other conventions', () {
      write('assets/i18n/fr.json', '{}');
      write('translations/en.json', '{}');

      expect(infer().inferred!.config.inputDirectory, 'translations');
    });

    test('several locales and no en is a question, not a guess', () {
      write('translations/de.json', '{}');
      write('translations/fr.json', '{}');

      final result = infer();
      expect(result.inferred, isNull);
      final error = result.diagnostics.single;
      expect(error.code, 'missing_config');
      expect(error.message, contains('de, fr'));
      expect(error.details, contains('base_locale: de'));
    });

    test('a translation being started does not become the base', () {
      // The reported case: a Russian project, and an en.json with one of its
      // two keys. Taking en for the base made "bye" an extra key in ru.
      write('translations/ru.json', '{"hello": "Привет", "bye": "Пока"}');
      write('translations/en.json', '{"hello": "Hello"}');

      final inferred = infer().inferred!;
      expect(inferred.config.baseLocale, const L10nLocale('ru'));
      expect(inferred.explanation, contains('the most messages, 2'));
    });

    test('a tie goes to en', () {
      write('translations/de.json', '{"a": "A"}');
      write('translations/en.json', '{"a": "A"}');

      final inferred = infer().inferred!;
      expect(inferred.config.baseLocale, const L10nLocale('en'));
      expect(inferred.explanation, contains('no locale has more'));
    });

    test('messages are counted the way generation counts them', () {
      // ru writes more plural forms than en; the message count is the same.
      write(
        'translations/en.json',
        '{"n": "{count, plural, one {# day} other {# days}}", "a": "A"}',
      );
      write(
        'translations/ru.json',
        '{"n": "{count, plural, one {# день} few {# дня} many {# дней} '
            'other {# дня}}", "a": "А"}',
      );

      expect(infer().inferred!.config.baseLocale, const L10nLocale('en'));
    });

    test('a directory per locale is read with a namespace per file', () {
      write('translations/en/common.json', '{"hi": "Hi", "bye": "Bye"}');
      write('translations/de/common.json', '{"hi": "Hallo"}');

      final inferred = infer().inferred!;
      expect(inferred.config.inputDirectory, 'translations');
      expect(inferred.config.filePattern?.source, '{locale}/{namespace}');
      expect(inferred.config.baseLocale, const L10nLocale('en'));
      expect(inferred.explanation, contains('a directory per locale'));
    });

    test('a directory not named after a locale is not a locale', () {
      write('assets/i18n/common/en.json', '{}');

      expect(findInputDirectory(root.path), isNull);
    });

    test('a common prefix in front of the locale becomes the pattern', () {
      // gen_l10n names, without @@locale: read whole, app_en is app_EN.
      write('lib/l10n/app_en.arb', '{"a": "A"}');
      write('lib/l10n/app_de.arb', '{"a": "A"}');

      final inferred = infer().inferred!;
      expect(inferred.config.filePattern?.source, 'app_{locale}');
      expect(inferred.config.baseLocale, const L10nLocale('en'));
      expect(inferred.explanation, contains('starts with "app_"'));
    });

    test('a region is not a prefix', () {
      write('translations/en_US.json', '{"a": "A", "b": "B"}');
      write('translations/en_GB.json', '{"a": "A"}');

      final config = infer().inferred!.config;
      expect(config.filePattern, isNull);
      expect(config.baseLocale, const L10nLocale('en', country: 'US'));
    });

    test('lowercase regions are not a prefix either', () {
      write('translations/pt_br.json', '{"a": "A"}');

      final config = infer().inferred!.config;
      expect(config.filePattern, isNull);
      expect(config.baseLocale, const L10nLocale('pt', country: 'BR'));
    });

    test('a three letter language and a lowercase region is no prefix', () {
      write('translations/fil_ph.json', '{"a": "A"}');

      final config = infer().inferred!.config;
      expect(config.filePattern, isNull);
      expect(config.baseLocale, const L10nLocale('fil', country: 'PH'));
    });

    test('a three letter stem before one language may be a language', () {
      // Asturian in Spain, not Spanish behind an "ast_" prefix.
      write('translations/ast_es.json', '{"a": "A"}');

      final config = infer().inferred!.config;
      expect(config.filePattern, isNull);
      expect(config.baseLocale, const L10nLocale('ast', country: 'ES'));
    });

    test('a prefix with a separator inside it is found', () {
      write('lib/l10n/my_app_en.arb', '{"a": "A"}');
      write('lib/l10n/my_app_de.arb', '{"a": "A"}');

      expect(infer().inferred!.config.filePattern?.source, 'my_app_{locale}');
    });

    test('a two letter prefix that is no language is a prefix', () {
      write('lib/l10n/ui_en.arb', '{"a": "A"}');
      write('lib/l10n/ui_de.arb', '{"a": "A"}');

      final config = infer().inferred!.config;
      expect(config.filePattern?.source, 'ui_{locale}');
      expect(config.baseLocale, const L10nLocale('en'));
    });

    test('a script and a region in lowercase are no prefix', () {
      write('translations/zh_hant_tw.json', '{"a": "A"}');

      final config = infer().inferred!.config;
      expect(config.filePattern, isNull);
      expect(
        config.baseLocale,
        const L10nLocale('zh', script: 'Hant', country: 'TW'),
      );
    });

    test('a prefix before no language is no prefix', () {
      // ph and us are regions, not languages.
      write('translations/app_ph.json', '{"a": "A", "b": "B"}');
      write('translations/app_us.json', '{"a": "A"}');

      expect(infer().inferred!.config.filePattern, isNull);
    });

    test('a language and its region behind a prefix', () {
      write('lib/l10n/app_en.arb', '{"a": "A"}');
      write('lib/l10n/app_en_GB.arb', '{"a": "A"}');

      final config = infer().inferred!.config;
      expect(config.filePattern?.source, 'app_{locale}');
      expect(config.baseLocale, const L10nLocale('en'));
    });

    test('a file with @@locale counts toward the prefix', () {
      write('lib/l10n/app_en.arb', '{"@@locale": "en", "a": "A", "b": "B"}');
      write('lib/l10n/app_de.arb', '{"a": "A"}');

      final config = infer().inferred!.config;
      expect(config.filePattern?.source, 'app_{locale}');
      expect(config.baseLocale, const L10nLocale('en'));
    });

    test('ARB without @@locale and no usable prefix asks for @@locale', () {
      write('translations/de.arb', '{"a": "A"}');
      write('translations/fr.arb', '{"a": "A"}');

      final error = infer().diagnostics.single;
      expect(error.code, 'missing_config');
      expect(error.details, contains('@@locale'));
    });

    test('an extension generation skips is skipped here too', () {
      // Generation matches "json", not "JSON"; inferring en from en.JSON
      // led straight to missing_base_locale.
      write('translations/en.JSON', '{"a": "A"}');

      expect(infer().inferred, isNull);
    });

    test('no translations anywhere names the places it looked', () {
      write('README.md', '');

      final error = infer().diagnostics.single;
      expect(error.code, 'missing_config');
      expect(error.details, contains('assets/i18n'));
      expect(error.details, contains('init'));
    });

    test('missing_config cannot be ignored', () {
      expect(DiagnosticCodes.alwaysErrors, contains('missing_config'));
    });
  });

  group('the CLI', () {
    // Not `Directory.current`: the suite is run from the workspace root too.
    final packageRoot = p.dirname(
      p.dirname(
        Isolate.resolvePackageUriSync(
          Uri.parse('package:l10n_plus_generator/l10n_plus_generator.dart'),
        )!.toFilePath(),
      ),
    );

    ProcessResult run(List<String> arguments) =>
        Process.runSync(Platform.resolvedExecutable, [
          'run',
          p.join(packageRoot, 'bin/l10n_plus_generator.dart'),
          ...arguments,
          '--no-highlight',
        ], workingDirectory: root.path);

    test('generate needs no configuration file', () {
      write('pubspec.yaml', 'name: probe\ndependencies:\n  l10n_plus: any\n');
      write('assets/i18n/en.json', '{"hi": "Hi"}');

      final result = run(['generate']);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      expect(result.stderr, contains('reading assets/i18n/'));
      expect(
        File(
          p.join(root.path, 'lib/generated/app_localizations.g.dart'),
        ).existsSync(),
        isTrue,
      );
      // A Dart project: the pubspec turned the glue off.
      expect(
        File(
          p.join(root.path, 'lib/generated/app_localizations_flutter.g.dart'),
        ).existsSync(),
        isFalse,
      );
    });

    test('a --config that does not exist is still an error', () {
      write('pubspec.yaml', 'name: probe\n');
      write('translations/en.json', '{"hi": "Hi"}');

      final result = run(['generate', '--config=typo.yaml']);
      expect(result.exitCode, 1);
      expect(result.stderr, contains('"typo.yaml" not found'));
    });

    test('init writes a first translation and says what to do next', () {
      // Already a dependency, so init has nothing to fetch.
      write('pubspec.yaml', 'name: probe\ndependencies:\n  l10n_plus: any\n');

      final result = run(['init']);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      expect(
        File(p.join(root.path, 'translations/en.json')).readAsStringSync(),
        contains('Hello, {name}!'),
      );
      expect(
        result.stdout,
        contains("import 'package:probe/generated/app_localizations.g.dart';"),
      );
      expect(result.stdout, contains("t.hello(name: 'Ann')"));
      expect(File(p.join(root.path, 'l10n_plus.yaml')).existsSync(), isFalse);
    });

    test('init leaves existing translations alone', () {
      write('pubspec.yaml', 'name: probe\ndependencies:\n  l10n_plus: any\n');
      write('lib/l10n/en.json', '{"title": "Title"}');

      final result = run(['init']);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      expect(
        Directory(p.join(root.path, 'translations')).existsSync(),
        isFalse,
      );
      expect(result.stdout, contains('<your key>'));
    });

    test('generate reads a directory per locale', () {
      write('pubspec.yaml', 'name: probe\n');
      write('translations/en/common.json', '{"hi": "Hi"}');
      write('translations/de/common.json', '{"hi": "Hallo"}');

      final result = run(['generate']);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      expect(
        File(
          p.join(root.path, 'lib/generated/app_localizations.g.dart'),
        ).readAsStringSync(),
        contains('common'),
      );
    });

    test('generate reads app_en.arb without @@locale as en', () {
      write('pubspec.yaml', 'name: probe\n');
      write('lib/l10n/app_en.arb', '{"hi": "Hi"}');
      write('lib/l10n/app_de.arb', '{"hi": "Hallo"}');

      final result = run(['generate']);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      final generated = File(
        p.join(root.path, 'lib/generated/app_localizations.g.dart'),
      ).readAsStringSync();
      expect(generated, contains('  en('));
      expect(generated, contains('  de('));
    });

    test('init leaves a directory-per-locale layout alone', () {
      write('pubspec.yaml', 'name: probe\ndependencies:\n  l10n_plus: any\n');
      write('translations/en/common.json', '{"hi": "Hi"}');

      final result = run(['init']);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      expect(
        File(p.join(root.path, 'translations/en.json')).existsSync(),
        isFalse,
      );
    });

    test('init writes nothing into a translations/ it cannot read', () {
      write('pubspec.yaml', 'name: probe\ndependencies:\n  l10n_plus: any\n');
      write('translations/notes.txt', '');

      final result = run(['init']);
      expect(result.exitCode, isNot(0));
      expect(
        File(p.join(root.path, 'translations/en.json')).existsSync(),
        isFalse,
      );
    });

    test('init names the base locale the way the enum does', () {
      write('pubspec.yaml', 'name: probe\ndependencies:\n  l10n_plus: any\n');
      write('translations/is.json', '{"a": "A"}');

      final result = run(['init']);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      expect(result.stdout, contains(r'AppLocale.is$'));
    });

    test('init names a base locale with a region, not values.first', () {
      write('pubspec.yaml', 'name: probe\ndependencies:\n  l10n_plus: any\n');
      write('translations/pt_BR.json', '{"a": "A"}');

      final result = run(['init']);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      expect(result.stdout, contains('AppLocale.ptBr'));
      expect(result.stdout, isNot(contains('values.first')));
    });

    test('init imports lib itself through the package', () {
      write('pubspec.yaml', 'name: probe\ndependencies:\n  l10n_plus: any\n');
      write('translations/en.json', '{"a": "A"}');
      write('l10n_plus.yaml', 'base_locale: en\noutput_directory: lib\n');

      final result = run(['init']);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      expect(
        result.stdout,
        contains("import 'package:probe/app_localizations.g.dart';"),
      );
      expect(result.stdout, isNot(contains("'lib/")));
    });

    test('init imports a directory outside lib relative to lib', () {
      write('pubspec.yaml', 'name: probe\ndependencies:\n  l10n_plus: any\n');
      write('translations/en.json', '{"a": "A"}');
      write('l10n_plus.yaml', 'base_locale: en\noutput_directory: gen\n');

      final result = run(['init']);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      expect(
        result.stdout,
        contains(
          "import '../gen/app_localizations.g.dart'; // relative to lib/",
        ),
      );
    });

    test('init with a --config that does not exist is an error', () {
      write('pubspec.yaml', 'name: probe\ndependencies:\n  l10n_plus: any\n');

      final result = run(['init', '--config=missing.yaml']);
      expect(result.exitCode, 1);
      expect(result.stderr, contains('"missing.yaml" not found'));
      expect(
        Directory(p.join(root.path, 'translations')).existsSync(),
        isFalse,
      );
    });

    test('init with --config works in the directory of that file', () {
      write(
        'app/pubspec.yaml',
        'name: probe\ndependencies:\n  l10n_plus: any\n',
      );
      write('app/l10n_plus.yaml', 'base_locale: en\n');
      write('app/translations/en.json', '{"a": "A"}');

      final result = run(['init', '--config=app/l10n_plus.yaml']);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      expect(
        Directory(p.join(root.path, 'translations')).existsSync(),
        isFalse,
      );
    });

    test(
      'the watch banner does not promise a file that is not there',
      () async {
        write('pubspec.yaml', 'name: probe\n');
        write('translations/en.json', '{"a": "A"}');

        final process = await Process.start(Platform.resolvedExecutable, [
          'run',
          p.join(packageRoot, 'bin/l10n_plus_generator.dart'),
          'generate',
          '--watch',
          '--no-highlight',
        ], workingDirectory: root.path);
        final banner = await process.stdout
            .transform(const SystemEncoding().decoder)
            .firstWhere((chunk) => chunk.contains('Watching'))
            .timeout(const Duration(seconds: 60));
        process.kill();
        await process.exitCode;
        expect(banner, contains('for a new l10n_plus.yaml'));
      },
    );

    test('init reads a quoted package name', () {
      write('pubspec.yaml', 'name: "probe"\ndependencies:\n  l10n_plus: any\n');
      write('translations/en.json', '{"a": "A"}');

      final result = run(['init']);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      expect(
        result.stdout,
        contains("import 'package:probe/generated/app_localizations.g.dart';"),
      );
    });

    test('init adds the runtime with its own dart, not the PATH', () {
      // No flutter and no dart on this PATH. The SDK constraint fails pub
      // add at once, offline: what matters is that it ran at all.
      write(
        'pubspec.yaml',
        'name: probe\nenvironment:\n  sdk: ">=99.0.0"\n'
            'dependencies:\n  flutter:\n    sdk: flutter\n',
      );

      final result = Process.runSync(
        Platform.resolvedExecutable,
        [
          'run',
          p.join(packageRoot, 'bin/l10n_plus_generator.dart'),
          'init',
          '--no-highlight',
        ],
        workingDirectory: root.path,
        environment: {'PATH': '/usr/bin:/bin'},
      );
      expect(result.stdout, contains('dart pub add l10n_plus_flutter'));
      expect(result.stderr, isNot(contains('Could not run')));
      expect(result.stderr, contains('Add it yourself'));
    }, testOn: 'posix');
  });
}
