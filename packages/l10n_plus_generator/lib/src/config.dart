import 'package:l10n_plus/l10n_plus.dart';
import 'package:path/path.dart' as p;
import 'package:source_span/source_span.dart';
import 'package:yaml/yaml.dart';

import 'diagnostic.dart';
import 'nearest_key.dart';
import 'source/file_pattern.dart';
import 'model/dart_identifiers.dart';

/// What to do with a key a locale has and the base locale does not.
enum ExtraKeys {
  /// Fail the build. The default.
  error,

  /// Report it and leave the key out of generation.
  warn,
}

/// Flutter specific generation options.
final class FlutterConfig {
  /// Creates Flutter options.
  const FlutterConfig({this.enabled, this.contextExtension = 'l10n'});

  /// Whether to emit the Flutter glue file.
  ///
  /// `null`, the default, leaves it to the project: the glue is generated when
  /// `pubspec.yaml` depends on `flutter`, and when there is no pubspec to
  /// read. A Dart project then needs no line to turn it off.
  final bool? enabled;

  /// Name of the `BuildContext` getter, e.g. `l10n` for `context.l10n`.
  final String contextExtension;
}

/// Everything `generate` and `analyze` need to know.
final class L10nPlusConfig {
  /// Creates a configuration.
  L10nPlusConfig({
    this.inputDirectory = 'translations',
    this.outputDirectory = 'lib/generated',
    required this.baseLocale,
    required this.fallbackLocale,
    this.className = 'AppLocalizations',
    this.localeEnumName = 'AppLocale',
    this.formatPluralNumbers = false,
    this.filePattern,
    this.filePerLocale = false,
    this.deferredLocales = false,
    this.dynamicKeys = const [],
    this.interfaces = const {},
    this.fillMissingFromBase = false,
    this.runtimeOverrides = false,
    bool bidiIsolation = false,
    BidiIsolation? bidiIsolationMode,
    this.extraKeys = ExtraKeys.error,
    this.ignoreDiagnostics = const {},
    this.ignoreDiagnosticsForKeys = const [],
    this.globalTranslations = false,
    this.globalGetter,
    this.flutter = const FlutterConfig(),
  }) : assert(
         !bidiIsolation || bidiIsolationMode == null,
         'Pass bidiIsolation or bidiIsolationMode, not both.',
       ),
       bidiIsolationMode =
           bidiIsolationMode ??
           (bidiIsolation ? BidiIsolation.all : BidiIsolation.none);

  /// Default configuration file name, relative to the project root.
  static const String defaultFileName = 'l10n_plus.yaml';

  /// Directory holding the translation files.
  final String inputDirectory;

  /// Directory the generated files are written to.
  final String outputDirectory;

  /// Locale that defines the generated API.
  final L10nLocale baseLocale;

  /// Locale used at run time when nothing matches.
  final L10nLocale fallbackLocale;

  /// Name of the generated root class.
  final String className;

  /// Name of the generated locale enum.
  final String localeEnumName;

  /// Whether `#` inside a plural is rendered through the locale's
  /// `NumberFormat` instead of interpolating the raw number.
  ///
  /// Off by default: honouring ICU here pulls `package:intl` into every
  /// project that writes a plural, which is most of them. Turning it on is a
  /// per project choice, and changes the output of existing messages.
  final bool formatPluralNumbers;

  /// Where the locale sits in a translation file's path, when the project
  /// said. `null` means it did not.
  ///
  /// Also decides how many files a locale may have: `{locale}` gives one file
  /// per locale, `*/{locale}` lets a locale be spread over a directory. Files
  /// of one locale are merged; a file name never reaches the generated API.
  ///
  /// The distinction from [pathPattern] matters for diagnostics: a configured
  /// pattern is a claim about the layout, so a file disagreeing with it is
  /// worth reporting. The default is a fallback and claims nothing — under it
  /// `app_en.arb` "matches" as the locale `app_EN`, and `@@locale` quietly
  /// corrects it, which is what makes a `gen_l10n` bundle work unedited.
  final FilePattern? filePattern;

  /// The pattern to match paths with, configured or default.
  FilePattern get pathPattern => filePattern ?? FilePattern.fallback;

  /// Whether a key missing from a locale falls back to the base locale.
  ///
  /// Off by default: an incomplete locale is normally a mistake. On, it is a
  /// warning instead of an error and the message renders exactly as the base
  /// locale renders it — same text, same plural rules, same formatting —
  /// because a half translated message would be stranger than an untranslated
  /// one. Teams whose translations arrive after the code need this.
  final bool fillMissingFromBase;

  /// Whether every message body consults [L10nOverrides] before returning
  /// its literal.
  ///
  /// Off by default, and off costs nothing: with it off the generated file is
  /// byte for byte what it was, which is the only way to offer a runtime path
  /// in a library whose argument is that there is no runtime path.
  ///
  /// On, a message can be reworded without a release — but only reworded. The
  /// plural category is still chosen by the compiled CLDR rules and every
  /// argument is still formatted by `package:intl`, so an override carries the
  /// text of one branch and nothing else. Validate a bundle with
  /// `check-overrides`, which reads the slots this emitted.
  final bool runtimeOverrides;

  /// Whether an interpolated value is wrapped in Unicode bidi isolates.
  ///
  /// Off by default, because it puts two invisible characters into most
  /// generated strings and a test comparing a rendered string to a literal
  /// would start failing. On, every placeholder that sits in text is emitted
  /// between U+2068 FIRST STRONG ISOLATE and U+2069 POP DIRECTIONAL ISOLATE,
  /// so the value cannot be reordered against the words around it.
  ///
  /// What it prevents is not theoretical. In a Hebrew sentence, a value that
  /// ends in a full stop renders with the stop on the wrong side of it, a
  /// value that begins with digits renders back to front, and `-5%` renders
  /// as `5%-`. Measured in `packages/l10n_plus_flutter/test/`, which lays the
  /// strings out and reads the positions back.
  ///
  /// Two characters in a string literal, so nothing is computed at run time
  /// and the direction of the value is still decided where it has to be — by
  /// the text itself, as it is laid out.
  final BidiIsolation bidiIsolationMode;

  /// Whether any locale isolates interpolated values: [bidiIsolationMode] is
  /// anything but [BidiIsolation.none].
  bool get bidiIsolation => bidiIsolationMode != BidiIsolation.none;

  /// Whether each locale gets its own generated file.
  ///
  /// Off by default. On, the library is split into a shared file holding the
  /// enums and interfaces and one `part` per locale, so editing a Russian
  /// string rewrites only the Russian file. The import an application writes
  /// is unchanged either way.
  final bool filePerLocale;

  /// Whether every locale but the fallback is loaded on demand.
  ///
  /// Off by default. On, each locale becomes a Dart library of its own behind
  /// a deferred import, which a web build compiles into a chunk of its own —
  /// so an application downloads the languages it shows rather than all of
  /// them. Requires [filePerLocale], because a deferred import needs a
  /// library and [filePerLocale]'s files are `part`s of one.
  ///
  /// The fallback locale is never deferred: something has to be renderable
  /// before anything has loaded, and reading an unloaded locale gives the
  /// fallback rather than throwing.
  final bool deferredLocales;

  /// Namespaces whose messages can be reached by a string.
  ///
  /// Empty by default. Each entry is a dotted namespace path; the generator
  /// emits one enum per entry, with a value per message in that subtree, and a
  /// total lookup on the namespace. A string becomes a key through
  /// `tryParse`, which is the one place it can fail and the one place a check
  /// belongs.
  ///
  /// Per namespace rather than for the whole project, because the case this
  /// exists for is always one subtree — error codes, country names, a block of
  /// copy the server chooses — and because making every message reachable
  /// from a string would both undo the type checking this library is for and
  /// stop the compiler dropping the messages an application never reads.
  final List<String> dynamicKeys;

  /// Namespaces that share a generated supertype, by the type's name.
  ///
  /// A value is one path or a list of them, and a path segment may be `*` to
  /// mean every child at that level — `a.b.*` is every namespace under `a.b`,
  /// `a.*.b` is the `b` of each. The members
  /// have to match exactly, which is the whole point: the alternative is a
  /// supertype whose divergent members are nullable, and a `null` at the
  /// screen that read one is the class of mistake this library exists to move
  /// to build time.
  ///
  /// In the configuration rather than a key suffix because it changes nothing
  /// about the data. `(rich)` and `(map)` tell a translator what a value *is*;
  /// a Dart type name tells them nothing, and the translation file is their
  /// file. The cost is a second place that can go stale, which is why a path
  /// matching no namespace is an error with the nearest one offered.
  final Map<String, List<String>> interfaces;

  /// What to do with a key a locale has and the base locale does not.
  ///
  /// An error by default: the base locale is the API contract, and a key
  /// nothing generated can reach is usually a typo. [ExtraKeys.warn] is for
  /// teams whose translations arrive through a TMS, where a key removed from
  /// the base locale keeps coming back from the translators for a while and
  /// nobody can build in the meantime.
  final ExtraKeys extraKeys;

  /// Warning codes this project does not want reported.
  ///
  /// A project of three thousand keys in ten locales can produce two thousand
  /// `missing_plural_category` warnings, all of them saying the same true
  /// thing about a decision the team already made. Without a way to turn them
  /// off the report gets ignored wholesale, which costs more than the warning
  /// was worth.
  ///
  /// Only warnings are ever dropped. A code that is an error here stays an
  /// error, whatever the list says.
  final Set<String> ignoreDiagnostics;

  /// `ignore_diagnostics` entries that name keys, and optionally locales.
  ///
  /// For the one message where a warning is a decision — a Russian plural
  /// whose `few` and `many` read exactly as `other` — without silencing the
  /// code for every message where it is still a mistake.
  final List<KeyedIgnore> ignoreDiagnosticsForKeys;

  /// Whether the root class gets `current`, the translations of the active
  /// locale without a `BuildContext`.
  ///
  /// Off by default, and off the output is byte for byte what it was. On, the
  /// generated controller factory installs its locale in the cell `current`
  /// reads, so the two cannot disagree. Opt in because it is a snapshot, not a
  /// subscription: a string read from it and stored keeps the language it was
  /// read in, which is the class of mistake this library otherwise moves to
  /// build time.
  final bool globalTranslations;

  /// Name of a top level getter for [className]`.current`, or `null`.
  ///
  /// Needs [globalTranslations]. A one letter name at the top of a library is
  /// a decision about the project's namespace — `final t = ...` is a common
  /// local, and this package's own examples write it — so the project names
  /// it, if it wants one at all.
  final String? globalGetter;

  /// Flutter options.
  final FlutterConfig flutter;

  /// File name of the core generated library.
  String get outputFileName => '${_snakeCase(className)}.g.dart';

  /// File name of the generated Flutter glue.
  String get flutterOutputFileName => '${_snakeCase(className)}_flutter.g.dart';

  /// File name of the `part` holding [localeTag]'s translations.
  String localeOutputFileName(String localeTag) =>
      '${_snakeCase(className)}_$localeTag.g.dart';

  /// Parses [content] of a config file located at [uri].
  ///
  /// Returns `null` when the configuration is unusable.
  static L10nPlusConfig? parse(
    String content, {
    required Uri uri,
    required DiagnosticCollector diagnostics,
  }) {
    final YamlNode document;
    try {
      document = loadYamlNode(content, sourceUrl: uri);
    } on YamlException catch (error) {
      diagnostics.add(
        Diagnostic.error(
          code: 'invalid_config',
          message: 'Could not parse the configuration: ${error.message}.',
          span: error.span,
        ),
      );
      return null;
    }

    if (document is! YamlMap) {
      diagnostics.add(
        Diagnostic.error(
          code: 'invalid_config',
          message: 'The configuration must be a YAML map.',
          span: document.span,
        ),
      );
      return null;
    }

    const knownKeys = {
      'input_directory',
      'output_directory',
      'base_locale',
      'fallback_locale',
      'class_name',
      'locale_enum_name',
      'format_plural_numbers',
      'file_pattern',
      'deferred_locales',
      'dynamic_keys',
      'interfaces',
      'file_per_locale',
      'fill_missing_from_base',
      'runtime_overrides',
      'bidi_isolation',
      'extra_keys',
      'ignore_diagnostics',
      'global_translations',
      'global_getter',
      'flutter',
    };
    for (final key in document.keys) {
      if (knownKeys.contains(key)) continue;
      final nearest = NearestKey.of('$key', knownKeys);
      diagnostics.add(
        Diagnostic.warning(
          code: 'unknown_config_key',
          message: 'Unknown configuration key "$key".',
          span: document.nodes[key]?.span ?? document.span,
          details:
              '${nearest == null ? '' : 'Did you mean "$nearest"?\n'}'
              'Known keys: ${(knownKeys.toList()..sort()).join(', ')}.',
        ),
      );
    }

    final baseLocale = _locale(
      document,
      'base_locale',
      diagnostics,
      required: true,
    );
    if (baseLocale == null) return null;

    final fallbackLocale =
        _locale(document, 'fallback_locale', diagnostics) ?? baseLocale;

    final flutterNode = document['flutter'];
    var flutter = const FlutterConfig();
    if (flutterNode is YamlMap) {
      flutter = FlutterConfig(
        enabled: _bool(flutterNode, 'enabled', diagnostics),
        contextExtension:
            _string(flutterNode, 'context_extension', diagnostics) ?? 'l10n',
      );
    } else if (flutterNode != null) {
      diagnostics.add(
        Diagnostic.warning(
          code: 'invalid_config',
          message: 'The "flutter" key must be a map. Using defaults.',
          span: document.nodes['flutter']?.span ?? document.span,
        ),
      );
    }

    final className =
        _string(document, 'class_name', diagnostics) ?? 'AppLocalizations';
    final localeEnumName =
        _string(document, 'locale_enum_name', diagnostics) ?? 'AppLocale';

    for (final entry in {
      'class_name': className,
      'locale_enum_name': localeEnumName,
    }.entries) {
      if (DartIdentifiers.upperCamel(entry.value) != entry.value) {
        diagnostics.add(
          Diagnostic.warning(
            code: 'invalid_config',
            message:
                '"${entry.key}" should be an upper camel case Dart class name.',
            span: document.nodes[entry.key]?.span ?? document.span,
          ),
        );
      }
    }

    final globalTranslations =
        _bool(document, 'global_translations', diagnostics) ?? false;
    final globalGetter = _string(document, 'global_getter', diagnostics);
    if (globalGetter != null && !globalTranslations) {
      diagnostics.add(
        Diagnostic.error(
          code: 'invalid_config',
          message: '"global_getter" needs "global_translations" as well.',
          span: document.nodes['global_getter']?.span ?? document.span,
          details:
              'The getter reads AppLocalizations.current, which exists only '
              'with "global_translations" on. Add it:\n'
              '  global_translations: true\n'
              '  global_getter: $globalGetter',
        ),
      );
      return null;
    }
    if (globalGetter != null && !_isGlobalGetter(globalGetter, className)) {
      diagnostics.add(
        Diagnostic.error(
          code: 'invalid_config',
          message:
              '"global_getter" cannot be "$globalGetter": it must be a '
              'lower camel case Dart name that nothing else generated uses.',
          span: document.nodes['global_getter']?.span ?? document.span,
          details:
              'It becomes a top level getter, so a reserved word or a name '
              'like "initialize${className}Formatting" would not compile. '
              'For example:\n'
              '  global_getter: t',
        ),
      );
      return null;
    }

    final filePerLocale =
        _bool(document, 'file_per_locale', diagnostics) ?? false;
    final deferredLocales =
        _bool(document, 'deferred_locales', diagnostics) ?? false;
    if (deferredLocales && !filePerLocale) {
      // Not defaulted for them: a deferred import needs a library, and
      // `file_per_locale` decides whether the locales *are* libraries or
      // `part`s of one. Turning the layout key on from under the loading key
      // would change which files the project generates without the project
      // having said so, and the generated file names are in a repository.
      diagnostics.add(
        Diagnostic.error(
          code: 'invalid_config',
          message: '"deferred_locales" needs "file_per_locale" as well.',
          span: document.nodes['deferred_locales']?.span ?? document.span,
          details:
              'A deferred import loads a library, and with "file_per_locale" '
              'off every locale is part of one. Add it:\n'
              '  file_per_locale: true\n'
              '  deferred_locales: true',
        ),
      );
      return null;
    }

    final ignored = _ignoreDiagnostics(document, diagnostics);
    return L10nPlusConfig(
      inputDirectory:
          _string(document, 'input_directory', diagnostics) ?? 'translations',
      outputDirectory:
          _string(document, 'output_directory', diagnostics) ?? 'lib/generated',
      baseLocale: baseLocale,
      fallbackLocale: fallbackLocale,
      className: className,
      localeEnumName: localeEnumName,
      formatPluralNumbers:
          _bool(document, 'format_plural_numbers', diagnostics) ?? false,
      filePattern: _filePattern(document, diagnostics),
      filePerLocale: filePerLocale,
      deferredLocales: deferredLocales,
      dynamicKeys: _dynamicKeys(document, diagnostics),
      interfaces: _interfaces(document, diagnostics),
      fillMissingFromBase:
          _bool(document, 'fill_missing_from_base', diagnostics) ?? false,
      runtimeOverrides:
          _bool(document, 'runtime_overrides', diagnostics) ?? false,
      bidiIsolationMode: _bidiIsolation(document, diagnostics),
      extraKeys: _extraKeys(document, diagnostics),
      ignoreDiagnostics: ignored.codes,
      ignoreDiagnosticsForKeys: ignored.keyed,
      globalTranslations: globalTranslations,
      globalGetter: globalGetter,
      flutter: flutter,
    );
  }

  /// Whether [name] can be the `global_getter` of a library whose class is
  /// [className]: an identifier that survives [DartIdentifiers.lowerCamel]
  /// unchanged, and not one of the top level names the emitters write.
  static bool _isGlobalGetter(String name, String className) {
    if (name.isEmpty || DartIdentifiers.lowerCamel(name) != name) return false;
    final lowerClass = className.isEmpty
        ? className
        : className[0].toLowerCase() + className.substring(1);
    return !{
      'initialize${className}Formatting',
      'create${className}Controller',
      '${lowerClass}SupportedLocales',
    }.contains(name);
  }

  /// Reads `dynamic_keys`, dropping entries that cannot be a namespace path.
  ///
  /// Whether the path *exists* is not decided here: this file has never seen a
  /// translation. The model builder answers that, where the namespaces are.
  static List<String> _dynamicKeys(
    YamlMap map,
    DiagnosticCollector diagnostics,
  ) {
    final node = map['dynamic_keys'];
    if (node == null) return const [];
    final span = map.nodes['dynamic_keys']?.span ?? map.span;
    if (node is! YamlList) {
      diagnostics.add(
        Diagnostic.warning(
          code: 'invalid_config',
          message: '"dynamic_keys" must be a list of namespace paths.',
          span: span,
          details:
              'For example:\n'
              '  dynamic_keys: [errors, catalog.countries]',
        ),
      );
      return const [];
    }

    final paths = <String>[];
    for (final entry in node.nodes) {
      final value = entry.value;
      if (value is! String || value.isEmpty) {
        diagnostics.add(
          Diagnostic.warning(
            code: 'invalid_config',
            message:
                '"dynamic_keys" entries must be dotted namespace paths, not '
                '"$value".',
            span: entry.span,
          ),
        );
        continue;
      }
      if (paths.contains(value)) {
        diagnostics.add(
          Diagnostic.warning(
            code: 'invalid_config',
            message: '"dynamic_keys" names "$value" twice.',
            span: entry.span,
          ),
        );
        continue;
      }
      paths.add(value);
    }
    return paths;
  }

  /// A name that can be a generated type: upper camel case, nothing else.
  ///
  /// Every Dart reserved word is lower case, so requiring a capital first
  /// letter is also what keeps `class` or `for` out.
  static final RegExp _typeName = RegExp(r'^[A-Z][A-Za-z0-9_]*$');

  /// A dotted path whose segments may be `*`, standing for every child.
  ///
  /// `a.b` is one namespace, `a.b.*` is every namespace under it, and
  /// `a.*.b` is the `b` of every namespace under `a` — which is what names a
  /// nested member of a whole set in one line, so adding a sibling stays a
  /// change to a translation file.
  static final RegExp _interfacePath = RegExp(
    r'^(\*|[^.*\s]+)(\.(\*|[^.*\s]+))*$',
  );

  /// Reads `interfaces`, dropping entries that cannot name a type or a path.
  ///
  /// Whether a path *exists* is not decided here, as with `dynamic_keys`:
  /// this file has never seen a translation.
  static Map<String, List<String>> _interfaces(
    YamlMap map,
    DiagnosticCollector diagnostics,
  ) {
    final node = map['interfaces'];
    if (node == null) return const {};
    final span = map.nodes['interfaces']?.span ?? map.span;
    if (node is! YamlMap) {
      diagnostics.add(
        Diagnostic.warning(
          code: 'invalid_config',
          message: '"interfaces" must be a map of type name to path.',
          span: span,
          details:
              'For example:\n'
              '  interfaces:\n'
              '    ChangeData: onboarding.whatsNew.*',
        ),
      );
      return const {};
    }

    final interfaces = <String, List<String>>{};
    for (final entry in node.nodes.entries) {
      final name = entry.key.value;
      final nameSpan = (entry.key as YamlNode).span;
      if (name is! String || !_typeName.hasMatch(name)) {
        diagnostics.add(
          Diagnostic.warning(
            code: 'invalid_config',
            message: '"interfaces" names "$name", which cannot be a Dart type.',
            span: nameSpan,
            details:
                'The key is the name of the generated supertype, so it is '
                'upper camel case: ChangeData, OnboardingPage.',
          ),
        );
        continue;
      }

      final value = entry.value;
      final List<YamlNode> entries;
      if (value is YamlList) {
        entries = value.nodes.toList();
      } else if (value.value is String) {
        entries = [value];
      } else {
        diagnostics.add(
          Diagnostic.warning(
            code: 'invalid_config',
            message:
                '"$name" must be a namespace path or a list of them, not '
                '"${value.value}".',
            span: value.span,
            details:
                'For example:\n'
                '  $name: onboarding.whatsNew.*\n'
                'or:\n'
                '  $name:\n'
                '    - onboarding.firstPage\n'
                '    - help.page',
          ),
        );
        continue;
      }

      final paths = <String>[];
      for (final path in entries) {
        final text = path.value;
        if (text is! String || !_interfacePath.hasMatch(text)) {
          diagnostics.add(
            Diagnostic.warning(
              code: 'invalid_config',
              message: '"$name" names "$text", which is not a namespace path.',
              span: path.span,
              details:
                  'A path is dotted keys, where a segment may be "*" to mean '
                  'every child at that level: "a.b" is one namespace, "a.b.*" '
                  'is every namespace under it, and "a.*.b" is the "b" of '
                  'each.',
            ),
          );
          continue;
        }
        if (paths.contains(text)) {
          diagnostics.add(
            Diagnostic.warning(
              code: 'invalid_config',
              message: '"$name" names "$text" twice.',
              span: path.span,
            ),
          );
          continue;
        }
        paths.add(text);
      }
      if (paths.isEmpty) continue;
      interfaces[name] = paths;
    }
    return interfaces;
  }

  /// Reads `ignore_diagnostics`, dropping entries that cannot mean anything.
  ///
  /// A misspelled code and a code that always stops the build are both
  /// reported rather than accepted: silently keeping either would leave the
  /// project believing a warning is off when it is not.
  static ({Set<String> codes, List<KeyedIgnore> keyed}) _ignoreDiagnostics(
    YamlMap map,
    DiagnosticCollector diagnostics,
  ) {
    const none = (codes: <String>{}, keyed: <KeyedIgnore>[]);
    final node = map['ignore_diagnostics'];
    if (node == null) return none;
    final span = map.nodes['ignore_diagnostics']?.span ?? map.span;
    if (node is! YamlList) {
      diagnostics.add(
        Diagnostic.warning(
          code: 'invalid_config',
          message: '"ignore_diagnostics" must be a list of diagnostic codes.',
          span: span,
          details:
              'For example:\n'
              '  ignore_diagnostics: [missing_plural_category]',
        ),
      );
      return none;
    }

    final codes = <String>{};
    final keyed = <KeyedIgnore>[];
    for (final entry in node.nodes) {
      final value = entry.value;
      if (value is YamlMap) {
        final parsed = _keyedIgnore(value, entry.span, diagnostics);
        if (parsed != null) keyed.add(parsed);
        continue;
      }
      if (value is! String) {
        diagnostics.add(
          Diagnostic.warning(
            code: 'invalid_config',
            message:
                '"ignore_diagnostics" entries must be codes or maps with '
                '"code" and "keys", not "$value".',
            span: entry.span,
          ),
        );
        continue;
      }
      if (DiagnosticCodes.suppressible.contains(value)) {
        codes.add(value);
        continue;
      }
      diagnostics.add(
        Diagnostic.warning(
          code: 'invalid_config',
          message: DiagnosticCodes.alwaysErrors.contains(value)
              ? 'Diagnostic "$value" is an error and cannot be ignored.'
              : 'Unknown diagnostic code "$value".',
          span: entry.span,
          details: DiagnosticCodes.alwaysErrors.contains(value)
              ? 'An error stops generation, so hiding it would hide the '
                    'reason the build failed. Fix the translation, or change '
                    'the option that makes it an error.'
              : 'Nothing reports "$value", so this entry silences nothing.\n'
                    'Ignorable codes:\n'
                    '${_wrap(DiagnosticCodes.suppressible)}',
        ),
      );
    }
    return (codes: codes, keyed: keyed);
  }

  /// The fields an `ignore_diagnostics` map entry may have.
  static const Set<String> _keyedIgnoreFields = {'code', 'keys', 'locales'};

  /// One `ignore_diagnostics` entry of the form
  /// `{code: missing_plural_category, keys: [a.b], locales: [ru]}`.
  ///
  /// Every mistake in it is reported and the entry dropped, never half
  /// applied: an entry read as broader than it was written would silence
  /// warnings the project did not mean to.
  static KeyedIgnore? _keyedIgnore(
    YamlMap map,
    SourceSpan span,
    DiagnosticCollector diagnostics,
  ) {
    void invalid({required String message, SourceSpan? at}) => diagnostics.add(
      Diagnostic.warning(
        code: 'invalid_config',
        message: message,
        span: at ?? span,
        details:
            'For example:\n'
            '  ignore_diagnostics:\n'
            '    - code: missing_plural_category\n'
            '      keys: [cards.byCount]\n'
            '      locales: [ru]  # optional, every locale without it',
      ),
    );

    for (final key in map.keys) {
      if (!_keyedIgnoreFields.contains(key)) {
        invalid(
          message:
              'Unknown field "$key" in an "ignore_diagnostics" entry; expected '
              'code, keys and optionally locales.',
          at: map.nodes[key]?.span,
        );
        return null;
      }
    }

    final code = map['code'];
    if (code is! String) {
      invalid(message: 'An "ignore_diagnostics" entry needs a "code".');
      return null;
    }
    if (!DiagnosticCodes.suppressible.contains(code)) {
      invalid(
        message: DiagnosticCodes.alwaysErrors.contains(code)
            ? 'Diagnostic "$code" is an error and cannot be ignored.'
            : 'Unknown diagnostic code "$code".',
        at: map.nodes['code']?.span,
      );
      return null;
    }

    final keys = _stringList(map['keys']);
    if (keys == null || keys.isEmpty) {
      invalid(
        message:
            'An "ignore_diagnostics" entry with a code needs "keys", a list '
            'of full dotted keys. To ignore "$code" everywhere, list the code '
            'alone.',
        at: map.nodes['keys']?.span,
      );
      return null;
    }

    final locales = <L10nLocale>{};
    final localesNode = map.nodes['locales'];
    if (localesNode != null) {
      final tags = _stringList(localesNode.value);
      if (tags == null || tags.isEmpty) {
        invalid(
          message: '"locales" must be a list of locale tags.',
          at: localesNode.span,
        );
        return null;
      }
      for (final tag in tags) {
        final locale = L10nLocale.tryParse(tag);
        if (locale == null) {
          invalid(message: '"$tag" is not a locale tag.', at: localesNode.span);
          return null;
        }
        locales.add(locale);
      }
    }

    return KeyedIgnore(code, keys: keys.toSet(), locales: locales, span: span);
  }

  /// [value] as a list of strings, or `null` when it is anything else.
  static List<String>? _stringList(Object? value) {
    if (value is! YamlList) return null;
    final strings = <String>[];
    for (final item in value) {
      if (item is! String) return null;
      strings.add(item);
    }
    return strings;
  }

  /// Renders [codes] sorted, two per line, for a diagnostic's details.
  static String _wrap(Set<String> codes) {
    final sorted = codes.toList()..sort();
    final lines = <String>[];
    for (var i = 0; i < sorted.length; i += 2) {
      lines.add('  ${sorted.skip(i).take(2).join(', ')}');
    }
    return lines.join('\n');
  }

  /// Reads `extra_keys`, keeping the strict default when it cannot be read.
  ///
  /// An option the generator does not understand must never be the reason a
  /// build got looser than the project asked for.
  static ExtraKeys _extraKeys(YamlMap map, DiagnosticCollector diagnostics) {
    final node = map['extra_keys'];
    if (node == null) return ExtraKeys.error;
    final span = map.nodes['extra_keys']?.span ?? map.span;
    for (final value in ExtraKeys.values) {
      if (node == value.name) return value;
    }
    diagnostics.add(
      Diagnostic.warning(
        code: 'invalid_config',
        message: '"extra_keys" must be "error" or "warn", not "$node".',
        span: span,
        details:
            'Keeping "error", which is the default.\n'
            '  error  a key the base locale does not have fails the build\n'
            '  warn   it is reported and the key is ignored',
      ),
    );
    return ExtraKeys.error;
  }

  static FilePattern? _filePattern(
    YamlMap map,
    DiagnosticCollector diagnostics,
  ) {
    final value = _string(map, 'file_pattern', diagnostics);
    if (value == null) return null;
    return FilePattern.parse(
      value,
      problem: (reason) => diagnostics.add(
        Diagnostic.error(
          code: 'invalid_config',
          message: '"file_pattern" is not usable: $reason',
          span: map.nodes['file_pattern']?.span ?? map.span,
          details:
              'For example:\n'
              '  {locale}      en.json\n'
              '  app_{locale}  app_en.arb\n'
              '  */{locale}    wallet/en.json\n'
              '  {locale}/*    en/wallet.json',
        ),
      ),
    );
  }

  static L10nLocale? _locale(
    YamlMap map,
    String key,
    DiagnosticCollector diagnostics, {
    bool required = false,
  }) {
    final value = map[key];
    if (value == null) {
      if (required) {
        diagnostics.add(
          Diagnostic.error(
            code: 'invalid_config',
            message: 'Missing required configuration key "$key".',
            span: map.span,
            details: 'For example: $key: en',
          ),
        );
      }
      return null;
    }
    if (value is! String) {
      diagnostics.add(
        Diagnostic.error(
          code: 'invalid_config',
          message: '"$key" must be a locale string such as "en" or "pt_BR".',
          span: map.nodes[key]?.span ?? map.span,
        ),
      );
      return null;
    }
    final locale = L10nLocale.tryParse(value);
    if (locale == null) {
      diagnostics.add(
        Diagnostic.error(
          code: 'invalid_config',
          message: '"$value" is not a valid locale identifier.',
          span: map.nodes[key]?.span ?? map.span,
        ),
      );
    }
    return locale;
  }

  static String? _string(
    YamlMap map,
    String key,
    DiagnosticCollector diagnostics,
  ) {
    final value = map[key];
    if (value == null) return null;
    if (value is! String) {
      diagnostics.add(
        Diagnostic.error(
          code: 'invalid_config',
          message: '"$key" must be a string.',
          span: map.nodes[key]?.span ?? map.span,
        ),
      );
      return null;
    }
    return value;
  }

  /// `bidi_isolation`: `true`, `false` or `rtl`.
  ///
  /// Anything else is an error rather than a warning, as a misspelled boolean
  /// is: a typo that quietly turned isolation off would be found in a
  /// screenshot.
  static BidiIsolation _bidiIsolation(
    YamlMap map,
    DiagnosticCollector diagnostics,
  ) {
    final value = map['bidi_isolation'];
    switch (value) {
      case null || false:
        return BidiIsolation.none;
      case true:
        return BidiIsolation.all;
      case 'rtl':
        return BidiIsolation.rightToLeft;
    }
    diagnostics.add(
      Diagnostic.error(
        code: 'invalid_config',
        message: '"bidi_isolation" must be true, false or rtl, not "$value".',
        span: map.nodes['bidi_isolation']?.span ?? map.span,
      ),
    );
    return BidiIsolation.none;
  }

  static bool? _bool(YamlMap map, String key, DiagnosticCollector diagnostics) {
    final value = map[key];
    if (value == null) return null;
    if (value is! bool) {
      diagnostics.add(
        Diagnostic.error(
          code: 'invalid_config',
          message: '"$key" must be true or false.',
          span: map.nodes[key]?.span ?? map.span,
        ),
      );
      return null;
    }
    return value;
  }

  static String _snakeCase(String value) {
    final words = DartIdentifiers.words(value);
    if (words.isEmpty) return 'l10n';
    return words.map((word) => word.toLowerCase()).join('_');
  }
}

/// Resolves a path against the project root, normalizing separators.
String resolveProjectPath(String root, String relative) =>
    p.normalize(p.join(root, relative));

/// Span pointing at the whole configuration file, used when no node fits.
SourceSpan wholeFileSpan(Uri uri, String content) =>
    SourceFile.fromString(content, url: uri).span(0, 0);

/// Which locales write interpolated values between bidi isolates.
enum BidiIsolation {
  /// None of them: `bidi_isolation: false`, the default.
  none,

  /// Every locale: `bidi_isolation: true`.
  ///
  /// A right to left name inside an English sentence is the same hazard seen
  /// from the other side, and only this mode covers it.
  all,

  /// Only the locales written right to left: `bidi_isolation: rtl`.
  ///
  /// The isolates are invisible, so a test comparing a rendered message
  /// against a literal has to carry them. This keeps them out of the left to
  /// right locales, where most such tests are, at the cost of the case [all]
  /// covers.
  rightToLeft,
}
