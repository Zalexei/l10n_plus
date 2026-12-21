/// Parser, validator and Dart code generator for `l10n_plus` translations.
///
/// The generator is a development time dependency: nothing here is meant to be
/// shipped inside an application.
library;

export 'src/config.dart' show BidiIsolation, FlutterConfig, L10nPlusConfig;
export 'src/diagnostic.dart'
    show Diagnostic, DiagnosticCollector, KeyedIgnore, Severity;
export 'src/inferred_config.dart'
    show
        InferredConfig,
        conventionalInputDirectories,
        findInputDirectory,
        inferConfig;
export 'src/interchange/bundle.dart'
    show InterchangeBundle, InterchangeEntry, InterchangeFormat;
export 'src/interchange/catalog.dart'
    show
        CatalogEntry,
        CatalogFile,
        CatalogMessage,
        LocaleCatalog,
        TranslationCatalog,
        TranslationFileFormat;
export 'src/interchange/csv.dart' show Csv, CsvException, CsvField;
export 'src/interchange/editor.dart'
    show InsertionPoint, TextEdit, TranslationEditor;
export 'src/interchange/exporter.dart'
    show ExportCoverage, ExportFile, ExportResult, TranslationExporter;
export 'src/interchange/importer.dart'
    show
        ImportChange,
        ImportResult,
        ImportedLocale,
        ImportedMessage,
        PendingWrite,
        TranslationImporter;
export 'src/overrides/override_bundle.dart'
    show OverrideBundle, OverrideBundleMessage, OverrideBundleText;
export 'src/overrides/override_checker.dart' show OverrideChecker;
export 'src/overrides/override_fingerprint.dart' show OverrideFingerprint;
export 'src/overrides/override_schema.dart'
    show OverrideCatalog, OverrideMessage, OverrideSchema, OverrideSlot;
export 'src/pipeline.dart'
    show
        GeneratedFile,
        GenerationResult,
        L10nPlusGenerator,
        LocaleCoverage,
        TranslationInput,
        dependsOnFlutter,
        localeMemberName;
export 'src/source/source_parser.dart' show TranslationSourceParser;
export 'src/stats/message_length.dart' show MessageLength;
export 'src/stats/translation_stats.dart'
    show MessageGrowth, MessageStats, TranslationStats;
export 'src/stats/usage_locator.dart'
    show ApiNames, UsageLocation, UsageLocator;
export 'src/validation/unused_key_scanner.dart'
    show DartSource, TranslationKey, UnusedKeyReport, UnusedKeyScanner;
