/// Global application configuration and environment settings for IIECM Instructor Portal.
/// Values are supplied at build or run time via `--dart-define-from-file=.env.json` or `--dart-define`.
class AppConfig {
  AppConfig._();

  static const String appVersion = '1.0.0+1';
  static const String environment = 'development';

  /// Supabase project URL (e.g. https://ohflciajrdcrogqdxlvv.supabase.co)
  static const String supabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'https://ohflciajrdcrogqdxlvv.supabase.co',
  );

  /// Supabase public anon key (never use or expose service_role key)
  static const String supabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
    defaultValue: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Im9oZmxjaWFqcmRjcm9ncWR4bHZ2Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTMxNDg4NzMsImV4cCI6MjEwODcyNDg3M30.bYBispKH5JDEFTonSfYC_6p6EqBE45Lt5KiWzb5h0Dk',
  );

  /// Checks if both required Supabase parameters are supplied
  static bool get isSupabaseConfigured =>
      supabaseUrl.trim().isNotEmpty && supabaseAnonKey.trim().isNotEmpty;

  /// Debug-safe sanitized display of configuration state
  static String get configurationSummary {
    if (!isSupabaseConfigured) {
      return 'Supabase is not configured. Run with --dart-define-from-file=.env.json';
    }
    final uri = Uri.tryParse(supabaseUrl.trim());
    final host = uri?.host ?? 'configured-host';
    return 'Connected to $host with anon key (${supabaseAnonKey.trim().length} chars)';
  }
}
