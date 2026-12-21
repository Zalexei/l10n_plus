import '../validation/unused_key_scanner.dart' show DartSource, TranslationKey;
import 'dart_tokens.dart';

/// One place in the code that reads a message.
final class UsageLocation {
  /// Creates a location.
  const UsageLocation({required this.path, required this.line});

  /// The file, as [DartSource.path] wrote it.
  final String path;

  /// Line of the message's own name, from one.
  final int line;

  @override
  String toString() => '$path:$line';
}

/// The names generated code is reached by.
final class ApiNames {
  /// Creates the names.
  const ApiNames({
    required this.className,
    required this.contextExtension,
    required this.namespaceTypes,
  });

  /// The generated root class, e.g. `AppLocalizations`.
  final String className;

  /// The getter on `BuildContext`, e.g. `l10n`.
  final String contextExtension;

  /// Member path from the root per generated type, e.g. `$AuthLogin` to
  /// `[auth, login]`. A type several namespaces share is not here, because it
  /// does not say which of them is meant.
  final Map<String, List<String>> namespaceTypes;
}

/// Finds where each message is read.
///
/// The `unused` scan answers "could anything reach this message" and errs
/// toward yes. This answers "which line does", and errs the other way: a
/// place is reported only when the expression leads from the translations to
/// the message by names that can be followed. That is
///
/// * `context.l10n.auth.title`, `AppLocalizations.of(x).auth.title` and
///   `AppLocale.en.translations.auth.title`,
/// * the same through a variable, a field or a getter that holds the
///   translations or a part of them, in the same file and in scope,
/// * the same through a parameter or a field declared with a generated type.
///
/// It reads text and not resolved Dart, for the reason [DartSource]'s other
/// reader does: resolving means `package:analyzer`. So a message reached in
/// any other way has no place here, and that is not a sign that it is unused.
abstract final class UsageLocator {
  /// Every place in [sources] that reads a message, by translation key.
  static Map<String, List<UsageLocation>> locate({
    required Iterable<TranslationKey> keys,
    required Iterable<DartSource> sources,
    required ApiNames names,
  }) {
    final api = _Api(keys, names);
    final found = <String, List<UsageLocation>>{};
    for (final source in sources) {
      if (!api.isMentionedIn(source.content)) continue;
      final uses = _FileReader(api, dartTokens(source.content)).read();
      if (uses.isEmpty) continue;
      var line = 1;
      var at = 0;
      for (final offset in uses.keys.toList()..sort()) {
        line += '\n'.allMatches(source.content.substring(at, offset)).length;
        at = offset;
        found
            .putIfAbsent(uses[offset]!, () => [])
            .add(UsageLocation(path: source.path, line: line));
      }
    }
    return found;
  }
}

/// The generated API, indexed for lookup by member path.
final class _Api {
  _Api(Iterable<TranslationKey> keys, this.names) {
    for (final key in keys) {
      final namespace = key.dartPath.sublist(0, key.dartPath.length - 1);
      for (final leaf in key.leafNames) {
        messages[[...namespace, leaf].join('.')] = key.path;
      }
      for (var length = 0; length <= namespace.length; length++) {
        namespaces.add(namespace.take(length).join('.'));
      }
    }
  }

  final ApiNames names;

  /// Translation key per dotted member path.
  final Map<String, String> messages = {};

  /// Dotted member path of every namespace, the root's being empty.
  final Set<String> namespaces = {''};

  /// The getter the generated locale enum reaches the translations by.
  static const String localeGetter = 'translations';

  late final RegExp _mention = RegExp(
    [
      names.className,
      names.contextExtension,
      localeGetter,
      ...names.namespaceTypes.keys,
    ].map(RegExp.escape).join('|'),
  );

  bool isMentionedIn(String content) => _mention.hasMatch(content);

  List<String>? typePath(String type) =>
      type == names.className ? const [] : names.namespaceTypes[type];
}

enum _ScopeKind { file, block, parens, parameters, brackets, arrow }

/// Names declared between one bracket and the one that closes it.
final class _Scope {
  _Scope(this.kind, this.start, [Map<String, List<String>?>? names])
    : names = {...?names};

  final _ScopeKind kind;
  final int start;

  /// Member path per name that holds translations. `null` for a name declared
  /// here as something else, which hides an outer one.
  final Map<String, List<String>?> names;
}

/// An expression that starts at the translations.
final class _Chain {
  const _Chain(this.members, this.end);

  /// Members named after the translations, and the token of each. Members
  /// that come from a variable have no token of their own.
  final List<(String, int?)> members;

  /// Index of the first token after the expression.
  final int end;

  String get path => members.map((member) => member.$1).join('.');
}

final class _FileReader {
  _FileReader(this.api, this.tokens);

  final _Api api;
  final List<DartToken> tokens;

  final List<_Scope> _scopes = [];

  /// Names declared in the file and in its outermost blocks, which are mostly
  /// classes, by the token the scope starts at. A class may use a field that
  /// it declares further down, so these are collected before anything is read.
  final Map<int, Map<String, List<String>?>> _members = {};

  /// Translation key by offset of the name that reads it.
  final Map<int, String> _uses = {};

  /// Words that stand before an expression, and so do not declare it.
  static const Set<String> _notTypes = {
    'as', 'assert', 'await', 'case', 'else', 'in', 'is', 'new', 'return', //
    'throw', 'when', 'yield',
  };

  static const Set<String> _bodyModifiers = {'async', 'sync', '*'};

  Map<int, String> read() {
    _walk();
    _uses.clear();
    _walk();
    return _uses;
  }

  String _text(int index) =>
      index >= 0 && index < tokens.length ? tokens[index].text : '';

  bool _isWord(int index) =>
      index >= 0 && index < tokens.length && tokens[index].isWord;

  void _walk() {
    _scopes
      ..clear()
      ..add(_Scope(_ScopeKind.file, -1, _members[-1]));
    // Parameters, between the `)` that ends them and the body they belong to.
    Map<String, List<String>?> parameters = const {};
    for (var i = 0; i < tokens.length; i++) {
      final text = _text(i);
      if (tokens[i].isWord) {
        if (!_bodyModifiers.contains(text)) parameters = const {};
        _declare(i);
        _use(i);
        continue;
      }
      switch (text) {
        case '(':
          _scopes.add(_Scope(_ScopeKind.parens, i));
        case '[':
          _scopes.add(_Scope(_ScopeKind.brackets, i));
        case '{'
            when _scopes.last.kind == _ScopeKind.parens &&
                (_text(i - 1) == '(' || _text(i - 1) == ','):
          _scopes.add(_Scope(_ScopeKind.parameters, i));
        case '{':
          _scopes.add(
            _Scope(_ScopeKind.block, i, {...?_members[i], ...parameters}),
          );
        case ')':
          parameters = _close(const {_ScopeKind.parens}) ?? const {};
          continue;
        case ']':
          _close(const {_ScopeKind.brackets});
        case '}':
          _close(const {_ScopeKind.block, _ScopeKind.parameters});
        case '=' when _text(i + 1) == '>':
          _scopes.add(_Scope(_ScopeKind.arrow, i, parameters));
        case ',' || ';':
          while (_scopes.last.kind == _ScopeKind.arrow) {
            _scopes.removeLast();
          }
      }
      if (!_bodyModifiers.contains(text)) parameters = const {};
    }
    while (_scopes.length > 1) {
      _pop();
    }
    _members[-1] = _scopes.single.names;
  }

  /// Closes the innermost scope of [kinds] and everything left open in it.
  Map<String, List<String>?>? _close(Set<_ScopeKind> kinds) {
    if (!_scopes.any((scope) => kinds.contains(scope.kind))) return null;
    while (true) {
      final scope = _pop();
      if (kinds.contains(scope.kind)) return scope.names;
    }
  }

  _Scope _pop() {
    final scope = _scopes.removeLast();
    if (scope.kind == _ScopeKind.block && _scopes.length == 1) {
      _members[scope.start] = scope.names;
    }
    if (scope.kind == _ScopeKind.parameters) {
      _scopes.last.names.addAll(scope.names);
    }
    return scope;
  }

  /// Whether some scope declares [name], and as what.
  ({bool declared, List<String>? path}) _lookUp(String name) {
    for (final scope in _scopes.reversed) {
      if (scope.names.containsKey(name)) {
        return (declared: true, path: scope.names[name]);
      }
    }
    return (declared: false, path: null);
  }

  /// The path of a member called [name] of any class in the file.
  List<String>? _member(String name) {
    for (final names in _members.values) {
      if (names[name] case final path?) return path;
    }
    return null;
  }

  /// Records what the name at [i] holds, when this is where it is declared.
  void _declare(int i) {
    final name = _text(i);
    if (_text(i - 1) == '.') return;
    final names = _scopes.last.names;

    final isGetter = _text(i - 1) == 'get';
    var type = isGetter ? i - 2 : i - 1;
    if (_text(type) == '?') type--;
    final next = _text(i + 1);
    final ends = const {',', ';', ')', '}', ']', '=', 'in'}.contains(next);
    final isComparison = next == '=' && _text(i + 2) == '=';
    if ((!ends && !isGetter) || isComparison) return;

    if (_isWord(type)) {
      if (api.typePath(_text(type)) case final path?) {
        names[name] = path;
        return;
      }
    }

    final isArrow = next == '=' && _text(i + 2) == '>';
    if (next == '=' && (isGetter || !isArrow)) {
      var value = i + (isArrow ? 3 : 2);
      if (_text(value) == 'await') value++;
      final chain = _chainAt(value);
      if (chain != null &&
          api.namespaces.contains(chain.path) &&
          const {';', ',', ')'}.contains(_text(chain.end))) {
        names[name] = [for (final member in chain.members) member.$1];
        return;
      }
    }

    final declares =
        isGetter ||
        _text(type) == '>' ||
        (_isWord(type) && !_notTypes.contains(_text(type)));
    if (declares &&
        (name == api.names.contextExtension || _lookUp(name).declared)) {
      names[name] = null;
    }
  }

  /// Records the message that the expression starting at [i] reads.
  void _use(int i) {
    // Inside an expression that started earlier, unless what it started with
    // is not a name: `(await load()).l10n`.
    if (_text(i - 1) == '.' && (_isWord(i - 2) || _text(i - 2) == '.')) return;
    final chain = _chainAt(i);
    if (chain == null) return;
    final members = chain.members;
    for (var length = members.length; length > 0; length--) {
      final token = members[length - 1].$2;
      if (token == null) return;
      final path = members.take(length).map((member) => member.$1).join('.');
      final key = api.messages[path];
      if (key == null) continue;
      _uses[tokens[token].offset] = key;
      return;
    }
  }

  /// The expression starting at [i], from the translations on, or `null` when
  /// it does not go through them.
  _Chain? _chainAt(int i) {
    if (!_isWord(i)) return null;
    final (words, end) = _wordsAt(i);
    String at(int index) => index < words.length ? _text(words[index]) : '';

    _Chain from(int first, [List<String> held = const []]) => _Chain([
      for (final member in held) (member, null),
      for (final word in words.skip(first)) (_text(word), word),
    ], end);

    final isStart = _text(i - 1) != '.';
    if (isStart) {
      final head = _lookUp(at(0));
      if (head.path case final path?) return from(1, path);
      if (head.declared && at(0) == api.names.contextExtension) return null;
      if (at(0) == 'this' || at(0) == 'widget') {
        if (_member(at(1)) case final path?) return from(2, path);
      }
    }
    for (var index = 0; index < words.length; index++) {
      final word = at(index);
      if (word == api.names.contextExtension) return from(index + 1);
      if (word == _Api.localeGetter && (index > 0 || !isStart)) {
        return from(index + 1);
      }
      // `AppLocalizations.of(…)`: the member after the class gives the
      // translations.
      if (word == api.names.className && index + 1 < words.length) {
        return from(index + 2);
      }
    }
    return null;
  }

  /// Tokens of the names in `a.b(…)?.c[…]!.d`, and where the expression ends.
  (List<int>, int) _wordsAt(int i) {
    final words = [i];
    var next = i + 1;
    while (true) {
      if (_text(next) == '<') {
        final end = _skipTypeArguments(next);
        if (end == null) return (words, next);
        next = end;
      }
      while (_text(next) == '(' || _text(next) == '[') {
        next = _skipBrackets(next);
      }
      if (_text(next) == '!' && _text(next + 1) != '=') {
        next++;
        continue;
      }
      final dot = _text(next) == '?' ? next + 1 : next;
      if (_text(dot) != '.' || !_isWord(dot + 1)) return (words, next);
      words.add(dot + 1);
      next = dot + 2;
    }
  }

  int _skipBrackets(int i) {
    var depth = 0;
    for (; i < tokens.length; i++) {
      if (tokens[i].isWord) continue;
      switch (_text(i)) {
        case '(' || '[' || '{':
          depth++;
        case ')' || ']' || '}':
          if (--depth == 0) return i + 1;
      }
    }
    return i;
  }

  /// The `(` after `<A, B<C>>`, or `null` when `<` only compares.
  int? _skipTypeArguments(int i) {
    var depth = 0;
    for (; i < tokens.length; i++) {
      final text = _text(i);
      if (text == '<') {
        depth++;
      } else if (text == '>') {
        if (--depth == 0) return _text(i + 1) == '(' ? i + 1 : null;
      } else if (!tokens[i].isWord && !const {',', '.', '?'}.contains(text)) {
        return null;
      }
    }
    return null;
  }
}
