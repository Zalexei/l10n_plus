#!/usr/bin/env bash
# Builds a fresh project with the newest build_runner the current SDK resolves,
# against this checkout's packages. The workspace lock pins an older `build`,
# so without this nothing checks the builder beside the current one.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/translations" "$dir/bin"

cat > "$dir/pubspec.yaml" <<YAML
name: smoke
environment:
  sdk: ^3.9.0
dependencies:
  l10n_plus: ^0.1.0
dev_dependencies:
  build_runner: any
  l10n_plus_builder: ^0.1.0
dependency_overrides:
  l10n_plus:
    path: $repo/packages/l10n_plus
  l10n_plus_builder:
    path: $repo/packages/l10n_plus_builder
  l10n_plus_generator:
    path: $repo/packages/l10n_plus_generator
YAML

cat > "$dir/l10n_plus.yaml" <<'YAML'
input_directory: translations
output_directory: lib/generated
base_locale: en
fallback_locale: en
flutter:
  enabled: false
YAML

echo '{"hello": "Hello {name}", "items": "{count, plural, one{# item} other{# items}}"}' \
  > "$dir/translations/en.json"

cat > "$dir/bin/main.dart" <<'DART'
import 'package:smoke/generated/app_localizations.g.dart';

void main() {
  final t = AppLocalizations.forLocale(AppLocale.en);
  print(t.hello(name: 'Ada'));
  print(t.items(count: 3));
}
DART

cd "$dir"
dart pub get
dart pub deps --style=list | grep -E '^- (build|build_runner) ' || true

# Without sources the builder must say so rather than succeed silently.
log="$(dart run build_runner build 2>&1)"
grep -q "l10n_plus.yaml exists, but build_runner cannot read it" <<<"$log" || {
  echo "$log"; echo "expected the sources warning"; exit 1; }

cat > build.yaml <<'YAML'
targets:
  $default:
    sources:
      - "$package$"
      - "lib/**"
      - "bin/**"
      - "translations/**"
      - "l10n_plus.yaml"
      - "pubspec.yaml"
YAML
dart run build_runner build
out="$(dart run bin/main.dart)"
[ "$out" = $'Hello Ada\n3 items' ] || { echo "unexpected output: $out"; exit 1; }
echo "builder smoke: ok"
