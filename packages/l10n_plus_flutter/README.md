# l10n_plus_flutter

Flutter integration for [`l10n_plus`](https://pub.dev/packages/l10n_plus).

```dart
void main() => runApp(
  L10nScope(
    controller: createAppLocalizationsController(),
    child: const App(),
  ),
);

class Screen extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Text(context.l10n.auth.login.title);
}
```

What it adds:

* `L10nController` — the single source of truth for the active locale.
  `setLocale` is synchronous, because nothing is loaded asynchronously in
  generated mode.
* `L10nScope` — an `InheritedNotifier` that rebuilds dependents on a change.
* `context.l10n` — the generated extension, named by `context_extension` in
  your configuration.
* `Locale` interop, and system-locale following.

A "System / English / Русский" settings screen is one call, with `null` for
"System":

```dart
// On start up: a code the app no longer supports parses to null = System.
controller.selectLocale(AppLocale.tryParse(prefs.getString('locale') ?? ''));

// On a tap:
controller.selectLocale(choice); // AppLocale.ru pins it, null follows the OS
```

`useSystemLocale()` with no argument reads the platform's locales itself.

There is deliberately **no `LocalizationsDelegate`**: `L10nScope` is already a
single source of truth, and a delegate would create a second path to the same
state. Add `GlobalMaterialLocalizations.delegates` for Flutter's own widgets —
that is not this package's job. It comes from `package:flutter_localizations`
before Flutter 3.47 and from
[`package:material_ui`](https://pub.dev/packages/material_ui) since; the old
one is deprecated in Flutter 3.47+.

Full guide and design notes: **the [repository README](https://github.com/Zalexei/l10n_plus#readme) and [`docs/architecture.md`](https://github.com/Zalexei/l10n_plus/blob/main/docs/architecture.md).**
