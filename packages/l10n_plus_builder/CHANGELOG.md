# Changelog

## 0.1.3

* Built on `l10n_plus_generator` 0.3.0. The generated code does not change.
* A translation file or `l10n_plus.yaml` that is not UTF-8 fails the build with
  an `unreadable_file` error naming the file. Before, `build_runner` printed
  only `FormatException: Missing extension byte`. A `pubspec.yaml` with a
  comment in another encoding is read anyway.

## 0.1.2

* Built on `l10n_plus_generator` 0.2.0. When `l10n_plus.yaml` leaves
  `flutter.enabled` out, the Flutter glue is generated only if the package's
  `pubspec.yaml` depends on `flutter`, so a Dart package no longer gets a glue
  file it cannot compile. The builder still needs `l10n_plus.yaml`; only the
  CLI works without one.

## 0.1.1

* Warns when `l10n_plus.yaml` or the translation files are on disk but not in
  the target's `sources`, and prints the `build.yaml` block to add. Before,
  `build_runner` reported a successful build and wrote nothing, and the only
  trace was an info line visible with `--verbose`.
* Checked beside the current `build_runner` 2.17 and `build` 5.0: CI now builds
  a fresh project with the newest `build_runner` the stable SDK resolves.

## 0.1.0

First release. A `build_runner` adapter over the same generator API the CLI
uses; both produce byte-identical output.

Accepts `build` 2.4 through 5, so it resolves beside any `build_runner` from
2.4 to the current one: the builder reads and writes through `BuildStep` and
nothing else, which none of those majors changed.

* Reads every translation file through `BuildStep`, so `build_runner` treats
  them as tracked inputs and rebuilds when one changes. `.json`, `.arb`,
  `.yaml` and `.yml` are all declared as required inputs.
* Finds translations in subdirectories, for projects that split a locale
  across several files.
* Outputs are declared in `build.yaml`, which is `build_runner`'s rule rather
  than something an adapter can hide; a file the generator wanted to write but
  could not is reported by name with the block to paste.
