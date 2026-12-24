import 'dart:convert';
import 'dart:io';

import 'package:l10n_plus/l10n_plus.dart';
import 'package:path/path.dart' as p;

import 'ast/translation_tree.dart';
import 'config.dart';
import 'diagnostic.dart';
import 'pipeline.dart';
import 'source/file_pattern.dart';
import 'source/source_parser.dart';
import 'text_files.dart';

/// Where translations usually live, in the order they are looked for.
///
/// `translations` is this package's own default and comes first. The rest are
/// what other tools taught projects to use: `assets/i18n` and
/// `assets/translations` from the runtime packages, `lib/l10n` from
/// `gen_l10n`.
const List<String> conventionalInputDirectories = [
  'translations',
  'assets/translations',
  'assets/i18n',
  'assets/l10n',
  'lib/l10n',
  'i18n',
  'l10n',
];

/// The pattern for a directory per locale: `en/common.json`, `en/auth.json`.
///
/// Each file becomes a namespace, the way i18next reads the same layout, so
/// the files need not repeat their own name inside.
const String _perLocalePattern = '{locale}/{namespace}';

/// A configuration worked out from the project, for a project with no
/// `l10n_plus.yaml`.
final class InferredConfig {
  /// Creates an inferred configuration.
  const InferredConfig(this.config, this.explanation);

  /// The configuration to generate with.
  final L10nPlusConfig config;

  /// One line saying what was decided and why, for the person who did not
  /// write a configuration and should know one was made up for them.
  final String explanation;
}

/// Works out a configuration from the files under [projectRoot].
///
/// Everything not decided here keeps the default a configuration file would
/// get by leaving the key out, so writing `l10n_plus.yaml` later changes only
/// what it names. Three things are decided:
///
/// * **the input directory**: the first of [conventionalInputDirectories]
///   that holds translations;
/// * **the file pattern**: the default, one file per locale, unless the files
///   sit in a directory per locale (`en/common.json`) or share a prefix in
///   front of the locale (`app_en.arb`, without `@@locale`);
/// * **the base locale**: the locale with the most messages. A translation
///   being started is the usual reason a locale has fewer, and it must not
///   become the base the moment its file appears. On a tie `en` wins when it
///   is among the tied; otherwise the error asks.
///
/// Returns `null`, with an error in [diagnostics], when any of these cannot
/// be decided.
InferredConfig? inferConfig(
  String projectRoot,
  DiagnosticCollector diagnostics,
) {
  final directory = findInputDirectory(projectRoot);
  if (directory == null) {
    diagnostics.add(
      Diagnostic.error(
        code: 'missing_config',
        message: 'No l10n_plus.yaml, and no translation files found.',
        details:
            'Looked for .json, .arb and .yaml files in '
            '${conventionalInputDirectories.join(', ')}.\n'
            'Create translations/en.json, or run:\n'
            '  dart run l10n_plus_generator init',
      ),
    );
    return null;
  }

  final layout = _layoutOf(p.join(projectRoot, directory))!;
  final counts = <String, int>{};
  final localesByTag = <String, L10nLocale>{};
  var allRead = true;
  for (final source in layout.sources) {
    final (L10nLocale, int)? count;
    try {
      count = _messagesIn(source);
    } on FileSystemException catch (error) {
      allRead = false;
      diagnostics.add(
        unreadableFile(p.relative(source.file.path, from: projectRoot), error),
      );
      continue;
    }
    if (count == null) continue;
    final (locale, messages) = count;
    final tag = locale.toFileTag();
    localesByTag[tag] = locale;
    counts[tag] = (counts[tag] ?? 0) + messages;
  }

  // The base locale is the one with the most messages, and a file that cannot
  // be read may be the one that has them.
  if (!allRead) return null;

  String yamlExample(String base) => [
    'input_directory: $directory',
    if (layout.pattern != null) 'file_pattern: "${layout.pattern}"',
    'base_locale: $base',
  ].map((line) => '  $line').join('\n');

  if (counts.isEmpty) {
    diagnostics.add(
      Diagnostic.error(
        code: 'missing_config',
        message:
            'No l10n_plus.yaml, and no file in "$directory" is named after '
            'a locale.',
        details:
            'Name the files after their locales (en.json), or say where the '
            'locale sits in l10n_plus.yaml in the project root, for example:\n'
            '${yamlExample('en')}\n'
            '  file_pattern: "app_{locale}"',
      ),
    );
    return null;
  }

  final most = counts.values.reduce((a, b) => a > b ? a : b);
  final leaders = [
    for (final entry in counts.entries)
      if (entry.value == most) entry.key,
  ]..sort();
  final String baseTag;
  final String why;
  if (counts.length == 1) {
    baseTag = leaders.single;
    why = 'it is the only one';
  } else if (leaders.length == 1) {
    baseTag = leaders.single;
    why = 'it has the most messages, $most';
  } else if (leaders.contains('en')) {
    baseTag = 'en';
    why = 'en, and no locale has more messages';
  } else {
    final found = counts.keys.toList()..sort();
    diagnostics.add(
      Diagnostic.error(
        code: 'missing_config',
        message:
            'No l10n_plus.yaml, and "$directory" has ${found.join(', ')}, '
            'with ${leaders.join(' and ')} tied at $most messages and no en '
            'among them: which is the base locale?',
        details: [
          'Say it in l10n_plus.yaml in the project root, for example:',
          yamlExample(leaders.first),
          if (layout.undeclaredArb)
            'An .arb file without "@@locale" is read by its whole name: '
                'add "@@locale": "en" to each, or set file_pattern.',
        ].join('\n'),
      ),
    );
    return null;
  }

  final base = localesByTag[baseTag]!;
  final config = L10nPlusConfig(
    inputDirectory: directory,
    filePattern: layout.pattern == null
        ? null
        : FilePattern.parse(layout.pattern!),
    baseLocale: base,
    fallbackLocale: base,
  );
  final how = layout.pattern == null
      ? ''
      : ' with file_pattern "${layout.pattern}" (${layout.patternReason})';
  return InferredConfig(
    config,
    'No l10n_plus.yaml: reading $directory/$how, base locale $baseTag '
    '($why). Write l10n_plus.yaml to change any of it.',
  );
}

/// The first of [conventionalInputDirectories] under [projectRoot] that holds
/// translations, laid out one file per locale or one directory per locale;
/// or `null`.
String? findInputDirectory(String projectRoot) {
  for (final directory in conventionalInputDirectories) {
    if (_layoutOf(p.join(projectRoot, directory)) != null) return directory;
  }
  return null;
}

/// One translation file, and the locale its path names, if it names one.
typedef _Source = ({
  File file,
  TranslationSourceParser parser,
  L10nLocale? hint,
});

/// How the files in a directory are laid out, and the files themselves.
final class _Layout {
  const _Layout(
    this.sources, {
    this.pattern,
    this.patternReason,
    this.undeclaredArb = false,
  });

  final List<_Source> sources;

  /// The file pattern to configure, or `null` for the default.
  final String? pattern;

  /// Why [pattern] was chosen, for the explanation.
  final String? patternReason;

  /// Whether an `.arb` file lacks `@@locale` and is read by its name.
  final bool undeclaredArb;
}

final Map<String, TranslationSourceParser> _parsers = {
  for (final parser in L10nPlusGenerator.defaultParsers)
    for (final extension in parser.extensions) extension: parser,
};

/// The parser for [file], matched exactly as generation matches it: by the
/// extension as written, so a file generation would skip is skipped here too.
TranslationSourceParser? _parserFor(String file) =>
    _parsers[p.extension(file).replaceFirst('.', '')];

List<File> _translationFilesIn(Directory directory) => [
  for (final entity in directory.listSync()..sort(_byPath))
    if (entity is File && _parserFor(entity.path) != null) entity,
];

int _byPath(FileSystemEntity a, FileSystemEntity b) => a.path.compareTo(b.path);

/// Reads the layout of [path], or returns `null` when it holds no
/// translations.
///
/// Files at the top level win over directories per locale: they are what the
/// default pattern reads, and a project that has both is better told about
/// the skipped ones by generation than guessed at here.
_Layout? _layoutOf(String path) {
  final directory = Directory(path);
  if (!directory.existsSync()) return null;

  final files = _translationFilesIn(directory);
  if (files.isNotEmpty) return _flatLayout(files);

  final sources = <_Source>[
    for (final entity in directory.listSync()..sort(_byPath))
      if (entity is Directory)
        if (L10nLocale.tryParse(p.basename(entity.path)) case final locale?)
          for (final file in _translationFilesIn(entity))
            (file: file, parser: _parserFor(file.path)!, hint: locale),
  ];
  if (sources.isEmpty) return null;
  return _Layout(
    sources,
    pattern: _perLocalePattern,
    patternReason: 'a directory per locale',
  );
}

/// One file per locale, named after it, perhaps behind a common prefix.
_Layout _flatLayout(List<File> files) {
  final undeclared = [
    for (final file in files)
      if (!_declaresLocale(file)) file,
  ];
  final prefix = _commonPrefix(
    [for (final file in undeclared) p.basenameWithoutExtension(file.path)],
    declared: [
      for (final file in files)
        if (!undeclared.contains(file)) p.basenameWithoutExtension(file.path),
    ],
  );
  final undeclaredArb = undeclared.any(
    (file) => p.extension(file.path) == '.arb',
  );

  L10nLocale? hintFor(File file) {
    final name = p.basenameWithoutExtension(file.path);
    if (prefix == null) return L10nLocale.tryParse(name);
    return name.startsWith(prefix)
        ? L10nLocale.tryParse(name.substring(prefix.length))
        : null;
  }

  return _Layout(
    [
      for (final file in files)
        (file: file, parser: _parserFor(file.path)!, hint: hintFor(file)),
    ],
    pattern: prefix == null ? null : '$prefix{locale}',
    patternReason: prefix == null
        ? null
        : 'every file name starts with "$prefix"',
    undeclaredArb: undeclaredArb && prefix == null,
  );
}

bool _declaresLocale(File file) {
  if (p.extension(file.path) != '.arb') return false;
  try {
    final document = jsonDecode(file.readAsStringSync());
    return document is Map && document['@@locale'] is String;
  } on FormatException {
    return false;
  } on FileSystemException {
    return false;
  }
}

/// The prefix every name in [names] puts in front of its locale, or `null`
/// when there is none.
///
/// `app_en` and `app_de` share `app_`, and `app_en` read whole is the locale
/// `app_EN`: a language `app` that nobody speaks. A prefix is taken only when
/// what follows it is a lowercase two letter language, and the part in front
/// is not a locale itself:
///
/// * `en_us`, `pt_br`, `zh_hant_tw`: `en`, `pt` and `zh_hant` are locales, so
///   what follows is their region. The search moves on, so `my_app_en` still
///   finds `my_app_`.
/// * `fil_ph`, `yue_hk`: `ph` and `hk` are no language.
/// * `ast_es`: three letters may be a language too, Asturian here. A three
///   letter stem counts as a prefix only in front of two names, which one
///   language with its region never is.
///
/// [declared] are the names of files that say their own locale, as ARB does
/// with `@@locale`. They need not fit, but one that does is a second name.
String? _commonPrefix(List<String> names, {List<String> declared = const []}) {
  if (names.isEmpty) return null;
  final first = names.first;
  for (var index = 0; index < first.length; index++) {
    if (first[index] != '_' && first[index] != '-') continue;
    final prefix = first.substring(0, index + 1);
    final stem = first.substring(0, index);
    if (_isLanguage(stem)) continue;
    bool fits(String name) {
      if (!name.startsWith(prefix)) return false;
      return _isLanguage(name.substring(prefix.length));
    }

    if (!names.every(fits)) continue;
    final count = {...names, ...declared.where(fits)}.length;
    if (RegExp(r'^[A-Za-z]{3}$').hasMatch(stem) && count < 2) continue;
    return prefix;
  }
  return null;
}

/// Whether [tag] is a locale whose language is a two letter code written in
/// lowercase: `en`, `pt_BR`, `zh_hant`; not `app`, `ui`, `US` or `ph`.
bool _isLanguage(String tag) =>
    _twoLetterLanguages.contains(tag.split(RegExp('[_-]')).first) &&
    L10nLocale.tryParse(tag) != null;

/// ISO 639-1: every two letter language code.
const Set<String> _twoLetterLanguages = {
  'aa',
  'ab',
  'ae',
  'af',
  'ak',
  'am',
  'an',
  'ar',
  'as',
  'av',
  'ay',
  'az',
  'ba',
  'be',
  'bg',
  'bh',
  'bi',
  'bm',
  'bn',
  'bo',
  'br',
  'bs',
  'ca',
  'ce',
  'ch',
  'co',
  'cr',
  'cs',
  'cu',
  'cv',
  'cy',
  'da',
  'de',
  'dv',
  'dz',
  'ee',
  'el',
  'en',
  'eo',
  'es',
  'et',
  'eu',
  'fa',
  'ff',
  'fi',
  'fj',
  'fo',
  'fr',
  'fy',
  'ga',
  'gd',
  'gl',
  'gn',
  'gu',
  'gv',
  'ha',
  'he',
  'hi',
  'ho',
  'hr',
  'ht',
  'hu',
  'hy',
  'hz',
  'ia',
  'id',
  'ie',
  'ig',
  'ii',
  'ik',
  'io',
  'is',
  'it',
  'iu',
  'ja',
  'jv',
  'ka',
  'kg',
  'ki',
  'kj',
  'kk',
  'kl',
  'km',
  'kn',
  'ko',
  'kr',
  'ks',
  'ku',
  'kv',
  'kw',
  'ky',
  'la',
  'lb',
  'lg',
  'li',
  'ln',
  'lo',
  'lt',
  'lu',
  'lv',
  'mg',
  'mh',
  'mi',
  'mk',
  'ml',
  'mn',
  'mr',
  'ms',
  'mt',
  'my',
  'na',
  'nb',
  'nd',
  'ne',
  'ng',
  'nl',
  'nn',
  'no',
  'nr',
  'nv',
  'ny',
  'oc',
  'oj',
  'om',
  'or',
  'os',
  'pa',
  'pi',
  'pl',
  'ps',
  'pt',
  'qu',
  'rm',
  'rn',
  'ro',
  'ru',
  'rw',
  'sa',
  'sc',
  'sd',
  'se',
  'sg',
  'si',
  'sk',
  'sl',
  'sm',
  'sn',
  'so',
  'sq',
  'sr',
  'ss',
  'st',
  'su',
  'sv',
  'sw',
  'ta',
  'te',
  'tg',
  'th',
  'ti',
  'tk',
  'tl',
  'tn',
  'to',
  'tr',
  'ts',
  'tt',
  'tw',
  'ty',
  'ug',
  'uk',
  'ur',
  'uz',
  've',
  'vi',
  'vo',
  'wa',
  'wo',
  'xh',
  'yi',
  'yo',
  'za',
  'zh',
  'zu',
};

/// The locale [source] turns out to be for, and how many messages it holds;
/// or `null` when nothing says which locale it is.
///
/// Read by the parser generation uses, so a plural or a list counts the way
/// the cross locale check will count it. A file that does not parse still
/// names its locale, with no messages: generation reports why, with a
/// position, and that is a better place than a guess here.
(L10nLocale, int)? _messagesIn(_Source source) {
  final ignored = DiagnosticCollector();
  final document = source.parser.parse(
    content: source.file.readAsStringSync(),
    uri: source.file.uri,
    localeHint: source.hint,
    diagnostics: ignored,
  );
  if (document != null) return (document.locale, messageCount(document.root));
  if (source.hint case final hint?) return (hint, 0);
  return null;
}
