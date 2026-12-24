# Changelog

## 0.3.0

A minor version because `InterchangeFormat` has two more values. An
`l10n_plus.yaml` that worked with 0.2.x works unchanged, and so does the code
generated from it.

* **PO and XLIFF 1.2** in `export` and `import`: `--format=po` and
  `--format=xliff`. One file per translated locale, with the base text,
  descriptions and placeholders beside each translation. A plural stays one
  ICU message. `import` tells the format by the extension.
* `import` leaves out translations the file calls unfinished (`fuzzy` in PO,
  `new` and `needs-…` in XLIFF) and lists them, and warns with
  `stale_translation` when the base text is no longer the one a translation
  was made from.
* `import` refuses a PO or XLIFF file whose name and declared language
  contradict each other, and skips one in the base locale
  (`base_interchange_locale`).
* `import` no longer crashes when a file has two translations of one message.
  The first is taken, or the finished one when the other is a draft, with a
  `duplicate_interchange_key` warning.
* A translation file, `l10n_plus.yaml` or override bundle that is not UTF-8 is
  an `unreadable_file` error naming the file, in every command, instead of a
  crash. So is a file given to `import`. A Dart source or `pubspec.yaml` with
  a comment in another encoding is read anyway.
* `import` says how many translations already match, and suggests `--format`
  for a file whose extension does not say what it is.
* `InterchangeFormat` has two more values, so an exhaustive `switch` over it
  needs them. New dependency: `xml`.

## 0.2.1

* **`stats` command**: how long every message is in each locale, which
  translations are much longer than the base text, and the `file:line` of
  every use. `--key=auth.login.title` describes one message, `--out=stats.csv`
  writes the whole table. Uses are followed through variables, getters and
  parameters with a generated type inside one file; a message with no place
  found is not thereby unused.
* `unused` no longer reads folders whose name starts with a dot. `.fvm` links
  to a whole Flutter SDK and `ios/.symlinks` to the plugins, so a key sharing
  a name with anything in them counted as used, and the command read thousands
  of files that are not the project's. It may now report keys it missed.
* `unused` tells generated files by their header instead of skipping the whole
  output directory. With `output_directory: lib` it skipped the application
  itself and reported every key as unused.

## 0.2.0

A minor version because `FlutterConfig.enabled` changed type. An
`l10n_plus.yaml` that worked with 0.1.x works unchanged.

* **No configuration file needed for the CLI.** Without `l10n_plus.yaml`
  (and without `--config`), the CLI commands read the first of
  `translations/`, `assets/translations/`, `assets/i18n/`, `assets/l10n/`,
  `lib/l10n/`, `i18n/`, `l10n/` that holds translations, and say in one line
  what they decided. Files may be one per locale, one directory per locale
  (`file_pattern: "{locale}/{namespace}"`) or one per locale behind a shared
  prefix (`app_en.arb` without `@@locale` gives `file_pattern: "app_{locale}"`).
  The base locale is the one with the most messages; a tie goes to `en`, and
  a tie without `en` is a `missing_config` error naming the locales. A
  `--config` file that does not exist is still an error. `build_runner` still
  needs `l10n_plus.yaml`.
* **`flutter.enabled` follows the pubspec when left out**: the glue is
  generated when `pubspec.yaml` depends on `flutter` (or there is no
  pubspec), so a Dart project no longer gets a glue file and a
  `missing_flutter_dependency` warning for leaving the key out.
  `FlutterConfig.enabled` is now `bool?`; `dependsOnFlutter` is exported.
* **`init` command**: adds `l10n_plus_flutter` or `l10n_plus` with the
  `dart pub add` of the SDK running it, writes `translations/en.json` when
  the project has no translations and no `translations/` directory,
  generates, and prints the lines for `main.dart`. It writes no
  `l10n_plus.yaml`, and honours `--config` the way `generate` does.
* `localeMemberName` is exported: the locale enum member for a locale.

## 0.1.1

* `bidi_isolation: rtl` isolates interpolated values in the right-to-left
  locales only, so tests in the left-to-right ones compare plain strings. The
  decision is per generated class: an untranslated message on a Hebrew screen
  is isolated. Any value other than `true`, `false` or `rtl` is an error.
* `ignore_diagnostics` entries may name keys, and optionally locales:
  `{code: missing_plural_category, keys: [cards.byCount], locales: [ru]}`,
  for a warning that is a decision for one message rather than the project.
  `locales: [ru]` also covers `ru_RU`. A listed key no message has, or
  `locales` on a warning that is not reported per locale, is reported as
  `unused_ignore`. Applied by `generate`, the builder, `export`, `import` and
  `unused`.
* `unused` now applies `ignore_diagnostics`: a listed `unused_key` was
  reported anyway, because the scan reported outside the filtered collector.
* `Diagnostic.locale` names the locale a plural category warning is about.
* The `bidi_isolation_off` warning offers `rtl`.

## 0.1.0

First release.

**Formats.** JSON with nested keys, ARB (`@@locale`, `@key` metadata, dotted
keys) and YAML. A locale may be spread over any number of files, in any mix of
formats; `file_pattern` says where the locale sits in the path and whether the
file name becomes a namespace.

**ICU.** `{placeholder}`, `plural` with `=N`, CLDR categories and `offset:`,
`select`, `selectordinal`, `#`, arbitrary nesting and apostrophe quoting. An
explicit `=N` branch counts as covering a category the language defines as
that one value, which is the shape an ARB bundle exported from `gen_l10n` has.

**Plural rules.** Every language CLDR publishes: 222 cardinal and 107 ordinal,
compiled from CLDR 48 by `tool/update_cldr_plural_rules.dart` and inlined per
locale, so no rule table reaches an application. Checked against CLDR's own
`@integer` and `@decimal` samples and, where it has them, against
`package:intl` — two oracles, because each catches what the other misses. A
language CLDR does not know is reported rather than given English rules.

**Numbers and dates.** Named styles and `DateFormat` skeletons, explicit
currency codes (`{n, number, currency:USD}`), the `currency`/`simpleCurrency`
and `compactCurrency`/`compactSimpleCurrency` pairs, `decimalPercentPattern`,
and ARB's `symbol` and `decimalDigits`. The names `gen_l10n` writes —
`decimalPattern`, `percentPattern`, `scientificPattern` — are accepted as
spellings of the same styles, so an exported bundle needs no edits.
`package:intl` is imported only by generated files that actually format
something, and `format_plural_numbers` decides whether `#` is formatted. A
date formatted before `initialize<Class>Formatting()` has been awaited throws
an error naming that call.

**Validation.** Every locale is checked against the base locale, which is the
API contract. `fill_missing_from_base` lets a locale be incomplete, rendering
untranslated messages exactly as the base locale renders them;
`extra_keys: warn` lets a translation outlive the key it was written for.
`ignore_diagnostics` turns off warning codes a project has decided about —
warnings only, and the suppressed count is always printed.

**Output.** A typed nested API over a `const` object graph, deterministic byte
for byte, `dart_style` formatted, and analyzer-clean in a consumer's project.
Every generated top level name is claimed in one registry, so two keys that
would produce one class name are reported rather than emitted.
`file_per_locale` splits the library into one `part` per locale.

**Without a `BuildContext`.** `global_translations: true` adds
`AppLocalizations.current`, read from a cell the generated controller factory
installs its locale in, plus `setCurrentLocale` and `resetCurrent` for code
with no controller; `global_getter: t` adds a top level getter over it. A
snapshot, not a subscription, and documented as one. Off, the output is
unchanged.

**CLI.** `generate`, `analyze` and `unused`, all with diagnostics carrying
file, line, column, key, and what was expected versus found.
