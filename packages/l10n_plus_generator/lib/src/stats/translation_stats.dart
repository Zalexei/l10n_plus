import '../interchange/csv.dart';
import 'message_length.dart';
import 'usage_locator.dart';

/// What is known about one message.
final class MessageStats {
  /// Creates the figures of one message.
  const MessageStats({
    required this.key,
    required this.lengths,
    required this.places,
    this.isLinked = false,
  });

  /// Dotted translation key.
  final String key;

  /// Longest rendering per locale file tag, without the locales that do not
  /// translate the message.
  final Map<String, MessageLength> lengths;

  /// Where the code reads it.
  final List<UsageLocation> places;

  /// Whether another message reads it with `@:`.
  final bool isLinked;

  /// The locale this message is longest in, or `null` when it has no text.
  String? get longestLocale {
    String? best;
    for (final entry in lengths.entries) {
      if (best == null || entry.value.isLongerThan(lengths[best]!)) {
        best = entry.key;
      }
    }
    return best;
  }

  /// Its length there.
  MessageLength get longest => lengths[longestLocale] ?? MessageLength.zero;
}

/// A translation, compared with the base locale's text.
final class MessageGrowth {
  /// Creates a comparison.
  const MessageGrowth({
    required this.key,
    required this.locale,
    required this.base,
    required this.translated,
  });

  /// Dotted translation key.
  final String key;

  /// File tag of the locale compared.
  final String locale;

  /// Length in the base locale.
  final MessageLength base;

  /// Length in [locale].
  final MessageLength translated;

  /// How many times longer the translation is.
  double get ratio => translated.characters / base.characters;
}

/// Length and use of every message of a project.
final class TranslationStats {
  /// Creates the figures.
  const TranslationStats({
    required this.baseLocale,
    required this.locales,
    required this.messages,
  });

  /// File tag of the base locale.
  final String baseLocale;

  /// Every locale's file tag, the base locale first.
  final List<String> locales;

  /// Every message, in the generated order.
  final List<MessageStats> messages;

  /// A translation this many times longer than the base text is worth a look.
  static const double notableGrowth = 1.5;

  /// The figures of [key], or `null` when there is no such message.
  ///
  /// `terms` finds `terms(rich)` too: the suffix is part of the key, but a
  /// person asking about the message has no reason to write it.
  MessageStats? messageFor(String key) {
    for (final message in messages) {
      if (message.key == key || _plain(message.key) == key) return message;
    }
    return null;
  }

  static String _plain(String key) =>
      key.replaceAll(RegExp(r'\((rich|map)\)'), '');

  /// Messages from the longest one down.
  List<MessageStats> get byLength => [...messages]
    ..sort((a, b) {
      if (a.longest.isLongerThan(b.longest)) return -1;
      if (b.longest.isLongerThan(a.longest)) return 1;
      return a.key.compareTo(b.key);
    });

  /// Translations at least [notableGrowth] times as long as the base text,
  /// from the one that grew most down.
  List<MessageGrowth> get grown {
    final grown = [
      for (final message in messages)
        if (message.lengths[baseLocale] case final base?
            when base.characters > 0)
          for (final entry in message.lengths.entries)
            if (entry.key != baseLocale)
              MessageGrowth(
                key: message.key,
                locale: entry.key,
                base: base,
                translated: entry.value,
              ),
    ].where((growth) => growth.ratio >= notableGrowth).toList();
    return grown..sort((a, b) {
      final byRatio = b.ratio.compareTo(a.ratio);
      if (byRatio != 0) return byRatio;
      final byKey = a.key.compareTo(b.key);
      return byKey != 0 ? byKey : a.locale.compareTo(b.locale);
    });
  }

  /// Messages no place was found for and no other message links to.
  List<MessageStats> get unplaced => [
    for (final message in messages)
      if (message.places.isEmpty && !message.isLinked) message,
  ];

  /// The whole table: one row per message.
  ///
  /// `placeholders` is the most any locale puts into the text; the lengths do
  /// not count them.
  String toCsv() => Csv.encode([
    ['key', 'max', 'max_locale', ...locales, 'placeholders', 'uses', 'places'],
    for (final message in messages)
      [
        message.key,
        '${message.longest.characters}',
        message.longestLocale ?? '',
        for (final locale in locales)
          '${message.lengths[locale]?.characters ?? ''}',
        '${message.lengths.values.fold(0, (most, length) => length.placeholders > most ? length.placeholders : most)}',
        '${message.places.length}',
        message.places.join('; '),
      ],
  ]);
}
