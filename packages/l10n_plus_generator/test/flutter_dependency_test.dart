import 'package:l10n_plus_generator/l10n_plus_generator.dart';
import 'package:test/test.dart';

import 'support/fixture.dart';

/// `flutter.enabled` used to default to on, so the configuration that the CLI
/// suggested to a newcomer generated the Flutter glue in a Dart project too.
/// Left out, it is now decided by the pubspec; set, it is still obeyed.
/// The glue imports `package:flutter` and `package:l10n_plus_flutter`, so
/// without them it is a screen of analyzer errors in a file nobody wrote.
const String _glueOn = '''
input_directory: translations
output_directory: lib/generated
base_locale: en
flutter:
  enabled: true
''';

const String _glueOff = '''
input_directory: translations
output_directory: lib/generated
base_locale: en
flutter:
  enabled: false
''';

const Map<String, String> _translations = {'en.json': '{"a": "ok"}'};

void main() {
  group('the Flutter glue needs Flutter', () {
    test('a Dart project is warned, and told how to turn the glue off', () {
      final result = runGenerator(
        _translations,
        configYaml: _glueOn,
        pubspec: '''
name: demo
environment:
  sdk: ^3.9.0
dependencies:
  l10n_plus: any
''',
      );

      final warning = result.diagnostics.singleWhere(
        (d) => d.code == 'missing_flutter_dependency',
      );
      expect(warning.message, contains('flutter or l10n_plus_flutter'));
      expect(warning.details, contains('enabled: false'));
    });

    test('only what is missing is named', () {
      final result = runGenerator(
        _translations,
        configYaml: _glueOn,
        pubspec: '''
name: demo
dependencies:
  flutter:
    sdk: flutter
''',
      );

      final warning = result.diagnostics.singleWhere(
        (d) => d.code == 'missing_flutter_dependency',
      );
      expect(warning.message, contains('l10n_plus_flutter'));
      expect(warning.message, isNot(contains('flutter or')));
    });

    test('no warning for a Flutter project', () {
      final result = runGenerator(
        _translations,
        configYaml: _glueOn,
        pubspec: '''
name: demo
dependencies:
  flutter:
    sdk: flutter
  l10n_plus_flutter: any
''',
      );

      expect(codesOf(result), isNot(contains('missing_flutter_dependency')));
    });

    test('no warning when the glue is off', () {
      final result = runGenerator(
        _translations,
        configYaml: _glueOff,
        pubspec: '''
name: demo
dependencies:
  l10n_plus: any
''',
      );

      expect(codesOf(result), isNot(contains('missing_flutter_dependency')));
    });
  });
  group('left out, flutter.enabled follows the pubspec', () {
    const leftOut = '''
input_directory: translations
output_directory: lib/generated
base_locale: en
''';
    bool glueOf(GenerationResult result) =>
        result.files.any((f) => f.path.endsWith('_flutter.g.dart'));

    test('a Dart project gets no glue and no warning', () {
      final result = runGenerator(
        _translations,
        configYaml: leftOut,
        pubspec: 'name: demo\ndependencies:\n  l10n_plus: any\n',
      );

      expect(glueOf(result), isFalse);
      expect(codesOf(result), isNot(contains('missing_flutter_dependency')));
    });

    test('a Flutter project gets the glue', () {
      final result = runGenerator(
        _translations,
        configYaml: leftOut,
        pubspec: '''
name: demo
dependencies:
  flutter:
    sdk: flutter
  l10n_plus_flutter: any
''',
      );

      expect(glueOf(result), isTrue);
      expect(codesOf(result), isNot(contains('missing_flutter_dependency')));
    });

    test('a Flutter project without l10n_plus_flutter is told why', () {
      final result = runGenerator(
        _translations,
        configYaml: leftOut,
        pubspec: 'name: demo\ndependencies:\n  flutter:\n    sdk: flutter\n',
      );

      final warning = result.diagnostics.singleWhere(
        (d) => d.code == 'missing_flutter_dependency',
      );
      expect(warning.message, contains('depends on flutter'));
      expect(warning.message, contains('l10n_plus_flutter'));
    });

    test('with no pubspec the glue is generated, as before', () {
      final result = runGenerator(_translations, configYaml: leftOut);

      expect(glueOf(result), isTrue);
    });

    test('dependsOnFlutter reads dependencies, not dev_dependencies', () {
      expect(dependsOnFlutter(null), isTrue);
      expect(dependsOnFlutter('name: x\n'), isFalse);
      expect(
        dependsOnFlutter('name: x\ndev_dependencies:\n  flutter_test: any\n'),
        isFalse,
      );
      expect(
        dependsOnFlutter('dependencies:\n  flutter:\n    sdk: flutter\n'),
        isTrue,
      );
      expect(dependsOnFlutter(': not yaml : ['), isTrue);
    });
  });
}
