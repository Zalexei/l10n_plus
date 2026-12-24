import 'dart:convert';
import 'dart:io';

import 'package:build/build.dart';
import 'package:glob/glob.dart';
import 'package:l10n_plus_generator/l10n_plus_generator.dart';
import 'package:path/path.dart' as p;

/// Runs the `l10n_plus` generator as a `build_runner` builder.
///
/// The generator itself is unchanged: this only swaps file system reads for
/// build asset reads, so that `build_runner` knows which translation files an
/// output depends on and rebuilds when one of them changes.
final class L10nPlusBuilder implements Builder {
  /// Creates a builder.
  ///
  /// Recognised options:
  ///
  /// * `config`: path to the configuration file, default `l10n_plus.yaml`.
  L10nPlusBuilder(BuilderOptions options)
    : configPath =
          options.config['config'] as String? ?? L10nPlusConfig.defaultFileName,
      _outputs =
          (options.config['outputs'] as List?)?.cast<String>() ??
          const [
            'lib/generated/app_localizations.g.dart',
            'lib/generated/app_localizations_flutter.g.dart',
          ];

  /// Path of the configuration file, relative to the package root.
  final String configPath;

  final List<String> _outputs;

  @override
  Map<String, List<String>> get buildExtensions => {r'$package$': _outputs};

  @override
  Future<void> build(BuildStep buildStep) async {
    final package = buildStep.inputId.package;

    final configId = AssetId(package, configPath);
    if (!await buildStep.canRead(configId)) {
      // The usual reason is not a missing file: build_runner only reads the
      // sources a target declares, and its defaults do not cover the package
      // root. The file is then on disk, the build succeeds, and nothing is
      // generated, which looks exactly like a working setup that did nothing.
      final onDisk = _onDisk(package, configPath);
      if (onDisk is File) {
        log.warning(
          '$configPath exists, but build_runner cannot read it, so nothing '
          'was generated. ${_sourcesHint(_inputDirectoryOf(onDisk))}',
        );
      } else {
        log.info(
          'No $configPath found, skipping l10n_plus generation for $package.',
        );
      }
      return;
    }

    final diagnostics = DiagnosticCollector();
    final yaml = await _readText(buildStep, configId, diagnostics);
    final config = yaml == null
        ? null
        : L10nPlusConfig.parse(
            yaml,
            uri: Uri.parse('asset:$package/$configPath'),
            diagnostics: diagnostics,
          );
    if (config == null) {
      _report(diagnostics.diagnostics);
      throw StateError('l10n_plus configuration is invalid.');
    }

    final generator = L10nPlusGenerator(config: config, projectRoot: '.');
    final extensions = {
      for (final parser in generator.parsers) ...parser.extensions,
    };

    // Reading each translation file through `buildStep` is what registers it
    // as a dependency of the generated output.
    final inputs = <TranslationInput>[];
    var allRead = true;
    // Asset paths are package relative and never carry a `./`, and `Glob`
    // matches the string it is handed: `./translations/**` found nothing,
    // while the CLI resolved the same configuration against the file system
    // and generated the library. Normalizing is the whole difference.
    final inputDirectory = p.posix.normalize(
      p.posix.joinAll(p.split(config.inputDirectory)),
    );
    // `**`, not `*`: a locale may live in a subdirectory, and discovery on the
    // file system side is recursive too.
    await for (final id in buildStep.findAssets(Glob('$inputDirectory/**'))) {
      if (!extensions.contains(p.extension(id.path).replaceFirst('.', ''))) {
        continue;
      }
      final content = await _readText(buildStep, id, diagnostics);
      if (content == null) {
        allRead = false;
        continue;
      }
      inputs.add(
        TranslationInput(
          path: id.path,
          uri: Uri.parse('asset:$package/${id.path}'),
          content: content,
        ),
      );
    }
    // Every unreadable file is reported, not only the first, and nothing is
    // generated from the rest: a locale would be missing for no visible reason.
    if (!allRead) {
      _report(diagnostics.diagnostics);
      throw StateError('l10n_plus could not read every translation file.');
    }

    if (inputs.isEmpty) {
      final onDisk = _onDisk(package, inputDirectory);
      if (onDisk is Directory &&
          onDisk
              .listSync(recursive: true)
              .whereType<File>()
              .any(
                (file) => extensions.contains(
                  p.extension(file.path).replaceFirst('.', ''),
                ),
              )) {
        log.warning(
          '"$inputDirectory" has translation files, but build_runner cannot '
          'read them. ${_sourcesHint(inputDirectory)}',
        );
      }
    }

    final pubspecId = AssetId(package, 'pubspec.yaml');
    final result = generator.generate(
      inputs,
      pubspec: await buildStep.canRead(pubspecId)
          // Only searched for dependency names, which are ASCII: a comment in
          // another encoding is no reason to stop.
          ? utf8.decode(
              await buildStep.readAsBytes(pubspecId),
              allowMalformed: true,
            )
          : null,
      diagnostics: diagnostics,
    );
    _report(result.diagnostics);
    if (result.hasErrors) {
      throw StateError(
        'l10n_plus found ${result.diagnostics.where((d) => d.severity == Severity.error).length} '
        'error(s) in the translations.',
      );
    }

    for (final file in result.files) {
      final normalized = p.url.normalize(file.path);
      if (!_outputs.contains(normalized)) {
        log.severe(
          'l10n_plus wants to write "$normalized", which this builder does '
          'not declare. Declare it in build.yaml:\n'
          '  targets:\n'
          '    \$default:\n'
          '      builders:\n'
          '        l10n_plus_builder:l10n_plus:\n'
          '          options:\n'
          '            outputs: ["$normalized"]',
        );
        continue;
      }
      await buildStep.writeAsString(
        AssetId(package, normalized),
        file.contents,
      );
    }
  }

  /// The text of [id], or `null` when it is not UTF-8, which is reported.
  ///
  /// `build` throws a bare [FormatException] there, and build_runner prints it
  /// without a word about which file it was.
  Future<String?> _readText(
    BuildStep buildStep,
    AssetId id,
    DiagnosticCollector diagnostics,
  ) async {
    try {
      return await buildStep.readAsString(id);
    } on FormatException {
      // The same words as the CLI.
      diagnostics.add(
        Diagnostic.error(
          code: 'unreadable_file',
          message: 'Could not read "${id.path}" as UTF-8 text.',
          details: 'Save it in UTF-8 and try again.',
        ),
      );
      return null;
    }
  }

  /// [path] in [package] as the file system has it, when build_runner runs
  /// in that package's root, or `null`.
  ///
  /// Only used to explain an asset build_runner did not hand over: the build
  /// itself reads nothing but assets.
  FileSystemEntity? _onDisk(String package, String path) {
    try {
      final pubspec = File('pubspec.yaml');
      if (!pubspec.existsSync()) return null;
      final name = RegExp(
        r'^name:\s*([\w]+)',
        multiLine: true,
      ).firstMatch(pubspec.readAsStringSync())?.group(1);
      if (name != package) return null;
      return switch (FileSystemEntity.typeSync(path)) {
        FileSystemEntityType.file => File(path),
        FileSystemEntityType.directory => Directory(path),
        _ => null,
      };
    } on FileSystemException {
      return null;
    }
  }

  /// The input directory [config] names, or the README's default when it
  /// cannot be read.
  String _inputDirectoryOf(File config) {
    try {
      final parsed = L10nPlusConfig.parse(
        config.readAsStringSync(),
        uri: config.uri,
        diagnostics: DiagnosticCollector(),
      );
      if (parsed != null) {
        return p.posix.normalize(
          p.posix.joinAll(p.split(parsed.inputDirectory)),
        );
      }
    } on FileSystemException {
      // Fall through to the default.
    }
    return 'translations';
  }

  String _sourcesHint(String inputDirectory) =>
      'Unless build.yaml lists the sources, build_runner reads only lib/, '
      'bin/, test/ and a few other directories. Add to build.yaml, keeping '
      'any directory it already lists:\n'
      '  targets:\n'
      '    \$default:\n'
      '      sources:\n'
      '        - "\$package\$"\n'
      '        - "lib/**"\n'
      '        - "test/**"\n'
      '        - "$inputDirectory/**"\n'
      '        - "$configPath"\n'
      '        - "pubspec.yaml"';

  void _report(List<Diagnostic> diagnostics) {
    for (final diagnostic in diagnostics) {
      final text = diagnostic.format(highlight: false);
      if (diagnostic.severity == Severity.error) {
        log.severe(text);
      } else {
        log.warning(text);
      }
    }
  }
}
