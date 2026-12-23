import 'dart:convert';

import 'bundle.dart';
import 'catalog.dart';
import 'csv.dart';
import 'po.dart';
import 'xliff.dart';

/// A file `export` wants to write.
final class ExportFile {
  /// Creates an export file.
  const ExportFile({required this.name, required this.contents});

  /// File name, with no directory part.
  final String name;

  /// What to write into it.
  final String contents;
}

/// How much of the base locale one locale has, as `export` counted it.
final class ExportCoverage {
  /// Creates a figure.
  const ExportCoverage({
    required this.localeTag,
    required this.translated,
    required this.total,
  });

  /// The locale, as a file tag.
  final String localeTag;

  /// Messages this locale has text for.
  final int translated;

  /// Messages the base locale defines.
  final int total;

  /// Messages this locale has nothing for.
  int get untranslated => total - translated;
}

/// What one `export` produced.
final class ExportResult {
  /// Creates a result.
  const ExportResult({
    required this.files,
    required this.messageCount,
    required this.coverage,
    this.omitted = const [],
  });

  /// The files to write, in the order they should be reported.
  final List<ExportFile> files;

  /// How many messages the base locale defines.
  final int messageCount;

  /// Per locale coverage, base locale first.
  final List<ExportCoverage> coverage;

  /// Messages the format has no way to write, and so are in no file.
  ///
  /// XML cannot hold most control characters. Writing the message without them
  /// would have the import put the damaged text back.
  final List<({String localeTag, String key})> omitted;
}

/// Writes every message out in a format something else can read.
///
/// Nothing here touches the file system: the CLI decides where the bytes go,
/// which is the same split the generation pipeline uses and the reason both
/// can be tested without a temporary directory.
abstract final class TranslationExporter {
  /// Exports [catalog] in [format].
  static ExportResult export({
    required TranslationCatalog catalog,
    required InterchangeFormat format,
    String csvFileName = defaultCsvFileName,
  }) => switch (format) {
    InterchangeFormat.csv => _csv(catalog, csvFileName),
    InterchangeFormat.arb => _arb(catalog),
    InterchangeFormat.po => _bilingual(catalog, format, _po),
    InterchangeFormat.xliff => _bilingual(
      catalog,
      format,
      _xliff,
      canWrite: Xliff.canEncode,
    ),
  };

  /// Default name of the single file `--format=csv` writes.
  static const String defaultCsvFileName = 'l10n_plus_export.csv';

  static ExportResult _csv(TranslationCatalog catalog, String fileName) {
    final tags = [for (final locale in catalog.locales) locale.tag];
    final records = <List<String>>[
      [
        InterchangeBundle.keyColumn,
        InterchangeBundle.descriptionColumn,
        ...tags,
      ],
    ];

    for (final entry in catalog.entries) {
      records.add([
        entry.key,
        entry.description ?? '',
        for (final locale in catalog.locales)
          // Absent, not empty: an untranslated message leaves the cell blank,
          // which is what a translator looks for and what `import` reads as
          // "nothing supplied here".
          locale.messages[entry.key]?.raw ?? '',
      ]);
    }

    return ExportResult(
      files: [ExportFile(name: fileName, contents: Csv.encode(records))],
      messageCount: catalog.entries.length,
      coverage: _coverageOf(catalog),
    );
  }

  /// One ARB bundle per locale, ready for a translation management system.
  ///
  /// An untranslated message is left out entirely rather than written with the
  /// base locale's text, because a bundle that answers "yes, translated" for
  /// every key is how English ends up shipping as Russian. Leaving it out is
  /// also what a partially translated `app_ru.arb` looks like in any Flutter
  /// project, so a vendor already knows what it means.
  ///
  /// The base text travels with each target bundle as `source_text`, which is
  /// the ARB attribute for exactly that, so a translator sees what they are
  /// translating without opening a second file.
  static ExportResult _arb(TranslationCatalog catalog) {
    final files = <ExportFile>[];
    for (final locale in catalog.locales) {
      final isBase = locale.tag == catalog.base.tag;
      final buffer = StringBuffer('{\n');
      buffer.write('  "@@locale": ${jsonEncode(locale.tag)}');

      for (final entry in catalog.entries) {
        final message = locale.messages[entry.key];
        if (message == null) continue;
        buffer.write(',\n\n');
        buffer.write('  ${jsonEncode(entry.key)}: ${jsonEncode(message.raw)}');

        final metadata = <String>[
          if (entry.description != null)
            '    "description": ${jsonEncode(entry.description)}',
          if (!isBase) '    "source_text": ${jsonEncode(entry.baseText)}',
          ...?_placeholders(catalog, entry.key),
        ];
        if (metadata.isEmpty) continue;
        // `@key` only ever next to its `key`: metadata on its own is an error
        // in this generator's own ARB reader, so writing it would produce a
        // bundle we could not read back.
        buffer.write(',\n  ${jsonEncode('@${entry.key}')}: {\n');
        buffer.write(metadata.join(',\n'));
        buffer.write('\n  }');
      }

      buffer.write('\n}\n');
      files.add(
        ExportFile(name: '${locale.tag}.arb', contents: buffer.toString()),
      );
    }

    return ExportResult(
      files: files,
      messageCount: catalog.entries.length,
      coverage: _coverageOf(catalog),
    );
  }

  /// One file per translated locale, each holding the base text as well.
  ///
  /// The base locale gets no file: in these formats a file is a translation of
  /// something into something, and there is nothing English is translated from.
  static ExportResult _bilingual(
    TranslationCatalog catalog,
    InterchangeFormat format,
    String Function(TranslationCatalog, LocaleCatalog) render, {
    bool Function(String)? canWrite,
  }) => ExportResult(
    files: [
      for (final locale in catalog.targets)
        ExportFile(
          name: '${locale.tag}.${format.extensions.first}',
          contents: render(catalog, locale),
        ),
    ],
    messageCount: catalog.entries.length,
    coverage: _coverageOf(catalog),
    omitted: [
      if (canWrite != null)
        for (final locale in catalog.targets)
          for (final entry in catalog.entries)
            if (!canWrite(
              '${entry.baseText}${locale.messages[entry.key]?.raw}',
            ))
              (localeTag: locale.tag, key: entry.key),
    ],
  );

  /// Gettext PO, with the key as `msgctxt`.
  ///
  /// A plural stays one ICU message in one `msgstr`. Gettext's own plural
  /// forms cannot say `=0`, `select` or a plural inside a sentence, so
  /// splitting would lose text, and `icu-message-format` is the flag that has
  /// a service check the syntax instead.
  ///
  /// No dates in the header: exporting twice must give the same bytes.
  static String _po(TranslationCatalog catalog, LocaleCatalog locale) {
    final buffer = StringBuffer(
      Po.encodeEntry(
        id: '',
        text:
            'Language: ${locale.tag}\n'
            'MIME-Version: 1.0\n'
            'Content-Type: text/plain; charset=UTF-8\n'
            'Content-Transfer-Encoding: 8bit\n'
            'X-Generator: l10n_plus\n',
      ),
    );
    for (final entry in catalog.entries) {
      buffer
        ..writeln()
        ..write(
          Po.encodeEntry(
            comments: _notes(
              catalog,
              entry,
            ).expand((note) => note.split(_lineBreak)).toList(growable: false),
            flags: const ['icu-message-format'],
            context: entry.key,
            id: entry.baseText,
            text: locale.messages[entry.key]?.raw ?? '',
          ),
        );
    }
    return buffer.toString();
  }

  static final RegExp _lineBreak = RegExp(r'\r\n|\r|\n');

  /// XLIFF 1.2, with the key as both `id` and `resname`.
  ///
  /// An untranslated unit has no `target` at all, which is how XLIFF says so.
  static String _xliff(TranslationCatalog catalog, LocaleCatalog locale) =>
      Xliff.encode(
        sourceLanguage: catalog.base.locale.toLanguageTag(),
        targetLanguage: locale.locale.toLanguageTag(),
        units: [
          for (final entry in catalog.entries)
            if (Xliff.canEncode(
              '${entry.baseText}${locale.messages[entry.key]?.raw}',
            ))
              XliffUnit(
                id: entry.key,
                source: entry.baseText,
                target: locale.messages[entry.key]?.raw,
                state: 'translated',
                notes: _notes(
                  catalog,
                  entry,
                ).where(Xliff.canEncode).toList(growable: false),
                start: 0,
                end: 0,
              ),
        ],
      );

  /// What a translator should know about [entry]: its description, then one
  /// line per placeholder the source says something about.
  static List<String> _notes(TranslationCatalog catalog, CatalogEntry entry) {
    final declared =
        catalog.base.messages[entry.key]?.leaf.metadata.placeholders ??
        const {};
    return [
      if (entry.description case final description?) description,
      for (final MapEntry(key: name, value: placeholder) in declared.entries)
        if ([
              ?placeholder.type,
              if (placeholder.example case final example?) 'e.g. $example',
              ?placeholder.description,
            ]
            case final said when said.isNotEmpty)
          '{$name}: ${said.join(', ')}',
    ];
  }

  /// The base locale's placeholder declarations, as ARB metadata lines.
  ///
  /// Only the three attributes a translator is served by: what the argument
  /// is, an example of it, and what it means. A placeholder's `format` and its
  /// currency settings are presentation, they are declared per locale, and
  /// `import` never writes metadata back — carrying them would be claiming a
  /// round trip the import does not make.
  static List<String>? _placeholders(TranslationCatalog catalog, String key) {
    final declared =
        catalog.base.messages[key]?.leaf.metadata.placeholders ?? const {};
    if (declared.isEmpty) return null;

    final rendered = <String>[];
    declared.forEach((name, placeholder) {
      final attributes = <String>[
        if (placeholder.type != null)
          '        "type": ${jsonEncode(placeholder.type)}',
        if (placeholder.example != null)
          '        "example": ${jsonEncode(placeholder.example)}',
        if (placeholder.description != null)
          '        "description": ${jsonEncode(placeholder.description)}',
      ];
      if (attributes.isEmpty) {
        rendered.add('      ${jsonEncode(name)}: {}');
        return;
      }
      rendered.add(
        '      ${jsonEncode(name)}: {\n${attributes.join(',\n')}\n      }',
      );
    });
    return ['    "placeholders": {\n${rendered.join(',\n')}\n    }'];
  }

  static List<ExportCoverage> _coverageOf(TranslationCatalog catalog) => [
    for (final locale in catalog.locales)
      ExportCoverage(
        localeTag: locale.tag,
        translated: catalog.entries
            .where((entry) => locale.messages.containsKey(entry.key))
            .length,
        total: catalog.entries.length,
      ),
  ];
}
