import 'package:characters/characters.dart';

import '../ast/message_ast.dart';
import '../ast/rich_ast.dart';
import '../model/localization_model.dart';

/// How long a message is on screen, as far as the translation alone says.
final class MessageLength {
  /// Creates a length.
  const MessageLength(this.characters, [this.placeholders = 0]);

  /// Nothing at all.
  static const MessageLength zero = MessageLength(0);

  /// Characters as a reader counts them: an emoji or a letter with its accent
  /// is one. Tags of a rich message are not text and are not counted.
  final int characters;

  /// Values put into the text. Their length is known only at run time, so
  /// they are counted beside [characters] and never guessed.
  final int placeholders;

  /// This text followed by [other].
  MessageLength operator +(MessageLength other) => MessageLength(
    characters + other.characters,
    placeholders + other.placeholders,
  );

  /// Whether this is longer than [other]; values decide between equals.
  bool isLongerThan(MessageLength other) =>
      characters > other.characters ||
      (characters == other.characters && placeholders > other.placeholders);

  @override
  bool operator ==(Object other) =>
      other is MessageLength &&
      other.characters == characters &&
      other.placeholders == placeholders;

  @override
  int get hashCode => Object.hash(characters, placeholders);

  /// `11`, or `11+1` for a text with one value in it.
  @override
  String toString() =>
      placeholders == 0 ? '$characters' : '$characters+$placeholders';
}

/// Measures every message of a model in every locale.
final class MessageMeasurer {
  MessageMeasurer._(this._messages);

  /// Longest rendering per key and then per locale file tag.
  ///
  /// A plural or a select counts as its longest branch, and a linked message
  /// as its text. A collection is one key, as it is in the generated API, and
  /// is as long as its longest element. A locale without the message is
  /// absent.
  static Map<String, Map<String, MessageLength>> measure(
    LocalizationModel model,
  ) {
    final namespaces = _namespacesOf(model.root).toList();
    final measurer = MessageMeasurer._({
      for (final namespace in namespaces) ...{
        for (final message in namespace.messages) message.path: message,
        for (final collection in namespace.collections)
          for (final message in collection.messages) message.path: message,
      },
    });
    final tags = [for (final locale in model.locales) locale.tag];

    return {
      for (final namespace in namespaces) ...{
        for (final message in namespace.messages)
          message.path: {
            for (final tag in tags)
              if (message.bodies.containsKey(tag))
                tag: measurer._message(message, tag),
          },
        for (final collection in namespace.collections)
          collection.path: {
            for (final tag in tags)
              if (collection.messages.any((m) => m.bodies.containsKey(tag)))
                tag: _longest([
                  for (final message in collection.messages)
                    measurer._message(message, tag),
                ]),
          },
      },
    };
  }

  final Map<String, MessageModel> _messages;

  static Iterable<NamespaceModel> _namespacesOf(
    NamespaceModel namespace,
  ) sync* {
    yield namespace;
    for (final child in namespace.children) {
      yield* _namespacesOf(child);
    }
  }

  MessageLength _message(MessageModel message, String tag) {
    final rich = message.richBodies[tag];
    if (rich != null) return _rich(rich, tag);
    final body = message.bodies[tag];
    return body == null ? MessageLength.zero : _body(body, tag);
  }

  MessageLength _rich(List<RichNode> nodes, String tag) => nodes.fold(
    MessageLength.zero,
    (total, node) =>
        total +
        switch (node) {
          RichTextNode() => _body(node.body, tag),
          RichTagNode() => _rich(node.children, tag),
        },
  );

  MessageLength _body(MessageBody body, String tag) => body.nodes.fold(
    MessageLength.zero,
    (total, node) =>
        total +
        switch (node) {
          LiteralNode() => MessageLength(node.value.characters.length),
          ArgumentNode() || NumberSignNode() => const MessageLength(0, 1),
          // Links were checked for cycles before there was a model.
          LinkNode() => switch (_messages[node.path]) {
            final target? => _message(target, tag),
            null => MessageLength.zero,
          },
          PluralNode() => _longest([
            for (final branch in node.cases.values) _body(branch, tag),
          ]),
          SelectNode() => _longest([
            for (final branch in node.cases.values) _body(branch, tag),
          ]),
        },
  );

  static MessageLength _longest(Iterable<MessageLength> lengths) =>
      lengths.fold(
        MessageLength.zero,
        (best, length) => length.isLongerThan(best) ? length : best,
      );
}
