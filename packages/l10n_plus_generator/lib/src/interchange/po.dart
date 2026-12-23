/// One entry of a gettext PO file, and where its parts were.
final class PoEntry {
  /// Creates an entry.
  const PoEntry({
    required this.id,
    required this.text,
    required this.idStart,
    required this.idEnd,
    required this.textStart,
    required this.textEnd,
    this.context,
    this.comments = const [],
    this.flags = const [],
    this.isPlural = false,
  });

  /// `msgctxt`, or `null` when the entry has none.
  ///
  /// `null` and empty are different things to gettext, and the difference is
  /// what tells the header from a message whose source text is empty.
  final String? context;

  /// `msgid`.
  final String id;

  /// `msgstr`, or the first form of an entry that has several.
  final String text;

  /// Lines addressed to the translator, written as `#. `.
  final List<String> comments;

  /// What `#,` lists, e.g. `fuzzy`.
  final List<String> flags;

  /// Whether the entry has gettext's own plural forms.
  final bool isPlural;

  /// Offset of the first character of what names the message.
  final int idStart;

  /// Offset just past what names the message.
  final int idEnd;

  /// Offset of the first character of the translation.
  final int textStart;

  /// Offset just past the translation.
  final int textEnd;

  /// Whether this is the entry gettext keeps its metadata in.
  bool get isHeader => context == null && id.isEmpty;

  /// Whether a translator or a tool marked the translation as a guess.
  bool get isFuzzy => flags.contains('fuzzy');

  /// The value of [name] in a header entry, or `null`.
  String? headerField(String name) {
    final prefix = '${name.toLowerCase()}:';
    for (final line in text.split('\n')) {
      if (!line.toLowerCase().startsWith(prefix)) continue;
      final value = line.substring(prefix.length).trim();
      return value.isEmpty ? null : value;
    }
    return null;
  }
}

/// Thrown when a document is not PO at all.
final class PoException implements Exception {
  /// Creates a syntax error at [offset].
  const PoException(this.message, this.offset);

  /// What went wrong.
  final String message;

  /// Where it went wrong.
  final int offset;

  @override
  String toString() => 'PoException: $message';
}

/// Gettext PO, read and written without losing a byte.
///
/// Owned for the reason [Csv] is: the text of a message is the whole point,
/// and it is full of quotes, backslashes and line breaks.
abstract final class Po {
  /// Renders one entry, without the blank line that separates it from others.
  static String encodeEntry({
    required String id,
    required String text,
    String? context,
    List<String> comments = const [],
    List<String> flags = const [],
  }) {
    final buffer = StringBuffer();
    for (final comment in comments) {
      buffer.writeln(comment.isEmpty ? '#.' : '#. $comment');
    }
    if (flags.isNotEmpty) buffer.writeln('#, ${flags.join(', ')}');
    if (context != null) buffer.writeln('msgctxt ${encodeString(context)}');
    buffer.writeln('msgid ${encodeString(id)}');
    buffer.writeln('msgstr ${encodeString(text)}');
    return buffer.toString();
  }

  /// Renders [value] as PO string literals.
  ///
  /// A value with line breaks becomes one literal per line under an empty
  /// first one, which is what every gettext tool writes, so that a translator
  /// sees the lines and a tool that rewrites the file changes nothing.
  static String encodeString(String value) {
    final breakAt = value.indexOf('\n');
    if (breakAt < 0 || breakAt == value.length - 1) return _quote(value);
    final lines = <String>['""'];
    var start = 0;
    while (start < value.length) {
      final end = value.indexOf('\n', start);
      final next = end < 0 ? value.length : end + 1;
      lines.add(_quote(value.substring(start, next)));
      start = next;
    }
    return lines.join('\n');
  }

  static String _quote(String value) {
    final buffer = StringBuffer('"');
    for (var index = 0; index < value.length; index++) {
      final character = value[index];
      final escape = _escapes[character];
      buffer.write(escape == null ? character : '\\$escape');
    }
    buffer.write('"');
    return buffer.toString();
  }

  static const Map<String, String> _escapes = {
    '\\': '\\',
    '"': '"',
    '\n': 'n',
    '\r': 'r',
    '\t': 't',
    '\x07': 'a',
    '\b': 'b',
    '\f': 'f',
    '\v': 'v',
  };

  static final Map<String, String> _unescapes = {
    for (final entry in _escapes.entries) entry.value: entry.key,
  };

  /// Parses [content] into entries, the header included.
  ///
  /// Obsolete entries (`#~`) are comments to gettext and are skipped: they are
  /// messages the source no longer has.
  static List<PoEntry> decode(String content) {
    final entries = <PoEntry>[];
    var draft = _Draft();
    _Field? field;

    void finish(int offset) {
      if (draft.hasNoFields) return;
      entries.add(draft.build(offset));
      draft = _Draft();
      field = null;
    }

    var lineStart = content.startsWith('\uFEFF') ? 1 : 0;
    while (lineStart < content.length) {
      var lineEnd = lineStart;
      while (lineEnd < content.length &&
          content[lineEnd] != '\n' &&
          content[lineEnd] != '\r') {
        lineEnd++;
      }
      final next = content.startsWith('\r\n', lineEnd)
          ? lineEnd + 2
          : lineEnd + 1;

      var start = lineStart;
      while (start < lineEnd && _isBlank(content[start])) {
        start++;
      }
      final line = content.substring(start, lineEnd).trimRight();

      if (line.startsWith('#')) {
        // A comment belongs to the entry below it, so it closes the one above.
        if (draft.hasText) finish(start);
        if (line.startsWith('#~')) {
          // Its own flags came first, and must not reach the next message.
          draft.flags.clear();
          draft.comments.clear();
        } else if (line.startsWith('#,')) {
          draft.flags.addAll(
            line
                .substring(2)
                .split(',')
                .map((flag) => flag.trim())
                .where((flag) => flag.isNotEmpty),
          );
        } else if (line.startsWith('#.')) {
          draft.comments.add(line.substring(2).trimLeft());
        }
      } else if (line.isNotEmpty) {
        final keyword = _keyword.firstMatch(line);
        if (keyword != null) {
          final name = keyword.group(1)!;
          final startsEntry =
              name == 'msgctxt' || (name == 'msgid' && !draft.isContextOnly);
          if (startsEntry && !draft.hasNoFields) {
            finish(start);
          }
          field = draft.open(name, start, form: keyword.group(2));
        }
        final quote = keyword == null ? 0 : keyword.end;
        final current = field;
        if (current == null || quote >= line.length || line[quote] != '"') {
          throw PoException(
            'Expected a keyword such as msgid, or a quoted string',
            start,
          );
        }
        current.buffer.write(_unquote(line.substring(quote), start + quote));
        current.end = start + line.length;
      }
      lineStart = next;
    }
    finish(content.length);
    return entries;
  }

  static final RegExp _keyword = RegExp(
    r'^(msgctxt|msgid_plural|msgid|msgstr)(\[\d+\])?\s*(?=")',
  );

  static bool _isBlank(String character) =>
      character == ' ' || character == '\t';

  static String _unquote(String literal, int offset) {
    final buffer = StringBuffer();
    var index = 1;
    while (index < literal.length) {
      final character = literal[index];
      if (character == '"') {
        if (index != literal.length - 1) {
          throw PoException('Text after the closing quote', offset + index + 1);
        }
        return buffer.toString();
      }
      if (character != '\\') {
        buffer.write(character);
        index++;
        continue;
      }
      final escaped = index + 1 < literal.length
          ? _unescapes[literal[index + 1]]
          : null;
      if (escaped == null) {
        throw PoException('Unknown escape sequence', offset + index);
      }
      buffer.write(escaped);
      index += 2;
    }
    throw PoException('Unterminated string', offset);
  }
}

/// One string of an entry being read.
final class _Field {
  _Field(this.start) : end = start;

  final int start;
  int end;
  final StringBuffer buffer = StringBuffer();
}

/// An entry being read, before it is known to be complete.
final class _Draft {
  final List<String> comments = [];
  final List<String> flags = [];
  _Field? context;
  _Field? id;
  _Field? text;
  bool isPlural = false;

  bool get hasText => text != null;
  bool get hasNoFields => context == null && id == null && text == null;
  bool get isContextOnly => context != null && id == null && text == null;

  _Field open(String keyword, int start, {String? form}) {
    final field = _Field(start);
    switch (keyword) {
      case 'msgctxt':
        context = field;
      case 'msgid':
        id = field;
      case 'msgid_plural':
        isPlural = true;
      case 'msgstr':
        // Only the first form is kept: an entry with several is reported and
        // skipped, and reporting it needs no more than where it is.
        if (text == null) {
          text = field;
        } else if (form != null) {
          isPlural = true;
        } else {
          throw PoException('A second msgstr in one entry', start);
        }
    }
    return field;
  }

  PoEntry build(int offset) {
    final id = this.id;
    final text = this.text;
    if (id == null || text == null) {
      throw PoException(
        'An entry needs both msgid and msgstr',
        (context ?? id ?? text)?.start ?? offset,
      );
    }
    final name = context ?? id;
    return PoEntry(
      context: context?.buffer.toString(),
      id: id.buffer.toString(),
      text: text.buffer.toString(),
      comments: List.unmodifiable(comments),
      flags: List.unmodifiable(flags),
      isPlural: isPlural,
      idStart: name.start,
      idEnd: name.end,
      textStart: text.start,
      textEnd: text.end,
    );
  }
}
