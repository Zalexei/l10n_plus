/// One word or one punctuation character of a Dart file.
final class DartToken {
  /// Creates a token.
  const DartToken(this.text, this.offset, {required this.isWord});

  /// The word or the character.
  final String text;

  /// Where it starts in the file.
  final int offset;

  /// Whether this is an identifier, a keyword or a number.
  final bool isWord;

  @override
  String toString() => text;
}

/// Splits [source] into words and punctuation, without comments and strings.
///
/// Not a Dart parser. It knows what has to be known to tell code from text:
/// comments nest, raw strings have no escapes, and `'${t.title}'` holds code
/// inside a string, which is kept. Everything it does not recognize becomes
/// punctuation, so a file it reads badly gives fewer finds and not a failure.
List<DartToken> dartTokens(String source) {
  final tokens = <DartToken>[];
  _Tokenizer(source, tokens).code(0, inString: false);
  return tokens;
}

final class _Tokenizer {
  _Tokenizer(this.source, this.tokens);

  final String source;
  final List<DartToken> tokens;

  static final RegExp _word = RegExp(r'[A-Za-z0-9_$]+');
  static final RegExp _name = RegExp('[A-Za-z_][A-Za-z0-9_]*');

  /// Reads code from [index]; [inString] stops it at the `}` that closes an
  /// interpolation. Returns where it stopped.
  int code(int index, {required bool inString}) {
    var depth = 0;
    while (index < source.length) {
      final char = source[index];
      if (source.startsWith('//', index)) {
        final end = source.indexOf('\n', index);
        index = end == -1 ? source.length : end;
        continue;
      }
      if (source.startsWith('/*', index)) {
        index = _blockComment(index);
        continue;
      }
      if (char == "'" || char == '"') {
        index = _string(index, raw: false);
        continue;
      }
      final word = _word.matchAsPrefix(source, index);
      if (word != null) {
        final text = word.group(0)!;
        index = word.end;
        if (text == 'r' &&
            index < source.length &&
            (source[index] == "'" || source[index] == '"')) {
          index = _string(index, raw: true);
          continue;
        }
        tokens.add(DartToken(text, word.start, isWord: true));
        continue;
      }
      if (inString) {
        if (char == '{') depth++;
        if (char == '}' && depth-- == 0) return index + 1;
      }
      if (char.trim().isNotEmpty) {
        tokens.add(DartToken(char, index, isWord: false));
      }
      index++;
    }
    return index;
  }

  int _blockComment(int index) {
    var depth = 0;
    while (index < source.length) {
      if (source.startsWith('/*', index)) {
        depth++;
        index += 2;
      } else if (source.startsWith('*/', index)) {
        index += 2;
        if (--depth == 0) return index;
      } else {
        index++;
      }
    }
    return index;
  }

  int _string(int index, {required bool raw}) {
    final quote = source[index];
    final triple = source.startsWith(quote * 3, index);
    final end = triple ? quote * 3 : quote;
    // The string itself stands as one empty token, so that `a 'x' b` does not
    // read as `a b`.
    tokens.add(DartToken("'", index, isWord: false));
    index += end.length;
    while (index < source.length) {
      if (source.startsWith(end, index)) return index + end.length;
      final char = source[index];
      if (!raw && char == r'\') {
        index += 2;
      } else if (!raw && source.startsWith(r'${', index)) {
        // Fenced, so that the code inside is an expression of its own.
        tokens.add(DartToken('(', index, isWord: false));
        index = code(index + 2, inString: true);
        tokens.add(DartToken(')', index - 1, isWord: false));
      } else if (!raw && char == r'$') {
        final name = _name.matchAsPrefix(source, index + 1);
        index = name?.end ?? index + 1;
      } else if (!triple && char == '\n') {
        // Unterminated: not Dart. Give the rest of the file a chance.
        return index;
      } else {
        index++;
      }
    }
    return index;
  }
}
