import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:l10n_plus/l10n_plus.dart';
import 'package:l10n_plus_flutter/l10n_plus_flutter.dart';

/// A locale whose load this test finishes by hand, as in
/// `async_switch_test.dart`. Created `loaded`, it is an ordinary locale.
final class _Locale implements AppLocaleBase, DeferredAppLocale {
  _Locale(this.tag, {bool loaded = false}) : _loaded = loaded {
    if (loaded) _completer.complete();
  }

  final String tag;
  final _completer = Completer<void>();
  bool _loaded;
  int loads = 0;

  @override
  bool get isLoaded => _loaded;

  @override
  Future<void> load() {
    loads++;
    return _completer.future;
  }

  /// Finishes the load, as the chunk arriving would.
  void arrive() {
    _loaded = true;
    if (!_completer.isCompleted) _completer.complete();
  }

  @override
  L10nLocale get l10nLocale => L10nLocale.parse(tag);
}

final class _Translations implements BaseTranslations {
  const _Translations(this.locale);

  final _Locale locale;

  @override
  L10nLocale get l10nLocale => locale.l10nLocale;
}

/// The settings screen's question: "System / English / Русский", answered
/// with one call and no platform glue in the application.
void main() {
  late _Locale en;
  late _Locale ru;
  late _Locale de;
  late _Locale fr;

  /// `testWidgets` with fresh locales made inside the test's fake-async zone.
  ///
  /// Made in `setUp` instead, a load's completer belongs to the real zone and
  /// its callbacks never run on the fake clock, so `await pending` hangs.
  void testSelect(String description, WidgetTesterCallback body) =>
      testWidgets(description, (tester) {
        en = _Locale('en', loaded: true);
        ru = _Locale('ru', loaded: true);
        de = _Locale('de', loaded: true);
        fr = _Locale('fr');
        return body(tester);
      });

  L10nController<_Locale, _Translations> controller({_Locale? initial}) {
    final created = L10nController<_Locale, _Translations>(
      supportedLocales: [en, ru, de, fr],
      fallbackLocale: en,
      initialLocale: initial,
      translationsOf: _Translations.new,
    );
    addTearDown(created.dispose);
    return created;
  }

  void systemLocales(WidgetTester tester, List<Locale> locales) {
    tester.platformDispatcher.localesTestValue = locales;
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
  }

  Future<void> scope(
    WidgetTester tester,
    L10nController<_Locale, _Translations> controller,
  ) => tester.pumpWidget(
    L10nScope<_Locale, _Translations>(
      controller: controller,
      child: const SizedBox(),
    ),
  );

  testSelect('useSystemLocale() reads the platform locales itself', (
    tester,
  ) async {
    // The glue a real app had to write:
    // `useSystemLocale([for (final l in ...platformDispatcher.locales) ...])`.
    systemLocales(tester, const [Locale('xx'), Locale('ru')]);
    final subject = controller(initial: en);

    subject.useSystemLocale();

    expect(subject.locale, ru);
    expect(subject.followsSystemLocale, isTrue);
  });

  testSelect('useSystemLocale with a list still uses only that list', (
    tester,
  ) async {
    systemLocales(tester, const [Locale('ru')]);
    final subject = controller(initial: en);

    subject.useSystemLocale([L10nLocale.parse('de')]);

    expect(subject.locale, de);
  });

  testSelect('selectLocale(null) follows the system, now and later', (
    tester,
  ) async {
    systemLocales(tester, const [Locale('de')]);
    final subject = controller(initial: en);
    await scope(tester, subject);

    subject.selectLocale(null);
    expect(subject.locale, de);
    expect(subject.followsSystemLocale, isTrue);

    // Setting the test value reports it as `didChangeLocales`.
    tester.platformDispatcher.localesTestValue = const [Locale('ru')];
    await tester.pump();
    expect(subject.locale, ru);
  });

  testSelect('selectLocale(locale) pins it and stops following', (
    tester,
  ) async {
    systemLocales(tester, const [Locale('ru')]);
    final subject = controller();
    await scope(tester, subject);
    subject.useSystemLocale();
    expect(subject.locale, ru);

    subject.selectLocale(de);
    expect(subject.locale, de);
    expect(subject.followsSystemLocale, isFalse);

    tester.platformDispatcher.localesTestValue = const [Locale('en')];
    await tester.pump();
    expect(subject.locale, de);
  });

  testSelect('selectLocale(locale) supersedes a switch still loading', (
    tester,
  ) async {
    final subject = controller(initial: en);
    final pending = subject.setLocaleAsync(fr);

    subject.selectLocale(de);
    fr.arrive();
    await pending;

    expect(subject.locale, de);
  });

  testSelect('selectLocale(null) supersedes a switch still loading', (
    tester,
  ) async {
    systemLocales(tester, const [Locale('ru')]);
    final subject = controller(initial: en);
    final pending = subject.setLocaleAsync(fr);

    subject.selectLocale(null);
    fr.arrive();
    await pending;

    expect(subject.locale, ru);
    expect(subject.followsSystemLocale, isTrue);
  });

  testSelect('selectLocale on a deferred locale loads it and repaints', (
    tester,
  ) async {
    final subject = controller(initial: en);
    var notified = 0;
    subject.addListener(() => notified++);

    subject.selectLocale(fr);
    expect(subject.locale, fr);
    expect(fr.loads, 1);
    expect(notified, 1);

    fr.arrive();
    await tester.pump();
    expect(notified, 2);
  });
}
