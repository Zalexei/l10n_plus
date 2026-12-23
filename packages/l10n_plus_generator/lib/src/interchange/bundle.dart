import 'package:l10n_plus/l10n_plus.dart';
import 'package:source_span/source_span.dart';

import '../diagnostic.dart';
import '../source/arb_source_parser.dart';
import 'catalog.dart';
import 'csv.dart';
import 'po.dart';
import 'xliff.dart';

/// A format translations travel in, between this project and everything else.
enum InterchangeFormat {
  /// One file, one row per message, one column per locale.
  ///
  /// What a spreadsheet opens and what a translator working alone wants.
  csv,

  /// One Application Resource Bundle per locale.
  ///
  /// What a translation management system ingests, and what `gen_l10n` and
  /// most vendors already speak.
  arb,

  /// One gettext PO file per translated locale.
  ///
  /// What translators' desktop editors open. Bilingual: each entry carries the
  /// base text next to its translation.
  po,

  /// One XLIFF 1.2 file per translated locale.
  ///
  /// What translation agencies exchange, and bilingual as well.
  xliff;

  /// Extensions a file of this format has, the one `export` writes first.
  List<String> get extensions => switch (this) {
    csv => const ['csv'],
    arb => const ['arb'],
    po => const ['po'],
    xliff => const ['xlf', 'xliff'],
  };

  /// The format a file ending in `.extension` is in, or `null`.
  static InterchangeFormat? ofExtension(String extension) {
    final lower = extension.toLowerCase();
    for (final format in values) {
      if (format.extensions.contains(lower)) return format;
    }
    return null;
  }

  /// The format named by `--format=<name>`, or `null`.
  static InterchangeFormat? byName(String name) {
    for (final format in values) {
      if (format.name == name) return format;
    }
    return null;
  }

  /// Every spelling `--format` accepts, for a usage message.
  static String get names => values.map((format) => format.name).join(', ');
}

/// One translation in one locale, as an interchange file states it.
final class InterchangeEntry {
  /// Creates an entry.
  const InterchangeEntry({
    required this.localeTag,
    required this.key,
    required this.text,
    this.span,
    this.sourceText,
    this.unfinished,
  });

  /// The locale this text is for, as a file tag.
  final String localeTag;

  /// Full dotted key.
  final String key;

  /// The message exactly as the file states it, ICU and all.
  final String text;

  /// Where the text was, for a diagnostic about it.
  final SourceSpan? span;

  /// The base locale's text this was translated from, when the format says.
  ///
  /// PO and XLIFF carry it. It is what tells a translation of the current
  /// text from a translation of last month's.
  final String? sourceText;

  /// Why the file calls this translation unfinished, or `null` when it is
  /// ready: `fuzzy` in PO, a state such as `needs-translation` in XLIFF.
  final String? unfinished;
}

/// What came back from a translator, in whatever format they sent it.
///
/// Deliberately not a map: the order the file states things in is the order
/// the report prints them, and a translator reading the report wants to see
/// their own file's order rather than ours.
final class InterchangeBundle {
  /// Creates a bundle.
  InterchangeBundle({
    required this.localeTags,
    required this.entries,
    this.keySpans = const {},
  });

  /// Locales the file carried, in the order it carried them.
  final List<String> localeTags;

  /// Every translation the file stated, in file order.
  final List<InterchangeEntry> entries;

  /// Where each key was named, for complaining about the key itself.
  final Map<String, SourceSpan> keySpans;

  /// Reads the CSV `export` writes.
  ///
  /// The header decides what the columns are: `key`, an optional
  /// `description`, and one column per locale. A column whose name is not a
  /// locale is reported and skipped rather than guessed at — a spreadsheet
  /// picks up a stray `Comments` column the moment a human touches the file,
  /// and treating it as a language would write comments into translations.
  static InterchangeBundle? readCsv({
    required String content,
    required Uri uri,
    required DiagnosticCollector diagnostics,
  }) {
    final file = SourceFile.fromString(content, url: uri);
    SourceSpan spanOf(CsvField field) =>
        file.span(field.start, field.end.clamp(field.start, file.length));

    final List<List<CsvField>> records;
    try {
      records = Csv.decode(content);
    } on CsvException catch (error) {
      diagnostics.add(
        Diagnostic.error(
          code: 'invalid_interchange',
          message: 'Could not read the CSV: ${error.message}.',
          span: file.span(
            error.offset.clamp(0, file.length),
            error.offset.clamp(0, file.length),
          ),
        ),
      );
      return null;
    }

    if (records.isEmpty) {
      diagnostics.add(
        Diagnostic.error(
          code: 'invalid_interchange',
          message: 'The CSV is empty.',
          details:
              'The first row names the columns: key, description, and one '
              'column per locale. Export writes it for you.',
        ),
      );
      return null;
    }

    final header = records.first;
    if (header.first.value != keyColumn) {
      diagnostics.add(
        Diagnostic.error(
          code: 'invalid_interchange',
          message:
              'The first column must be named "$keyColumn", not '
              '"${header.first.value}".',
          span: spanOf(header.first),
          details:
              'Export writes the header; keep it. Columns: $keyColumn, '
              '$descriptionColumn, and one per locale.',
        ),
      );
      return null;
    }

    // Column index to locale tag. `description` is read by translators and
    // written by developers, so it is skipped rather than imported.
    final columns = <int, String>{};
    final localeTags = <String>[];
    for (var index = 1; index < header.length; index++) {
      final name = header[index].value;
      if (name == descriptionColumn || name.isEmpty) continue;
      final locale = L10nLocale.tryParse(name);
      if (locale == null) {
        diagnostics.add(
          Diagnostic.warning(
            code: 'unknown_interchange_column',
            message: 'Ignoring column "$name": it is not a locale.',
            span: spanOf(header[index]),
            details:
                'A column is a locale tag such as "en" or "pt_BR", or '
                '"$descriptionColumn". Everything else is left alone.',
          ),
        );
        continue;
      }
      columns[index] = locale.toFileTag();
      localeTags.add(locale.toFileTag());
    }

    final entries = <InterchangeEntry>[];
    final keySpans = <String, SourceSpan>{};
    for (final record in records.skip(1)) {
      final key = record.first.value.trim();
      if (key.isEmpty) continue; // A blank row, which spreadsheets produce.
      keySpans[key] = spanOf(record.first);
      for (final column in columns.entries) {
        if (column.key >= record.length) continue;
        final cell = record[column.key];
        // An empty cell is "no translation supplied", never "translate this
        // to nothing": a translator leaves cells blank, and writing an empty
        // string into an application is never what they meant.
        if (cell.value.isEmpty) continue;
        entries.add(
          InterchangeEntry(
            localeTag: column.value,
            key: key,
            text: cell.value,
            span: spanOf(cell),
          ),
        );
      }
    }

    return InterchangeBundle(
      localeTags: localeTags,
      entries: entries,
      keySpans: keySpans,
    );
  }

  /// Reads one or more ARB bundles, which is what a TMS sends back.
  ///
  /// The ARB parser the generator already has does the reading, so a bundle
  /// that works as a translation source works here too: `@@locale`, dotted
  /// keys, metadata, the lot.
  static InterchangeBundle? readArb({
    required List<({Uri uri, String content})> files,
    required DiagnosticCollector diagnostics,
  }) {
    const parser = ArbSourceParser();
    final entries = <InterchangeEntry>[];
    final keySpans = <String, SourceSpan>{};
    final localeTags = <String>[];

    for (final file in files) {
      final name = file.uri.pathSegments.isEmpty
          ? ''
          : file.uri.pathSegments.last;
      final stem = name.contains('.')
          ? name.substring(0, name.lastIndexOf('.'))
          : name;
      final document = parser.parse(
        content: file.content,
        uri: file.uri,
        localeHint: L10nLocale.tryParse(stem),
        diagnostics: diagnostics,
      );
      if (document == null) continue;

      final tag = document.locale.toFileTag();
      if (!localeTags.contains(tag)) localeTags.add(tag);
      for (final leaf in leavesOf(document.root)) {
        keySpans.putIfAbsent(leaf.path, () => leaf.keySpan);
        entries.add(
          InterchangeEntry(
            localeTag: tag,
            key: leaf.path,
            text: leaf.raw,
            span: leaf.valueSpan,
          ),
        );
      }
    }

    if (entries.isEmpty) {
      diagnostics.add(
        Diagnostic.error(
          code: 'invalid_interchange',
          message: 'No ARB bundle held any message.',
          details:
              'Every file was empty, unreadable or had no locale; see above. '
              'An ARB bundle names its locale with "@@locale", or is named '
              'after it.',
        ),
      );
      return null;
    }

    return InterchangeBundle(
      localeTags: localeTags,
      entries: entries,
      keySpans: keySpans,
    );
  }

  /// Reads one or more PO files.
  ///
  /// `msgctxt` is the key and `msgid` the base text, which is what `export`
  /// writes. An entry without `msgctxt` is read as a monolingual file has it,
  /// with the key in `msgid`.
  ///
  /// [knownLocales] are the project's own locales, as file tags: a service
  /// that calls the language of `ru.po` `ru_RU` still means the project's
  /// `ru`.
  static InterchangeBundle? readPo({
    required List<({Uri uri, String content})> files,
    required DiagnosticCollector diagnostics,
    Set<String> knownLocales = const {},
  }) {
    final builder = _BundleBuilder(diagnostics, knownLocales);
    for (final file in files) {
      final source = SourceFile.fromString(file.content, url: file.uri);
      final List<PoEntry> entries;
      try {
        entries = Po.decode(file.content);
      } on PoException catch (error) {
        builder.unreadable('PO file', error.message, source, error.offset);
        continue;
      }

      String? language;
      for (final entry in entries) {
        if (entry.isHeader) language ??= entry.headerField('Language');
      }
      final tag = builder.localeOf(
        file.uri,
        declared: language,
        howToDeclare: 'a "Language:" header',
      );
      if (tag == null) continue;

      for (final entry in entries) {
        if (entry.isHeader) continue;
        final key = entry.context ?? entry.id;
        final keySpan = source.span(entry.idStart, entry.idEnd);
        if (entry.isPlural) {
          builder.unsupported(
            key,
            keySpan,
            'it has gettext plural forms',
            'A plural is one ICU message here, such as '
                '"{count, plural, one{# day} other{# days}}", and "export" '
                'writes it as one msgstr. Turn off splitting plurals where '
                'the file came from.',
          );
          continue;
        }
        builder.add(
          InterchangeEntry(
            localeTag: tag,
            key: key,
            text: entry.text,
            span: source.span(entry.textStart, entry.textEnd),
            sourceText: entry.context == null ? null : entry.id,
            unfinished: entry.isFuzzy ? 'fuzzy' : null,
          ),
          keySpan,
        );
      }
    }
    return builder.build('PO');
  }

  /// Reads one or more XLIFF 1.2 files.
  ///
  /// The key is `resname`, or `id` where there is none. [knownLocales] is as
  /// in [readPo]; [baseLocale] is the project's, and a file translated from
  /// another language says nothing about whether the base text has changed.
  static InterchangeBundle? readXliff({
    required List<({Uri uri, String content})> files,
    required DiagnosticCollector diagnostics,
    Set<String> knownLocales = const {},
    L10nLocale? baseLocale,
  }) {
    final builder = _BundleBuilder(diagnostics, knownLocales);
    for (final file in files) {
      // A reader of XML turns CRLF into LF, and the parser leaves that to us.
      final content = file.content.replaceAll('\r\n', '\n');
      final source = SourceFile.fromString(content, url: file.uri);
      final List<XliffUnit> units;
      try {
        units = Xliff.decode(content);
      } on XliffException catch (error) {
        builder.unreadable(
          'XLIFF file',
          error.message,
          source,
          error.offset,
          details: error.details,
        );
        continue;
      }

      final tags = <String?, String?>{};
      for (final unit in units) {
        final tag = tags.putIfAbsent(
          unit.targetLanguage,
          () => builder.localeOf(
            file.uri,
            declared: unit.targetLanguage,
            howToDeclare: 'a "target-language"',
          ),
        );
        if (tag == null) continue;
        final span = source.span(unit.start, unit.end);
        final markup = unit.lostMarkup;
        if (markup != null) {
          builder.unsupported(
            unit.id,
            span,
            'its target has a <$markup> element in place of text',
            'What the element stood for is not in the file, so the message '
                'cannot be put back together. "export" writes placeholders as '
                'plain text; keep them that way.',
          );
          continue;
        }
        final from = L10nLocale.tryParse(unit.sourceLanguage ?? '');
        final sameSource =
            baseLocale == null ||
            from == null ||
            from.language == baseLocale.language;
        builder.add(
          InterchangeEntry(
            localeTag: tag,
            key: unit.id,
            text: unit.target ?? '',
            span: span,
            sourceText: sameSource ? unit.source : null,
            unfinished: _unfinishedStates.contains(unit.state)
                ? unit.state
                : null,
          ),
          span,
        );
      }
    }
    return builder.build('XLIFF');
  }

  /// States XLIFF 1.2 defines for a target somebody still has to look at.
  static const Set<String> _unfinishedStates = {
    'new',
    'needs-translation',
    'needs-adaptation',
    'needs-l10n',
    'needs-review-translation',
    'needs-review-adaptation',
    'needs-review-l10n',
  };

  /// Name of the CSV column holding the key.
  static const String keyColumn = 'key';

  /// Name of the CSV column holding the description.
  static const String descriptionColumn = 'description';
}

/// What reading PO and reading XLIFF have in common.
final class _BundleBuilder {
  _BundleBuilder(this.diagnostics, this.knownLocales);

  final DiagnosticCollector diagnostics;
  final Set<String> knownLocales;

  final List<InterchangeEntry> _entries = [];
  final Map<String, SourceSpan> _keySpans = {};
  final List<String> _localeTags = [];

  /// Whether anything at all was understood, translated or not.
  bool _sawMessage = false;
  bool _failed = false;

  void unreadable(
    String what,
    String message,
    SourceFile file,
    int offset, {
    String? details,
  }) {
    _failed = true;
    final at = offset.clamp(0, file.length);
    diagnostics.add(
      Diagnostic.error(
        code: 'invalid_interchange',
        message: 'Could not read the $what: $message.',
        span: file.span(at, at),
        details: details,
      ),
    );
  }

  /// The project's name for the locale of the file at [uri].
  ///
  /// The file's own statement wins, unless only its name is a locale the
  /// project has.
  String? localeOf(
    Uri uri, {
    required String? declared,
    required String howToDeclare,
  }) {
    final name = uri.pathSegments.isEmpty ? '' : uri.pathSegments.last;
    final dot = name.lastIndexOf('.');
    final stated = L10nLocale.tryParse(declared ?? '')?.toFileTag();
    final named = L10nLocale.tryParse(
      dot < 0 ? name : name.substring(0, dot),
    )?.toFileTag();

    final String? tag;
    if (stated != null && knownLocales.contains(stated)) {
      tag = stated;
    } else if (named != null && knownLocales.contains(named)) {
      tag = named;
    } else {
      tag = stated ?? named;
    }
    if (tag == null) {
      _failed = true;
      diagnostics.add(
        Diagnostic.error(
          code: 'invalid_interchange',
          message: 'Cannot tell which locale "$name" is in.',
          details:
              'Give the file $howToDeclare, or name it after the locale, as '
              '"export" does.',
        ),
      );
      return null;
    }
    if (!_localeTags.contains(tag)) _localeTags.add(tag);
    return tag;
  }

  void unsupported(String key, SourceSpan span, String reason, String details) {
    _sawMessage = true;
    diagnostics.add(
      Diagnostic.warning(
        code: 'unsupported_interchange_entry',
        message: 'Ignoring "$key": $reason.',
        span: span,
        translationKey: key,
        details: details,
      ),
    );
  }

  void add(InterchangeEntry entry, SourceSpan keySpan) {
    _sawMessage = true;
    _keySpans.putIfAbsent(entry.key, () => keySpan);
    // Empty is "not translated yet", as in every other format.
    if (entry.text.isNotEmpty) _entries.add(entry);
  }

  InterchangeBundle? build(String formatName) {
    if (_failed) return null;
    if (!_sawMessage) {
      diagnostics.add(
        Diagnostic.error(
          code: 'invalid_interchange',
          message: 'No $formatName file held any message.',
        ),
      );
      return null;
    }
    return InterchangeBundle(
      localeTags: _localeTags,
      entries: _entries,
      keySpans: _keySpans,
    );
  }
}
