import 'package:xml/xml.dart' show XmlException, XmlFormatException;
import 'package:xml/xml_events.dart';

/// One `trans-unit` of an XLIFF file, and where its parts were.
final class XliffUnit {
  /// Creates a unit.
  const XliffUnit({
    required this.id,
    required this.source,
    required this.start,
    required this.end,
    this.sourceLanguage,
    this.targetLanguage,
    this.target,
    this.state,
    this.notes = const [],
    this.lostMarkup,
  });

  /// `resname`, or `id` when there is none.
  ///
  /// `resname` first because that is the attribute the specification gives to
  /// the name a resource has in the software; `id` is free to be a number.
  final String id;

  /// The text that was translated.
  final String source;

  /// The translation, or `null` when the unit has no `target`.
  final String? target;

  /// The `state` of the target, e.g. `needs-translation`.
  final String? state;

  /// `source-language` of the file the unit is in.
  final String? sourceLanguage;

  /// `target-language` of the file the unit is in.
  final String? targetLanguage;

  /// Notes to the translator.
  final List<String> notes;

  /// An inline element of the target that stands for text it does not contain.
  ///
  /// `<x id="1"/>` says that something was here and not what, so the text
  /// cannot be put back together. `null` when there is none.
  final String? lostMarkup;

  /// Offset of the unit's opening tag.
  final int start;

  /// Offset just past the unit's opening tag.
  final int end;
}

/// Thrown when a document is not XLIFF 1.x at all.
final class XliffException implements Exception {
  /// Creates an error at [offset].
  const XliffException(this.message, this.offset, {this.details});

  /// What went wrong.
  final String message;

  /// What to do about it, when there is something.
  final String? details;

  /// Where it went wrong.
  final int offset;

  @override
  String toString() => 'XliffException: $message';
}

/// XLIFF 1.2, read and written.
///
/// 1.2 rather than 2.0 because 1.2 is what translation services take for a
/// software project. The two are different formats that share a name.
abstract final class Xliff {
  /// Renders a whole document holding one `file`.
  static String encode({
    required String sourceLanguage,
    required String targetLanguage,
    required Iterable<XliffUnit> units,
  }) {
    final buffer = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
      ..writeln(
        '<xliff version="1.2" '
        'xmlns="urn:oasis:names:tc:xliff:document:1.2">',
      )
      ..writeln(
        '  <file original="l10n_plus" datatype="plaintext" '
        'source-language="${_attribute(sourceLanguage)}" '
        'target-language="${_attribute(targetLanguage)}">',
      )
      ..writeln('    <body>');
    for (final unit in units) {
      final id = _attribute(unit.id);
      buffer
        // Preserved, or a tool is free to collapse the spaces of a message.
        ..writeln(
          '      <trans-unit id="$id" resname="$id" xml:space="preserve">',
        )
        ..writeln('        <source>${_text(unit.source)}</source>');
      final target = unit.target;
      if (target != null) {
        final state = unit.state;
        final attribute = state == null ? '' : ' state="${_attribute(state)}"';
        buffer.writeln('        <target$attribute>${_text(target)}</target>');
      }
      for (final note in unit.notes) {
        buffer.writeln('        <note>${_text(note)}</note>');
      }
      buffer.writeln('      </trans-unit>');
    }
    buffer
      ..writeln('    </body>')
      ..writeln('  </file>')
      ..writeln('</xliff>');
    return buffer.toString();
  }

  /// Whether every character of [value] may appear in an XML document.
  ///
  /// XML 1.0 has no way at all to write most control characters, not even as
  /// a reference.
  static bool canEncode(String value) => value.runes.every(
    (rune) =>
        rune == 0x9 ||
        rune == 0xA ||
        rune == 0xD ||
        (rune >= 0x20 && rune <= 0xD7FF) ||
        (rune >= 0xE000 && rune <= 0xFFFD) ||
        rune >= 0x10000,
  );

  // A carriage return is written as a reference because a reader turns a
  // literal one into a line feed.
  static String _text(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('\r', '&#13;');

  static String _attribute(String value) => _text(value)
      .replaceAll('"', '&quot;')
      .replaceAll('\n', '&#10;')
      .replaceAll('\t', '&#9;');

  /// Parses [content] into units, in document order.
  ///
  /// Works on the event stream rather than on a tree, because only events know
  /// where in the file they were.
  static List<XliffUnit> decode(String content) {
    final units = <XliffUnit>[];
    final path = <String>[];
    String? sourceLanguage;
    String? targetLanguage;
    _UnitDraft? draft;
    var sawRoot = false;

    void close() {
      final name = path.removeLast();
      final unit = draft;
      if (name == 'trans-unit' && unit != null) {
        units.add(unit.build(sourceLanguage, targetLanguage));
        draft = null;
      }
    }

    try {
      for (final event in parseEvents(
        content,
        validateNesting: true,
        validateDocument: true,
        withLocation: true,
      )) {
        switch (event) {
          case XmlStartElementEvent():
            final name = event.localName;
            final start = event.start ?? 0;
            if (path.isEmpty) {
              sawRoot = true;
              _checkRoot(event, start);
            }
            path.add(name);
            final unit = draft;
            if (name == 'file') {
              sourceLanguage = _valueOf(event, 'source-language');
              targetLanguage = _valueOf(event, 'target-language');
            } else if (name == 'trans-unit') {
              final id =
                  _valueOf(event, 'resname') ?? _valueOf(event, 'id') ?? '';
              draft = _UnitDraft(id, start, event.stop ?? start, path.length);
            } else if (unit != null) {
              unit.open(event, path.length);
            }
            if (event.isSelfClosing) close();
          case XmlEndElementEvent():
            close();
          case XmlTextEvent(:final value):
            draft?.write(path, value);
          case XmlCDATAEvent(:final value):
            draft?.write(path, value);
          default:
            break;
        }
      }
    } on XmlFormatException catch (error) {
      throw XliffException(
        'Not valid XML: ${error.message}',
        error.position ?? 0,
      );
    } on XmlException catch (error) {
      throw XliffException('Not valid XML: ${error.message}', 0);
    }
    if (!sawRoot) throw const XliffException('The file is empty', 0);
    return units;
  }

  static void _checkRoot(XmlStartElementEvent root, int start) {
    if (root.localName != 'xliff') {
      throw XliffException(
        'Expected an <xliff> document, not <${root.name}>',
        start,
      );
    }
    final version = _valueOf(root, 'version') ?? '1.2';
    if (version.startsWith('1.')) return;
    throw XliffException(
      'XLIFF $version is not supported',
      start,
      details:
          'Only XLIFF 1.2 is read, which is also what "export" writes. '
          'Version 2 is a different format; ask for 1.2 when downloading.',
    );
  }

  static String? _valueOf(XmlStartElementEvent event, String name) {
    for (final attribute in event.attributes) {
      if (attribute.name == name && attribute.value.isNotEmpty) {
        return attribute.value;
      }
    }
    return null;
  }
}

/// A unit being read.
final class _UnitDraft {
  _UnitDraft(this.id, this.start, this.end, this.depth);

  final String id;
  final int start;
  final int end;

  /// How deep the `trans-unit` element is.
  ///
  /// Only its own children count. `alt-trans` has a `target` as well, and that
  /// one is a suggestion.
  final int depth;

  final StringBuffer source = StringBuffer();
  StringBuffer? target;
  String? state;
  String? lostMarkup;
  final List<StringBuffer> notes = [];
  String? _child;

  /// Inline elements that stand for text rather than wrap it.
  static const Set<String> _placeholders = {'x', 'bx', 'ex', 'g'};

  void open(XmlStartElementEvent event, int elementDepth) {
    final name = event.localName;
    if (elementDepth == depth + 1) {
      _child = name;
      if (name == 'target') {
        target = StringBuffer();
        state = Xliff._valueOf(event, 'state');
      } else if (name == 'note') {
        notes.add(StringBuffer());
      }
      return;
    }
    if (_child == 'target' && _placeholders.contains(name)) {
      lostMarkup ??= name;
    }
  }

  void write(List<String> path, String text) {
    if (path.length <= depth) return;
    switch (path[depth]) {
      case 'source':
        source.write(text);
      case 'target':
        target?.write(text);
      case 'note':
        notes.last.write(text);
    }
  }

  XliffUnit build(String? sourceLanguage, String? targetLanguage) => XliffUnit(
    id: id,
    source: source.toString(),
    target: target?.toString(),
    state: state,
    sourceLanguage: sourceLanguage,
    targetLanguage: targetLanguage,
    notes: [for (final note in notes) note.toString()],
    lostMarkup: lostMarkup,
    start: start,
    end: end,
  );
}
