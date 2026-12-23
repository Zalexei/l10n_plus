# l10n_plus_generator

Reads JSON, ARB and YAML translations and writes a typed Dart API for them.
A `dev_dependency`: nothing here ships in an application.

```bash
dart pub add dev:l10n_plus_generator
dart run l10n_plus_generator init       # add the runtime, generate, print main.dart lines
```

Then:

```bash
dart run l10n_plus_generator generate           # write the generated files
dart run l10n_plus_generator generate --watch   # and again on every change
dart run l10n_plus_generator analyze            # validate only, non-zero on error
dart run l10n_plus_generator unused             # translations nothing uses
dart run l10n_plus_generator stats              # how long each message is, and where it is used
dart run l10n_plus_generator export             # hand off to a translator: csv, arb, po or xliff
dart run l10n_plus_generator import --from=...  # take it back, dry run until --write
dart run l10n_plus_generator check-overrides    # validate runtime override bundles
```

What it does:

* Full ICU: `{placeholder}`, `plural` (`=N`, categories, `offset:`),
  `select`, `selectordinal`, `#`, arbitrary nesting, apostrophe quoting.
* CLDR plural rules inlined per locale, so no rule table reaches your app.
* Numbers and dates through `package:intl`, imported **only** by generated
  files that actually format something — including explicit currency codes,
  symbols and fraction digits.
* Cross-locale validation against the base locale, which is the API contract.
* Diagnostics with file, line, column, key, what was expected and what was
  found. Never "Invalid message."

No configuration file is needed. Without `l10n_plus.yaml` the CLI reads the
first of `translations/`, `assets/translations/`, `assets/i18n/`,
`assets/l10n/`, `lib/l10n/`, `i18n/`, `l10n/` that holds translations: one
file per locale, one directory per locale, or one file per locale behind a
shared prefix (`app_en.arb`). The base locale is the one with the most
messages, and a tie goes to `en`. Each command says in one line what it
decided. Write `l10n_plus.yaml` to change any of it, and for `build_runner`,
which does not infer.

Translations may be split across many files, and output across one file per
locale.

Full guide, every option and the design notes: **the [repository README](https://github.com/Zalexei/l10n_plus#readme) and [`docs/architecture.md`](https://github.com/Zalexei/l10n_plus/blob/main/docs/architecture.md).**
