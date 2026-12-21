import '../config.dart';
import '../model/localization_model.dart';
import 'dart_emitter.dart' show generatedFileHeader;

/// Emits the Flutter glue: a `BuildContext` extension and a controller factory.
///
/// Kept in a separate file so that a pure Dart consumer of the same
/// translations never sees a Flutter import.
final class FlutterEmitter {
  /// Creates an emitter.
  FlutterEmitter(this.model, this.config);

  /// The model to emit glue for.
  final LocalizationModel model;

  /// Generation options, for the context getter name.
  final L10nPlusConfig config;

  /// Renders the whole file.
  String emit() {
    final className = model.className;
    final localeEnum = model.localeEnumName;
    final controller = '${className}Controller';
    final getter = config.flutter.contextExtension;

    return '''
$generatedFileHeader
// Regenerate with: dart run l10n_plus_generator generate

// ignore_for_file: type=lint

import 'package:flutter/widgets.dart';
import 'package:l10n_plus_flutter/l10n_plus_flutter.dart';

import '${config.outputFileName}';

/// The locale controller type for [$className].
typedef $controller = L10nController<$localeEnum, $className>;

/// Creates the controller that drives locale switching.
///
/// Pass [locale] to pin a locale; omit it to follow the operating system.
///
/// [systemLocales] defaults to the platform's preferred locales, read once
/// here. Flutter reports `didChangeLocales` only when the locale *changes*,
/// so without this the first frame would always render the fallback locale.
/// Pass `const []` to opt out and start on the fallback regardless of the
/// device.
///
/// Reading them binds the Flutter engine, so this must be called from `main`
/// or later — which is where a controller is built anyway.
${config.globalTranslations ? _currentDoc(className, getter) : ''}$controller create${className}Controller({
  $localeEnum? locale,
  List<Locale>? systemLocales,
}) {
  final resolvedSystemLocales =
      systemLocales ??
      WidgetsFlutterBinding.ensureInitialized().platformDispatcher.locales;
  return $controller(
    supportedLocales: $className.supportedLocales,
    fallbackLocale: $className.fallbackLocale,
    translationsOf: (locale) => locale.translations,
    initialLocale: locale,
    systemLocales: [
      for (final locale in resolvedSystemLocales) locale.toL10nLocale(),
    ],${config.globalTranslations ? '\n    current: $className.currentCell,' : ''}
  );
}

/// Locale list for `MaterialApp.supportedLocales`.
const List<Locale> ${_lowerFirst(className)}SupportedLocales = <Locale>[
${model.locales.map((locale) => '  ${_flutterLocaleLiteral(locale)},').join('\n')}
];

/// Reads translations from the nearest [L10nScope].
extension ${className}Context on BuildContext {
  /// Translations of the active locale.
  $className get $getter => L10nScope.of<$localeEnum, $className>(this);

  /// The controller of the nearest [L10nScope].
  $controller get ${getter}Controller =>
      L10nScope.controllerOf<$localeEnum, $className>(this);
}

/// Flutter interop for [$localeEnum].
extension ${localeEnum}Flutter on $localeEnum {
  /// This locale as a Flutter [Locale].
  Locale get flutterLocale => l10nLocale.toFlutterLocale();
}
${_richExtensions()}''';
  }

  /// Typed `TextSpan` wrappers for the rich messages, if there are any.
  ///
  /// This is where rich text becomes Flutter. The base file returns a
  /// `List<L10nSpan>` — data a server or a test can read — and the wrapper
  /// folds it into a [TextSpan] with one builder per tag of the message.
  ///
  /// Requiring the builders *by name in the signature* is the whole point.
  /// A map argument would compile with a tag missing and render that part of
  /// the sentence unstyled, which is exactly the class of silent wrongness
  /// this library exists to remove; a required parameter per tag makes the
  /// same mistake a compile error, and makes a tag a translator added show up
  /// as a build failure rather than as a missing link in production.
  ///
  /// An extension rather than members on the generated classes, because the
  /// base file must not import Flutter — and one extension per namespace, so
  /// the wrapper is reached exactly where the message is: `t.legal.termsRich`
  /// beside `t.legal.terms`.
  String _richExtensions() {
    final buffer = StringBuffer();
    void walk(NamespaceModel namespace) {
      final messages = namespace.messages
          .where((message) => message.isRich)
          .toList(growable: false);
      if (messages.isNotEmpty) {
        final target = namespace.isRoot
            ? model.className
            : namespace.interfaceName;
        buffer
          ..writeln()
          ..writeln(
            namespace.isRoot
                ? '/// Rich text helpers for [${model.className}].'
                : '/// Rich text helpers for translations under '
                      '`${namespace.path}`.',
          )
          ..writeln('extension ${target}RichText on $target {');
        for (final message in messages) {
          _writeWrapper(buffer, message);
        }
        buffer.writeln('}');
      }
      namespace.children.forEach(walk);
    }

    walk(model.root);
    return buffer.toString();
  }

  void _writeWrapper(StringBuffer buffer, MessageModel message) {
    final parameters = [
      for (final argument in message.arguments)
        'required ${argument.type} ${argument.dartName}',
      for (final tag in message.richTags)
        'required L10nSpanBuilder ${tag.dartName}',
      'TextStyle? style',
    ].join(', ');
    final arguments = message.arguments
        .map((argument) => '${argument.dartName}: ${argument.dartName}')
        .join(', ');
    final spans = message.isGetter
        ? message.dartName
        : '${message.dartName}($arguments)';
    final tags = message.richTags
        .map((tag) => "'${tag.tag}': ${tag.dartName}")
        .join(', ');

    buffer
      ..writeln('  /// `${message.path}` as a [TextSpan].')
      ..writeln('  ///')
      ..writeln('  /// Requires one builder per tag of the message, so a tag')
      ..writeln('  /// nobody renders is a compile error rather than an')
      ..writeln('  /// unstyled sentence.')
      ..writeln('  ///')
      ..writeln(
        '  /// Tags: '
        '${message.richTags.map((tag) => '`<${tag.tag}>`').join(', ')}.',
      )
      ..writeln('  TextSpan ${message.richWrapperName}({$parameters}) =>')
      ..writeln('      l10nTextSpan($spans, tags: {$tags}, style: style);')
      ..writeln();
  }

  static String _flutterLocaleLiteral(LocaleModel locale) {
    final language = locale.locale.language;
    final script = locale.locale.script;
    final country = locale.locale.country;
    if (script == null && country == null) return "Locale('$language')";
    if (script == null) return "Locale('$language', '$country')";
    return 'Locale.fromSubtags('
        "languageCode: '$language', "
        "scriptCode: '$script'"
        "${country == null ? '' : ", countryCode: '$country'"})";
  }

  /// The factory's dartdoc paragraph on `global_translations`.
  static String _currentDoc(String className, String getter) =>
      '///\n'
      '/// [$className.current] reads the locale this controller installs in\n'
      '/// [$className.currentCell]: the same language as `context.$getter`.\n';

  static String _lowerFirst(String value) =>
      value[0].toLowerCase() + value.substring(1);
}
