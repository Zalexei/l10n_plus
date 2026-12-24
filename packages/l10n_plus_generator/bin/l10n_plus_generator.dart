import 'dart:async';
import 'dart:io';

import 'package:args/args.dart';
import 'package:l10n_plus/l10n_plus.dart';
import 'package:l10n_plus_generator/l10n_plus_generator.dart';
import 'package:l10n_plus_generator/src/nearest_key.dart';
import 'package:l10n_plus_generator/src/text_files.dart';
import 'package:path/path.dart' as p;

/// Exit code returned when translations contain errors.
const int _exitCodeDiagnostics = 1;

/// Exit code returned when the command line itself was wrong.
const int _exitCodeUsage = 64;

Future<void> main(List<String> arguments) async {
  final parser = ArgParser()
    ..addOption(
      'config',
      abbr: 'c',
      help: 'Path to the configuration file.',
      defaultsTo: L10nPlusConfig.defaultFileName,
    )
    ..addFlag(
      'no-highlight',
      negatable: false,
      help: 'Print diagnostics without source snippets.',
    )
    ..addFlag(
      'watch',
      abbr: 'w',
      negatable: false,
      help: 'Regenerate whenever a translation or the configuration changes.',
    )
    ..addOption(
      'format',
      help:
          'Interchange format for "export" and "import" '
          '(${InterchangeFormat.names}). Defaults to csv for "export", and '
          'for "import" to what --from looks like.',
      valueHelp: 'name',
    )
    ..addOption(
      'out',
      help:
          'Where "export" writes: a file for csv, a directory for the other '
          'formats, which are one file per locale. '
          'Defaults to ./${TranslationExporter.defaultCsvFileName} and '
          './$_defaultExportDirectory/. For "stats", the csv file to write '
          'the whole table to.',
      valueHelp: 'dir|file',
    )
    ..addOption(
      'key',
      help: 'The one message "stats" should describe, e.g. auth.login.title.',
      valueHelp: 'key',
    )
    ..addOption(
      'from',
      help:
          'What "import" reads: the csv, arb, po or xlf file that came back '
          'from the translators, or a directory of arb, po or xlf files. What '
          '"check-overrides" reads: one json override bundle, or a directory '
          'of them.',
      valueHelp: 'dir|file',
    )
    ..addFlag(
      'write',
      negatable: false,
      help:
          'Let "import" change the translation files. Without it the import '
          'prints what it would change and writes nothing.',
    )
    ..addFlag(
      'stamp',
      negatable: false,
      help:
          'Let "check-overrides" write this build\'s fingerprint into the '
          'bundle it just checked. Without it a bundle that states none is an '
          'error, because nothing would stop it being installed into another '
          'build.',
    )
    ..addFlag('help', abbr: 'h', negatable: false, help: 'Show this usage.');

  final ArgResults results;
  try {
    results = parser.parse(arguments);
  } on FormatException catch (error) {
    stderr.writeln(error.message);
    stderr.writeln(_usage(parser));
    exit(_exitCodeUsage);
  }

  final command = results.rest.isEmpty ? null : results.rest.first;
  if (results.flag('help') || command == null) {
    stdout.writeln(_usage(parser));
    exit(command == null ? _exitCodeUsage : 0);
  }
  const commands = {
    'init',
    'generate',
    'analyze',
    'unused',
    'stats',
    'export',
    'import',
    'check-overrides',
  };
  if (!commands.contains(command)) {
    stderr.writeln('Unknown command "$command".');
    stderr.writeln(_usage(parser));
    exit(_exitCodeUsage);
  }

  final configPath = results.option('config')!;
  final highlight = !results.flag('no-highlight');
  final watch = results.flag('watch');
  if (watch && command != 'generate') {
    stderr.writeln('--watch is only available for "generate".');
    stderr.writeln(
      '"$command" answers a question once; watching would only repeat the '
      'answer. Run it again when you want it again.',
    );
    exit(_exitCodeUsage);
  }

  // An option that cannot mean anything for this command is refused rather
  // than ignored: a translator who runs `import --out=…` and sees nothing
  // happen has every reason to believe the files were written.
  for (final misplaced in [
    ('format', results.option('format') != null, {'export', 'import'}),
    ('out', results.option('out') != null, {'export', 'stats'}),
    ('key', results.option('key') != null, {'stats'}),
    ('from', results.option('from') != null, {'import', 'check-overrides'}),
    ('write', results.flag('write'), {'import'}),
    ('stamp', results.flag('stamp'), {'check-overrides'}),
  ]) {
    if (!misplaced.$2 || misplaced.$3.contains(command)) continue;
    stderr.writeln(
      '--${misplaced.$1} is only available for '
      '${misplaced.$3.map((name) => '"$name"').join(' and ')}.',
    );
    exit(_exitCodeUsage);
  }

  final formatName = results.option('format');
  if (formatName != null && InterchangeFormat.byName(formatName) == null) {
    stderr.writeln('Unknown format "$formatName".');
    stderr.writeln('The formats are ${InterchangeFormat.names}.');
    exit(_exitCodeUsage);
  }

  if (results.option('key') != null && results.option('out') != null) {
    stderr.writeln(
      '--key describes one message and --out writes the table of all of '
      'them. Use one or the other.',
    );
    exit(_exitCodeUsage);
  }

  final from = results.option('from');
  if (command == 'import' && from == null) {
    stderr.writeln('"import" needs --from: the file the translators sent.');
    stderr.writeln(
      'For example:\n'
      '  dart run l10n_plus_generator import '
      '--from=${TranslationExporter.defaultCsvFileName}',
    );
    exit(_exitCodeUsage);
  }
  if (command == 'check-overrides' && from == null) {
    stderr.writeln(
      '"check-overrides" needs --from: the override bundle to check, or the '
      'directory the release\'s bundles are in.',
    );
    stderr.writeln(
      'For example:\n'
      '  dart run l10n_plus_generator check-overrides '
      '--from=overrides_en.json\n'
      '  dart run l10n_plus_generator check-overrides --from=overrides/',
    );
    exit(_exitCodeUsage);
  }

  final configNamed = results.wasParsed('config');
  if (command == 'init') {
    exit(
      _init(
        configPath: configPath,
        configNamed: configNamed,
        highlight: highlight,
      ),
    );
  }
  final outcome = _runCommand(
    command: command,
    configPath: configPath,
    configNamed: configNamed,
    highlight: highlight,
    format: formatName == null ? null : InterchangeFormat.byName(formatName),
    out: results.option('out'),
    from: from,
    key: results.option('key'),
    write: results.flag('write'),
    stamp: results.flag('stamp'),
  );
  if (!watch) exit(outcome.exitCode);

  final config = outcome.config;
  if (config == null) exit(outcome.exitCode);
  await _watch(
    configPath: configPath,
    configNamed: configNamed,
    config: config,
    highlight: highlight,
  );
}

/// What one run produced: its exit code, and the configuration it read.
///
/// The configuration comes back because watching needs to know which
/// directory to watch, and it is the run that discovers that.
final class _RunOutcome {
  const _RunOutcome(this.exitCode, [this.config]);

  final int exitCode;
  final L10nPlusConfig? config;
}

/// Runs [command] once, printing everything it has to say.
///
/// Returns rather than exits: the same run happens on every file change in
/// watch mode, where exiting would be the last thing anyone wants.
_RunOutcome _runCommand({
  required String command,
  required String configPath,
  required bool configNamed,
  required bool highlight,
  InterchangeFormat? format,
  String? out,
  String? from,
  String? key,
  bool write = false,
  bool stamp = false,
}) {
  final configFile = File(configPath);
  final diagnostics = DiagnosticCollector();
  final L10nPlusConfig? config;
  if (configFile.existsSync()) {
    final String yaml;
    try {
      yaml = configFile.readAsStringSync();
    } on FileSystemException catch (error) {
      _report([unreadableFile(configPath, error)], highlight: highlight);
      return const _RunOutcome(_exitCodeDiagnostics);
    }
    config = L10nPlusConfig.parse(
      yaml,
      uri: configFile.uri,
      diagnostics: diagnostics,
    );
  } else if (configNamed) {
    // A file asked for by name is a file someone expects to be read; making
    // one up instead would hide the typo in the path.
    stderr.writeln('Configuration file "$configPath" not found.');
    return const _RunOutcome(_exitCodeDiagnostics);
  } else {
    final inferred = inferConfig(
      p.dirname(p.absolute(configPath)),
      diagnostics,
    );
    if (inferred != null) stderr.writeln(inferred.explanation);
    config = inferred?.config;
  }
  if (config == null) {
    _report(diagnostics.diagnostics, highlight: highlight);
    return const _RunOutcome(_exitCodeDiagnostics);
  }

  final projectRoot = p.dirname(p.absolute(configPath));

  // The interchange commands run before validation rather than after it, and
  // the order is the whole point. Under the default configuration a locale
  // missing keys is an error — and that locale is the reason someone is
  // exporting. A round trip that only ran on a project with nothing left to
  // translate would be a workflow for nobody, so these two read the files,
  // report what the parsers say, and leave cross locale validation to
  // `analyze`.
  if (command == 'export' || command == 'import') {
    final exitCode = command == 'export'
        ? _export(
            config: config,
            projectRoot: projectRoot,
            format: format ?? InterchangeFormat.csv,
            out: out,
            highlight: highlight,
            diagnostics: diagnostics,
          )
        : _import(
            config: config,
            projectRoot: projectRoot,
            format: format,
            from: from!,
            write: write,
            highlight: highlight,
            diagnostics: diagnostics,
          );
    return _RunOutcome(exitCode, config);
  }

  final generator = L10nPlusGenerator(config: config, projectRoot: projectRoot);
  final result = generator.run(diagnostics: diagnostics);
  // `run` was given the configuration's collector, so its diagnostics are
  // already in the result; a second list would print each one twice.
  final all = result.diagnostics;
  _report(all, highlight: highlight);

  if (result.hasErrors) {
    stderr.writeln(_summary(all, ignored: result.ignoredCount));
    return _RunOutcome(_exitCodeDiagnostics, config);
  }

  if (command == 'check-overrides') {
    return _RunOutcome(
      _checkOverrides(
        result: result,
        from: from!,
        highlight: highlight,
        stamp: stamp,
      ),
      config,
    );
  }

  if (command == 'stats') {
    return _RunOutcome(
      _stats(generator.collectStats(result), key: key, out: out),
      config,
    );
  }

  if (command == 'unused') {
    final unused = generator.findUnusedKeys(result);
    // The scan reports outside the collector `generate` armed, so the
    // configuration's ignores are applied here: `unused_key` is a warning a
    // project may list, everywhere or for named keys.
    final reported =
        (DiagnosticCollector()
              ..ignore(
                config.ignoreDiagnostics,
                forKeys: config.ignoreDiagnosticsForKeys,
              )
              ..addAll(unused.diagnostics))
            .diagnostics;
    _report(reported, highlight: highlight);
    final ignored = unused.diagnostics.length - reported.length;
    final ignoredNote = ignored == 0 ? '' : ' $ignored ignored.';
    if (reported.isEmpty) {
      stdout.writeln(
        'No unused keys. ${result.keys.length} checked.$ignoredNote',
      );
      return _RunOutcome(0, config);
    }
    final keyCount = {for (final d in reported) d.translationKey}.length;
    stderr.writeln(
      '$keyCount of ${result.keys.length} key(s) appear unused, '
      'in ${reported.length} place(s).$ignoredNote',
    );
    return _RunOutcome(_exitCodeDiagnostics, config);
  }

  if (command == 'analyze') {
    stdout.writeln(
      'No errors. ${_summary(all, ignored: result.ignoredCount)}'.trim(),
    );
    _reportCoverage(result.coverage);
    return _RunOutcome(0, config);
  }

  final written = generator.write(result.files);
  for (final file in result.files) {
    final changed = written.contains(file.path);
    stdout.writeln('${changed ? 'wrote' : 'unchanged'} ${file.path}');
  }
  return _RunOutcome(0, config);
}

/// How many rows of each list `stats` prints; `--out` has all of them.
const int _statsRows = 10;

/// Prints how long the messages are and where they are used.
///
/// Always succeeds on a project that builds: these are figures to look at,
/// and none of them is a mistake by itself.
int _stats(TranslationStats stats, {String? key, String? out}) {
  if (key != null) return _statsOf(stats, key);
  if (out != null) {
    if (Directory(out).existsSync() || out.endsWith('/')) {
      stderr.writeln('"--out=$out" is a directory. Name the csv file.');
      return _exitCodeUsage;
    }
    final path = p.normalize(out);
    Directory(p.dirname(path)).createSync(recursive: true);
    File(path).writeAsStringSync(stats.toCsv());
    stdout.writeln('wrote $path');
    stdout.writeln('${stats.messages.length} message(s).');
    return 0;
  }

  stdout.writeln(
    '${stats.messages.length} message(s) in ${stats.locales.length} '
    'locale(s): ${stats.locales.join(', ')}. The base locale is '
    '${stats.baseLocale}.',
  );
  stdout.writeln(
    'Lengths are in characters, in the longest plural or select branch. '
    '"+1" is one inserted value, whose length is not known.',
  );

  _statsList('Longest messages:', [
    for (final message in stats.byLength.take(_statsRows))
      if (message.longestLocale case final locale?)
        ['${message.longest}', locale, message.key],
  ], width: 0);
  _statsList(
    'Translations at least ${TranslationStats.notableGrowth} times as long as '
    'the ${stats.baseLocale} text:',
    [
      for (final growth in stats.grown)
        [
          'x${growth.ratio.toStringAsFixed(1)}',
          '${stats.baseLocale} ${growth.base}, '
              '${growth.locale} ${growth.translated}',
          growth.key,
        ],
    ],
    width: 0,
  );
  _statsList('No place found in the code, which does not mean unused:', [
    for (final message in stats.unplaced) [message.key],
  ], width: null);

  final places = stats.messages.fold(0, (sum, m) => sum + m.places.length);
  stdout.writeln();
  stdout.writeln(
    '$places place(s) found for '
    '${stats.messages.where((m) => m.places.isNotEmpty).length} of '
    '${stats.messages.length} message(s). --key=<key> shows them, and '
    '--out=stats.csv writes everything.',
  );
  return 0;
}

/// Prints [rows] as columns under [title], or nothing when there are none.
///
/// [width] is the column aligned to the right, since that one holds numbers.
void _statsList(String title, List<List<String>> rows, {required int? width}) {
  if (rows.isEmpty) return;
  final shown = rows.take(_statsRows).toList();
  final widths = [
    for (var column = 0; column < shown.first.length; column++)
      shown.map((row) => row[column].length).reduce((a, b) => a > b ? a : b),
  ];
  stdout.writeln();
  stdout.writeln(title);
  for (final row in shown) {
    final cells = [
      for (final (column, cell) in row.indexed)
        column == width
            ? cell.padLeft(widths[column])
            : cell.padRight(widths[column]),
    ];
    stdout.writeln('  ${cells.join('  ')}'.trimRight());
  }
  if (rows.length > shown.length) {
    stdout.writeln('  … and ${rows.length - shown.length} more');
  }
}

/// Prints everything known about the message [key].
int _statsOf(TranslationStats stats, String key) {
  final message = stats.messageFor(key);
  if (message == null) {
    final nearest = NearestKey.of(key, stats.messages.map((m) => m.key));
    stderr.writeln(
      'No message "$key".${nearest == null ? '' : ' Did you mean "$nearest"?'}',
    );
    return _exitCodeUsage;
  }
  stdout.writeln(message.key);
  for (final locale in stats.locales) {
    stdout.writeln(
      '  ${locale.padRight(6)} ${message.lengths[locale] ?? 'not translated'}',
    );
  }
  if (message.isLinked) {
    stdout.writeln('Another message links to it with @:.');
  }
  if (message.places.isEmpty) {
    stdout.writeln('No place found in the code, which does not mean unused.');
    return 0;
  }
  stdout.writeln('Used in ${message.places.length} place(s):');
  for (final place in message.places) {
    stdout.writeln('  $place');
  }
  return 0;
}

/// Validates runtime override bundles against what the project emitted.
///
/// Runs after generation rather than instead of it, and the order is the
/// point: the slots a bundle is checked against are the lookups the emitter
/// wrote, so a project that does not build has no slots to check against and
/// an answer here would be a guess. The two interchange commands run *before*
/// validation for the opposite reason — an incomplete locale is why somebody
/// exports, and it is never why somebody ships an override.
///
/// [from] is one bundle or a directory of them. A directory is not a loop for
/// convenience: it is the unit a release is assembled in, and three of the
/// answers below only exist at that scale — which locales have no bundle,
/// whether two bundles claim one locale, and whether the whole set may be
/// signed. A twelve language rollout checked a file at a time can pass twelve
/// times and still be wrong as a set.
int _checkOverrides({
  required GenerationResult result,
  required String from,
  required bool highlight,
  required bool stamp,
}) {
  if (result.overrides.isEmpty) {
    _report([
      const Diagnostic.error(
        code: 'invalid_override',
        message: 'This project does not consult overrides at run time.',
        details:
            'Turn them on in l10n_plus.yaml:\n'
            '  runtime_overrides: true\n'
            'With it off the generated code returns its literals and nothing '
            'reads a bundle, so checking one would pass and mean nothing.',
      ),
    ], highlight: highlight);
    return _exitCodeDiagnostics;
  }

  // Every `.json` directly in the directory, and nothing below it: a release
  // of bundles is flat, and recursing would quietly read whatever else a
  // repository keeps in JSON. Sorted, so a report of twelve locales is the
  // same twelve lines in the same order on every machine.
  final isDirectory = Directory(from).existsSync();
  final List<File> files;
  if (isDirectory) {
    files =
        Directory(from)
            .listSync()
            .whereType<File>()
            .where((file) => p.extension(file.path).toLowerCase() == '.json')
            .toList(growable: false)
          ..sort((a, b) => a.path.compareTo(b.path));
    if (files.isEmpty) {
      _report([
        Diagnostic.error(
          code: 'invalid_override',
          message: 'No .json file in "$from".',
          details:
              'A directory is read as a set of bundles, one per locale, and '
              'this one holds none. Name the file instead, or point --from at '
              'the directory the bundles are written to.',
        ),
      ], highlight: highlight);
      return _exitCodeDiagnostics;
    }
  } else {
    final file = File(from);
    if (!file.existsSync()) {
      _report([
        Diagnostic.error(
          code: 'invalid_override',
          message: 'Nothing to check: "$from" does not exist.',
        ),
      ], highlight: highlight);
      return _exitCodeDiagnostics;
    }
    files = [file];
  }

  final diagnostics = DiagnosticCollector();
  final read = <({File file, String content, OverrideBundle bundle})>[];
  for (final file in files) {
    final String content;
    try {
      content = file.readAsStringSync();
    } on FileSystemException catch (error) {
      diagnostics.add(unreadableFile(file.path, error));
      continue;
    }
    final bundle = OverrideBundle.read(
      content: content,
      uri: file.uri,
      path: file.path,
      diagnostics: diagnostics,
    );
    if (bundle != null) {
      read.add((file: file, content: content, bundle: bundle));
    }
  }
  OverrideChecker.checkAll(
    bundles: [for (final entry in read) entry.bundle],
    catalog: result.overrides,
    diagnostics: diagnostics,
    // With --stamp the fingerprint is an output rather than an input, so the
    // two diagnostics about it would be complaints about the work this run is
    // here to do. Everything else is still checked, and nothing is written if
    // any of it fails: a stamp says this bundle was validated.
    requireFingerprint: !stamp,
  );
  _report(diagnostics.diagnostics, highlight: highlight);

  if (diagnostics.hasErrors) {
    stderr.writeln(_summary(diagnostics.diagnostics));
    stderr.writeln(
      'An override is text; the shape around it is the one the application '
      'compiled.',
    );
    if (stamp && read.length > 1) {
      stderr.writeln(
        'Nothing was stamped. A directory is signed whole or not at all: a '
        'release in which some bundles carry a fingerprint and some do not is '
        'one where nothing on disk says which of them was checked.',
      );
    }
    return _exitCodeDiagnostics;
  }

  // Validated first, written second, for the same reason. The one file case
  // is the same code path with one entry, so the two cannot drift apart.
  final surfaces = {
    for (final entry in read)
      entry.file.path: OverrideFingerprint.of(
        result.overrides.forLocale(entry.bundle.localeTag)!,
      ),
  };
  final stamps = <String, String>{};
  if (stamp) {
    for (final entry in read) {
      final stamped = _stamp(
        content: entry.content,
        bundle: entry.bundle,
        fingerprint: surfaces[entry.file.path]!,
      );
      if (stamped == null) {
        stamps[entry.file.path] = 'unchanged';
      } else {
        entry.file.writeAsStringSync(stamped);
        stamps[entry.file.path] = 'stamped';
      }
    }
  }

  int textsOf(OverrideBundle bundle) => bundle.messages.fold<int>(
    0,
    (total, message) => total + message.texts.length,
  );

  if (!isDirectory) {
    // One file keeps the prose it had: at this scale the fingerprint is a
    // value somebody copies, not a column.
    final entry = read.single;
    final bundle = entry.bundle;
    final schema = result.overrides.forLocale(bundle.localeTag)!;
    final state = stamps[entry.file.path];
    if (state != null) stdout.writeln('$state ${entry.file.path}');
    stdout.writeln(
      '${bundle.messages.length} of ${schema.messages.length} message(s) '
      'overridden in "${bundle.localeTag}", ${textsOf(bundle)} text(s). '
      'No errors.',
    );
    stdout.writeln(
      'Overridable surface of "${bundle.localeTag}": '
      '${surfaces[entry.file.path]}',
    );
    return 0;
  }

  var pathWidth = 0;
  var tagWidth = 0;
  for (final entry in read) {
    if (entry.file.path.length > pathWidth) pathWidth = entry.file.path.length;
    if (entry.bundle.localeTag.length > tagWidth) {
      tagWidth = entry.bundle.localeTag.length;
    }
  }
  for (final entry in read) {
    final bundle = entry.bundle;
    final schema = result.overrides.forLocale(bundle.localeTag)!;
    final state = stamps[entry.file.path];
    stdout.writeln(
      '${entry.file.path.padRight(pathWidth)}  '
      '${bundle.localeTag.padRight(tagWidth)}  '
      '${bundle.messages.length} of ${schema.messages.length} message(s), '
      '${textsOf(bundle)} text(s)  '
      '${surfaces[entry.file.path]}'
      '${state == null ? '' : '  $state'}',
    );
  }

  final covered = {for (final entry in read) entry.bundle.localeTag};
  final locales = result.overrides.localeTags;
  stdout.writeln(
    '${read.length} bundle(s) in "$from", ${covered.length} of '
    '${locales.length} locale(s). No errors.',
  );
  // The line the one file form cannot print, and the omission a rollout
  // actually makes: a locale nobody wrote a bundle for stays on the text the
  // application compiled, which is correct and is also silent.
  final missing = locales.where((tag) => !covered.contains(tag));
  if (missing.isNotEmpty) {
    stdout.writeln(
      'No bundle for: ${missing.join(', ')}. '
      'Those locales keep the text they compiled.',
    );
  }
  return 0;
}

/// Writes [fingerprint] into [content], or returns `null` when it is there.
///
/// An edit rather than a re-serialization, for the reason `import` edits
/// instead of rewriting: the file belongs to whoever wrote it, and reformatting
/// it to this tool's taste would turn one changed character into a diff nobody
/// can review.
String? _stamp({
  required String content,
  required OverrideBundle bundle,
  required String fingerprint,
}) {
  if (bundle.fingerprint == fingerprint) return null;
  final stated = bundle.fingerprintSpan;
  if (stated != null) {
    return content.replaceRange(
      stated.start.offset,
      stated.end.offset,
      '"$fingerprint"',
    );
  }
  final root = bundle.rootSpan;
  if (root == null) return null;
  // First, so it is the first thing read in a file that is read by people as
  // often as by programs, and laid out the way the file already lays its own
  // members out: beside the next one when that one shares the brace's line,
  // and on a line of its own at its indentation otherwise.
  final first = bundle.firstMemberSpan;
  final entry = '"${L10nOverrides.fingerprintKey}": "$fingerprint"';
  final at = root.start.offset + 1;
  final String insertion;
  if (first == null) {
    insertion = entry;
  } else if (first.start.line == root.start.line) {
    insertion = '$entry, ';
  } else {
    insertion = '\n${' ' * first.start.column}$entry,';
  }
  return content.replaceRange(at, at, insertion);
}

/// Directory `export` writes the formats with one file per locale into when
/// `--out` says nothing.
const String _defaultExportDirectory = 'l10n_plus_export';

/// Writes every message out for whoever translates it.
///
/// A file nothing can read stops this. A locale that is merely incomplete is
/// the reason to run it, so nothing here asks whether the project validates.
int _export({
  required L10nPlusConfig config,
  required String projectRoot,
  required InterchangeFormat format,
  required String? out,
  required bool highlight,
  required DiagnosticCollector diagnostics,
}) {
  diagnostics.ignore(
    config.ignoreDiagnostics,
    forKeys: config.ignoreDiagnosticsForKeys,
  );
  final catalog = TranslationCatalog.load(
    config: config,
    projectRoot: projectRoot,
    diagnostics: diagnostics,
  );
  _report(diagnostics.diagnostics, highlight: highlight);
  if (catalog == null || diagnostics.hasErrors) return _exitCodeDiagnostics;

  final result = TranslationExporter.export(catalog: catalog, format: format);
  if (result.files.isEmpty) {
    _report([
      Diagnostic.error(
        code: 'nothing_to_export',
        message:
            'The project has only its base locale "${catalog.base.tag}", and '
            'a ${format.name} file is a translation into another one.',
        details: 'Add a file for the new locale first, even with a single key.',
      ),
    ], highlight: highlight);
    return _exitCodeDiagnostics;
  }

  // csv is one file and the others are one per locale, so `--out` means a file in the
  // first case and a directory in the second. A path that is plainly the other
  // kind is refused rather than reinterpreted.
  final String directory;
  String? fileName;
  if (format == InterchangeFormat.csv) {
    final target = out ?? TranslationExporter.defaultCsvFileName;
    final isDirectory =
        Directory(target).existsSync() ||
        target.endsWith(p.separator) ||
        target.endsWith('/');
    directory = isDirectory ? target : (p.dirname(target));
    fileName = isDirectory ? null : p.basename(target);
  } else {
    final target = out ?? _defaultExportDirectory;
    if (File(target).existsSync()) {
      stderr.writeln(
        '"--out=$target" is a file, and "--format=${format.name}" writes one '
        'file per locale.',
      );
      stderr.writeln('Name a directory instead.');
      return _exitCodeUsage;
    }
    directory = target;
  }

  Directory(directory).createSync(recursive: true);
  for (final file in result.files) {
    // Normalized, so that a default `--out` prints `export.csv` rather than
    // `./export.csv`; the path in the report is one someone may paste back.
    final path = p.normalize(p.join(directory, fileName ?? file.name));
    File(path).writeAsStringSync(file.contents);
    stdout.writeln('wrote $path');
  }

  stdout.writeln(
    '${result.messageCount} message(s), '
    '${result.coverage.length} locale(s).',
  );

  if (result.omitted.isNotEmpty) {
    stdout.writeln('');
    stdout.writeln(
      'Left out, because ${format.name} cannot hold a control character they '
      'contain:',
    );
    for (final message in result.omitted) {
      stdout.writeln('  ${message.localeTag}  ${message.key}');
    }
  }

  final behind = result.coverage
      .where((locale) => locale.untranslated > 0)
      .toList(growable: false);
  if (behind.isEmpty) {
    if (result.omitted.isEmpty) stdout.writeln('Every locale is complete.');
    return 0;
  }
  final width = behind
      .map((locale) => locale.localeTag.length)
      .fold(0, (a, b) => a > b ? a : b);
  stdout.writeln('');
  stdout.writeln('Untranslated:');
  for (final locale in behind) {
    stdout.writeln(
      '  ${locale.localeTag.padRight(width)}  '
      '${locale.untranslated} of ${locale.total}',
    );
  }
  return 0;
}

/// The interchange format [file] is in, going by its extension.
InterchangeFormat? _formatOf(File file) =>
    InterchangeFormat.ofExtension(p.extension(file.path).replaceFirst('.', ''));

/// The format other than CSV that [content] seems to be in, or `null`.
///
/// Only for the advice about an extension that says nothing: a guess is good
/// enough to suggest and not to import by.
InterchangeFormat? _looksLike(String content) {
  final text = content.trimLeft();
  if (text.startsWith('<') && text.contains('<xliff')) {
    return InterchangeFormat.xliff;
  }
  if (RegExp(r'^msgid\s+"', multiLine: true).hasMatch(text)) {
    return InterchangeFormat.po;
  }
  if (text.startsWith('{')) return InterchangeFormat.arb;
  return null;
}

/// Puts what the translators sent back into the project's own files.
///
/// Writes nothing unless asked to. The plan is computed in full either way, so
/// the dry run is the same work as the real thing minus the last step rather
/// than a separate estimate of it.
int _import({
  required L10nPlusConfig config,
  required String projectRoot,
  required InterchangeFormat? format,
  required String from,
  required bool write,
  required bool highlight,
  required DiagnosticCollector diagnostics,
}) {
  diagnostics.ignore(
    config.ignoreDiagnostics,
    forKeys: config.ignoreDiagnosticsForKeys,
  );

  // Every stage adds to one collector, and only what is new since the last
  // stage is printed: reporting the whole list twice is how a report starts
  // saying everything twice.
  var reported = 0;
  void flush() {
    _report(
      diagnostics.diagnostics.skip(reported).toList(growable: false),
      highlight: highlight,
    );
    reported = diagnostics.diagnostics.length;
  }

  final isDirectory = Directory(from).existsSync();
  if (!isDirectory && !File(from).existsSync()) {
    _report([
      Diagnostic.error(
        code: 'invalid_interchange',
        message: 'Nothing to import: "$from" does not exist.',
        details: 'Point --from at the file or directory "export" produced.',
      ),
    ], highlight: highlight);
    return _exitCodeDiagnostics;
  }

  // An extension says what a file is, and a directory is whatever is in it.
  // Anything else is read as CSV, which is what a spreadsheet produces.
  final inside = isDirectory
      ? (Directory(from).listSync().whereType<File>().toList(growable: false)
          ..sort((a, b) => a.path.compareTo(b.path)))
      : [File(from)];
  final InterchangeFormat resolved;
  if (format != null) {
    resolved = format;
  } else if (isDirectory) {
    final present = {for (final file in inside) ?_formatOf(file)}
      ..remove(InterchangeFormat.csv);
    if (present.length > 1) {
      stderr.writeln(
        '"$from" holds ${present.map((format) => format.name).join(' and ')} '
        'files. Pass --format to say which to import.',
      );
      return _exitCodeUsage;
    }
    resolved = present.firstOrNull ?? InterchangeFormat.arb;
  } else {
    resolved = _formatOf(inside.single) ?? InterchangeFormat.csv;
  }

  final catalog = TranslationCatalog.load(
    config: config,
    projectRoot: projectRoot,
    diagnostics: diagnostics,
  );
  flush();
  if (catalog == null || diagnostics.hasErrors) return _exitCodeDiagnostics;

  if (resolved == InterchangeFormat.csv && isDirectory) {
    _report([
      Diagnostic.error(
        code: 'invalid_interchange',
        message: '"$from" is a directory, and csv is one file.',
        details:
            'Name the .csv file, or pass the --format of the files in the '
            'directory.',
      ),
    ], highlight: highlight);
    return _exitCodeDiagnostics;
  }

  final files = <({Uri uri, String content})>[];
  for (final file in inside) {
    if (isDirectory && _formatOf(file) != resolved) continue;
    try {
      files.add((uri: file.uri, content: file.readAsStringSync()));
    } on FileSystemException catch (error) {
      _report([unreadableFile(file.path, error)], highlight: highlight);
      return _exitCodeDiagnostics;
    }
  }
  if (files.isEmpty) {
    final extensions = format == null
        ? '.arb, .po or .xlf'
        : resolved.extensions.map((extension) => '.$extension').join(' or ');
    _report([
      Diagnostic.error(
        code: 'invalid_interchange',
        message: 'No $extensions file in "$from".',
      ),
    ], highlight: highlight);
    return _exitCodeDiagnostics;
  }

  if (format == null && !isDirectory && _formatOf(inside.single) == null) {
    final likely = _looksLike(files.single.content);
    if (likely != null) {
      _report([
        Diagnostic.error(
          code: 'invalid_interchange',
          message:
              'The extension of "$from" does not say what it is, and it looks '
              'like ${likely.name}.',
          details: 'Pass --format=${likely.name}.',
        ),
      ], highlight: highlight);
      return _exitCodeDiagnostics;
    }
  }

  final knownLocales = {for (final locale in catalog.locales) locale.tag};
  final baseTexts = {
    for (final entry in catalog.entries) entry.key: entry.baseText,
  };
  final bundle = switch (resolved) {
    InterchangeFormat.csv => InterchangeBundle.readCsv(
      content: files.single.content,
      uri: files.single.uri,
      diagnostics: diagnostics,
    ),
    InterchangeFormat.arb => InterchangeBundle.readArb(
      files: files,
      diagnostics: diagnostics,
    ),
    InterchangeFormat.po => InterchangeBundle.readPo(
      files: files,
      diagnostics: diagnostics,
      knownLocales: knownLocales,
      baseLocale: catalog.base.locale,
      baseTexts: baseTexts,
    ),
    InterchangeFormat.xliff => InterchangeBundle.readXliff(
      files: files,
      diagnostics: diagnostics,
      knownLocales: knownLocales,
      baseLocale: catalog.base.locale,
      baseTexts: baseTexts,
    ),
  };

  flush();
  if (bundle == null || diagnostics.hasErrors) return _exitCodeDiagnostics;

  final result = TranslationImporter.plan(
    catalog: catalog,
    bundle: bundle,
    diagnostics: diagnostics,
  );
  flush();
  if (result.hasErrors) return _exitCodeDiagnostics;

  for (final locale in result.locales) {
    if (locale.messages.isEmpty && locale.unchanged == 0) continue;
    stdout.writeln(
      '${locale.localeTag}: ${locale.added} added, ${locale.changed} changed, '
      '${locale.unchanged} unchanged.',
    );
    for (final message in locale.messages) {
      switch (message.change) {
        case ImportChange.added:
          stdout.writeln('  + ${message.key}  (${message.file})');
          stdout.writeln('      ${message.after}');
        case ImportChange.changed:
          stdout.writeln('  ~ ${message.key}  (${message.file})');
          stdout.writeln('      - ${message.before}');
          stdout.writeln('      + ${message.after}');
      }
    }
    stdout.writeln('');
  }

  if (result.unfinished.isNotEmpty) {
    stdout.writeln(
      'Not imported, because the file says they are unfinished: '
      '${result.unfinished.length}',
    );
    for (final entry in result.unfinished) {
      stdout.writeln(
        '  ${entry.localeTag}  ${entry.key}  (${entry.unfinished})',
      );
    }
    stdout.writeln('');
  }

  if (result.isEmpty) {
    // Counted, because entries may also have been skipped with a warning.
    final matching = result.locales.fold(0, (sum, l) => sum + l.unchanged);
    stdout.writeln(
      matching > 0
          ? 'Nothing to import: $matching translation(s) already match.'
          : 'Nothing to import: no translation here can be used.',
    );
    return 0;
  }

  if (!write) {
    stdout.writeln(
      'Dry run: ${result.writes.length} file(s) would change, and nothing '
      'was written.',
    );
    for (final pending in result.writes) {
      stdout.writeln('  would write ${pending.relativePath}');
    }
    stdout.writeln('Pass --write to apply it.');
    return 0;
  }

  for (final pending in result.writes) {
    File(pending.path).writeAsStringSync(pending.contents);
    stdout.writeln('wrote ${pending.relativePath}');
  }
  stdout.writeln(
    'Run "analyze" next: an import can write ICU the base locale disagrees '
    'with, and that is a build error rather than a bad string.',
  );
  return 0;
}

/// Regenerates on every change until interrupted.
///
/// Watches the translation directory and the project root — the first for the
/// files themselves, the second for `l10n_plus.yaml` and `pubspec.yaml`, both
/// of which change what generation produces. The output directory is never
/// watched: it is what this writes.
///
/// The configuration is re-read on every run, so editing it takes effect
/// without restarting.
Future<void> _watch({
  required String configPath,
  required bool configNamed,
  required L10nPlusConfig config,
  required bool highlight,
}) async {
  final configAbsolute = p.absolute(configPath);
  final root = p.dirname(configAbsolute);
  final input = Directory(p.join(root, config.inputDirectory));
  if (!input.existsSync()) {
    stderr.writeln(
      'Cannot watch "${config.inputDirectory}": the directory does not '
      'exist. Create it and start again.',
    );
    exit(_exitCodeDiagnostics);
  }

  // Editors save in bursts — a temporary file, a rename, a truncate — and a
  // save-and-format is two bursts. Waiting for quiet turns each of those into
  // one run instead of four.
  const quiet = Duration(milliseconds: 120);
  Timer? pending;
  var running = false;
  var again = false;

  void rebuild() {
    if (running) {
      // A change arrived mid-run; the run may have read a stale file.
      again = true;
      return;
    }
    running = true;
    stdout.writeln('');
    stdout.writeln('--- ${DateTime.now().toIso8601String()} ---');
    try {
      _runCommand(
        command: 'generate',
        configPath: configPath,
        configNamed: configNamed,
        highlight: highlight,
      );
    } finally {
      running = false;
    }
    if (again) {
      again = false;
      rebuild();
    }
  }

  void onEvent(FileSystemEvent event) {
    // Compared against the paths handed to `watch`, and never canonicalized:
    // `p.canonicalize` does not resolve symbolic links, so a project reached
    // through one — a temporary directory on macOS, for instance — would
    // compare `/var/…` against `/private/var/…` and match nothing.
    final path = event.path;
    final isTranslation = p.isWithin(input.path, path);
    final isProjectFile =
        p.equals(path, configAbsolute) ||
        p.basename(path) == 'pubspec.yaml' && p.equals(p.dirname(path), root);
    if (!isTranslation && !isProjectFile) return;
    pending?.cancel();
    pending = Timer(quiet, rebuild);
  }

  final subscriptions = [
    input.watch(recursive: true).listen(onEvent),
    // Not recursive: the root holds the two files that matter, and going
    // deeper would watch the generated output and rebuild on its own writes.
    Directory(root).watch().listen(onEvent),
  ];

  // Only now: "Watching" is a promise that a save from here on is seen, and
  // printed before the subscriptions it was a lie on Linux, where an edit made
  // the moment it appeared reached no watcher at all.
  stdout.writeln('');
  stdout.writeln(
    'Watching ${config.inputDirectory}/ and '
    '${File(configPath).existsSync() ? p.basename(configPath) : 'the project root, for a new ${p.basename(configPath)}'}. '
    'Ctrl-C to stop.',
  );

  // Nothing completes this; the process runs until it is interrupted.
  await Future.wait(subscriptions.map((s) => s.asFuture<void>()));
}

/// Per locale translation coverage, when there is anything to say.
///
/// "0 error(s), 18 warning(s)" does not answer "how far along is French",
/// which is the only question a partially translated project is asking. The
/// warnings each name a subtree; this counts messages.
void _reportCoverage(List<LocaleCoverage> coverage) {
  if (coverage.every((locale) => locale.isComplete)) return;
  final width = coverage
      .map((locale) => locale.locale.length)
      .fold(0, (a, b) => a > b ? a : b);
  stdout.writeln('');
  stdout.writeln('Translated:');
  for (final locale in coverage) {
    stdout.writeln(
      '  ${locale.locale.padRight(width)}  '
      '${locale.translated}/${locale.total}'
      '${locale.isComplete ? '' : '  '
                '(${locale.percent}%, ${locale.untranslated} untranslated)'}',
    );
  }
}

void _report(List<Diagnostic> diagnostics, {required bool highlight}) {
  for (final diagnostic in diagnostics) {
    final sink = diagnostic.severity == Severity.error ? stderr : stdout;
    sink
      ..writeln(diagnostic.format(highlight: highlight))
      ..writeln();
  }
}

String _summary(List<Diagnostic> diagnostics, {int ignored = 0}) {
  final errors = diagnostics.where((d) => d.severity == Severity.error).length;
  final warnings = diagnostics
      .where((d) => d.severity == Severity.warning)
      .length;
  if (errors == 0 && warnings == 0 && ignored == 0) return '';
  // The ignored count is always shown: a warning silenced by a config nobody
  // remembers writing is worse than the warning was.
  final suppressed = ignored == 0 ? '' : ' $ignored ignored.';
  return '$errors error(s), $warnings warning(s).$suppressed';
}

String _usage(ArgParser parser) => '''
Type safe localization code generation.

Usage: dart run l10n_plus_generator <command> [options]

Commands:
  init       Set a project up: add the runtime package, write
             translations/en.json when there are no translations yet,
             generate, and print what to put in main.dart.
  generate   Validate translations and write the generated Dart files.
  analyze    Validate translations only. Exits non-zero on any error.
  unused     Report translations no Dart source refers to. Names are matched
             as text, so a key is reported only when its member name appears
             nowhere at all. Exits non-zero when any are found.
  stats      Show how long the messages are in each locale, which translations
             outgrow the base text, and where the code uses each message.
             --key=<key> for one message, --out=stats.csv for all of them.
  export     Write every message out for a translator: the base locale's text,
             each locale's current translation, and what is missing.
  import     Read what "export" wrote and update the translation files, in the
             project's own formats and file layout. Prints what it would
             change and writes nothing until --write.
  check-overrides
             Validate runtime override bundles against this project: one
             file, or a directory of them as a release. Needs
             runtime_overrides: true, and exits non-zero on any problem.

Translator workflow:
  dart run l10n_plus_generator export                     one csv, all locales
  dart run l10n_plus_generator export --format=arb        one arb per locale
  dart run l10n_plus_generator export --out=hand_off.csv

  dart run l10n_plus_generator import --from=hand_off.csv          dry run
  dart run l10n_plus_generator import --from=hand_off.csv --write  apply
  dart run l10n_plus_generator import --from=from_tms/ --write

  A csv cell holds the message exactly as the file does, ICU and all, and an
  empty cell means "not translated" rather than "translate it to nothing". An
  arb export leaves an untranslated message out of the bundle, and carries the
  base text along as "source_text".

  "import" only ever changes a message's text. It adds keys a locale does not
  have yet, never deletes one, never touches a key the base locale does not
  define, and never rewrites a file beyond the characters that changed — so
  your key order, comments and indentation survive.

Runtime overrides:
  dart run l10n_plus_generator check-overrides --from=overrides_en.json
  dart run l10n_plus_generator check-overrides --from=overrides_en.json --stamp
  dart run l10n_plus_generator check-overrides --from=overrides/ --stamp

  A bundle is JSON, flat, keyed by the dotted translation key: a string for a
  message with one form, and one string per branch for a plural or a select.
  The locale comes from "@@locale", or from the file name.

    {
      "@@locale": "en",
      "auth.login.title": "Sign in",
      "wallet.transactions": {"=0": "Nothing yet", "one": "# payment",
                              "other": "# payments"}
    }

  An override is text and only text: {name} takes the value the generated code
  has already formatted, # the plural count, and {#0} the rendering of the
  message's first nested choice. Writing ICU in it is an error, because the
  plural rules and the number formats are compiled into the application and
  nothing at run time would read them.

  The check answers, with the project in hand: whether the key exists, whether
  the branch is one this locale can produce -- "few" is real in Russian and a
  mistake in English -- whether the placeholders are ones the message takes,
  and whether a rich message is being asked to be text.

  Those answers are about the project as it stands, and a bundle outlives a
  build: branches of a nested choice are addressed by position, so a message
  that gains a choice renumbers the ones after it while every name in an old
  bundle still exists. So a checked bundle carries the surface it was checked
  against, which --stamp writes:

    {"@@fingerprint": "6c1dd0a2f8e34b19", "@@locale": "en", ...}

  The generated AppLocale.en.installOverrides(bundle) passes this build's own
  and refuses any other, leaving the application on the text it compiled.

  A directory is read as one release: every .json in it, each for the locale
  it names, checked as a set. That scale answers three things a file at a time
  cannot -- which of the project's locales have no bundle, whether two files
  are for the same locale and so cannot both be the one that ships, and
  whether the set may be signed. --stamp on a directory validates every bundle
  before it writes any, because a release where some bundles carry a
  fingerprint and some do not is one where nothing on disk says which were
  checked.

Options:
${parser.usage}''';

/// Sets up the project in the current directory, and says what is left.
///
/// Run as `dart run l10n_plus_generator init`, so the generator is already a
/// dependency; what this adds is the rest. It writes no `l10n_plus.yaml`: the
/// one it would write is the one `generate` infers, and a file of defaults is
/// a file nobody can tell the deliberate lines of.
int _init({
  required String configPath,
  required bool configNamed,
  required bool highlight,
}) {
  final configFile = File(configPath);
  if (configNamed && !configFile.existsSync()) {
    // The same rule as every other command: a file asked for by name is a
    // file someone expects to be read.
    stderr.writeln('Configuration file "$configPath" not found.');
    return _exitCodeDiagnostics;
  }
  // Everything is relative to where the configuration is, or would be.
  final root = p.dirname(p.absolute(configPath));
  final pubspecFile = File(p.join(root, 'pubspec.yaml'));
  if (!pubspecFile.existsSync()) {
    stderr.writeln(
      'No pubspec.yaml in ${p.relative(root)}. Run init in the root of a '
      'Dart or Flutter project.',
    );
    return _exitCodeUsage;
  }
  final pubspec = readLeniently(pubspecFile);
  final flutter = dependsOnFlutter(pubspec);
  final runtime = flutter ? 'l10n_plus_flutter' : 'l10n_plus';

  if (!RegExp('^  $runtime:', multiLine: true).hasMatch(pubspec)) {
    // The dart running this one, never whatever `flutter` or `dart` is first
    // on the PATH: under FVM, or with two SDKs installed, that may be another
    // version, or nothing. A Flutter SDK's dart adds Flutter packages fine.
    stdout.writeln('Adding $runtime: dart pub add $runtime');
    // A generator compiled with `dart compile exe` is its own executable and
    // has no dart to point at: then the PATH is all there is.
    final executable = Platform.resolvedExecutable;
    // Newer SDKs run the VM as `dartvm` beside `dart`.
    final dart =
        const {
          'dart',
          'dartvm',
        }.contains(p.basenameWithoutExtension(executable))
        ? p.join(
            p.dirname(executable),
            Platform.isWindows ? 'dart.exe' : 'dart',
          )
        : 'dart';
    final ProcessResult added;
    try {
      added = Process.runSync(dart, [
        'pub',
        'add',
        runtime,
      ], workingDirectory: root);
    } on ProcessException catch (error) {
      stderr
        ..writeln('Could not run dart: ${error.message}')
        ..writeln('Add it yourself: dart pub add $runtime');
      return _exitCodeDiagnostics;
    }
    if (added.exitCode != 0) {
      stderr
        ..write(added.stdout)
        ..write(added.stderr)
        ..writeln('Add it yourself: dart pub add $runtime');
      return _exitCodeDiagnostics;
    }
  }

  // A sample only into a project with nothing that could be translations.
  // An existing translations/ directory is someone's, even when its layout
  // is one inference does not read: a file added to it would be read first
  // and hide theirs.
  var wroteSample = false;
  if (!configFile.existsSync() &&
      !Directory(p.join(root, 'translations')).existsSync() &&
      findInputDirectory(root) == null) {
    final sample = File(p.join(root, 'translations', 'en.json'));
    sample.parent.createSync(recursive: true);
    sample.writeAsStringSync('{\n  "hello": "Hello, {name}!"\n}\n');
    stdout.writeln('wrote translations/en.json');
    wroteSample = true;
  }

  final outcome = _runCommand(
    command: 'generate',
    configPath: configPath,
    configNamed: configNamed,
    highlight: highlight,
  );
  final config = outcome.config;
  if (outcome.exitCode != 0 || config == null) return outcome.exitCode;

  final className = config.className;
  final output = p.isAbsolute(config.outputDirectory)
      ? p.relative(config.outputDirectory, from: root)
      : p.normalize(config.outputDirectory);
  final inLib = p.equals(output, 'lib') || p.isWithin('lib', output);
  final package = RegExp(
    r'''^name:\s*["']?(\w+)''',
    multiLine: true,
  ).firstMatch(pubspec)?.group(1);
  // A package URI works from anywhere in the project, main.dart and bin/
  // alike. Outside lib there is none, so the import is relative, and the
  // snippet says relative to what.
  String import(String file) {
    final path = p.posix.joinAll(
      p.split(p.relative(p.join(output, file), from: 'lib')),
    );
    if (inLib && package != null) return "import 'package:$package/$path';";
    return "import '$path'; // relative to lib/";
  }

  final lowerClass = className[0].toLowerCase() + className.substring(1);
  final message = wroteSample ? "hello(name: 'Ann')" : '<your key>';
  final base = config.baseLocale;
  final locale = '${config.localeEnumName}.${localeMemberName(base)}';

  stdout.writeln('');
  if (config.flutter.enabled ?? flutter) {
    final getter = config.flutter.contextExtension;
    stdout.writeln('''
Done. In lib/main.dart:

  import 'package:l10n_plus_flutter/l10n_plus_flutter.dart';
  ${import(config.flutterOutputFileName)}

  // in main(), before runApp:
  final controller = create${className}Controller();

  // around MaterialApp:
  L10nScope(
    controller: controller,
    child: Builder(
      builder: (context) => MaterialApp(
        locale: context.${getter}Controller.locale.flutterLocale,
        supportedLocales: ${lowerClass}SupportedLocales,
        home: ...,
      ),
    ),
  )

  // anywhere below it:
  Text(context.$getter.$message)

While you edit translations:
  dart run l10n_plus_generator generate --watch''');
  } else {
    stdout.writeln('''
Done. In Dart code:

  ${import(config.outputFileName)}

  final t = $className.forLocale($locale);
  print(t.$message);

While you edit translations:
  dart run l10n_plus_generator generate --watch''');
  }
  return 0;
}
