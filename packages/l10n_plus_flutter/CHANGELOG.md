## 0.1.2

* `L10nController.useSystemLocale()` takes its locale list as an optional
  argument. Omitted, the controller reads
  `WidgetsFlutterBinding.ensureInitialized().platformDispatcher.locales`
  itself — the same read the generated factory makes — so an app no longer
  maps the platform's locales by hand to go back to "System".
* `L10nController.selectLocale(L? locale)`: one call for a "System / English /
  Русский" settings screen. A locale pins it (`setLocale`); `null` follows the
  system (`useSystemLocale()`). `selectLocale(AppLocale.tryParse(storedCode))`
  restores a saved choice, and a code the app no longer supports parses to
  `null`, which means "follow the system". Like `setLocale`, it supersedes a
  `setLocaleAsync` still waiting for its chunk.

## 0.1.1

* Docs: on Flutter 3.47+ `GlobalMaterialLocalizations` comes from
  `package:material_ui`; the README and the example say so. The
  `flutter_localizations` one is deprecated there.

# Changelog

## 0.1.0

First release. The Flutter edge of `l10n_plus`.

* `L10nController`: the active locale, with a synchronous `setLocale` and
  optional system-locale following. The generated factory hands it the
  platform's locales, so an app opens in the device's language on the first
  frame rather than waiting for a `didChangeLocales` that never comes.
* `L10nScope`: an `InheritedNotifier` that rebuilds dependents on a change,
  with a diagnostic that explains what to do when it is missing.
* `Locale` interop between Flutter and `L10nLocale`.
* Supports the generated `context.l10n` extension, named by
  `context_extension` in the configuration.
* `L10nController(current: ...)`: with `global_translations: true` the
  generated factory passes the cell behind `AppLocalizations.current`, and the
  controller installs its locale there before notifying and releases it on
  `dispose`.
