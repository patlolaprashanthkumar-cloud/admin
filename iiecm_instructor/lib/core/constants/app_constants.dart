/// Institutional Constants for IIECM Instructor Application
class AppConstants {
  AppConstants._();

  static const String appName = 'IIECM Instructor';
  static const String institutionName = 'Indian Institute of Emergency & Critical Care Medicine';
  static const String portalTitle = 'Faculty & Course Management Portal';

  // Auth Redirects
  static const String authCallbackUrl = 'https://auth.iiecm.org/auth/callback';
  static const String passwordResetUrl = 'https://auth.iiecm.org/reset-password';

  // Animation durations
  static const Duration shortAnimation = Duration(milliseconds: 200);
  static const Duration mediumAnimation = Duration(milliseconds: 350);

  // Pagination defaults
  static const int defaultPageSize = 25;
}
