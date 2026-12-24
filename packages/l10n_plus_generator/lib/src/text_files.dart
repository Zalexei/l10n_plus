import 'dart:convert';
import 'dart:io';

import 'diagnostic.dart';

/// What to say about a file that could not be read as text.
///
/// Dart reports bytes that are not UTF-8 the way it reports a file it may not
/// open, except that only the second comes from the operating system.
Diagnostic unreadableFile(String path, FileSystemException error) {
  final cause = error.osError;
  return Diagnostic.error(
    code: 'unreadable_file',
    message: cause == null
        ? 'Could not read "$path" as UTF-8 text.'
        : 'Could not read "$path": ${cause.message}.',
    details: cause == null ? 'Save it in UTF-8 and try again.' : null,
  );
}

/// The text of [file], with `U+FFFD` for every byte that is not UTF-8.
///
/// For files searched for names rather than read for their text: Dart sources
/// and `pubspec.yaml`. What is looked for there is ASCII, and a comment in an
/// old encoding is no reason to stop. Never for a translation, which would
/// reach the user with the damage in it.
String readLeniently(File file) =>
    utf8.decode(file.readAsBytesSync(), allowMalformed: true);
