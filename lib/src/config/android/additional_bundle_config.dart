/// A bundle of another Gradle module of the same app, such as a Wear OS app.
/// `flutter build appbundle` builds it with the app; it is uploaded in the
/// same Play edit and released on [track].
final class AdditionalBundleConfig {
  /// The Gradle module, as `settings.gradle` includes it, such as `wear`.
  final String module;

  /// The Play track, such as `wear:internal`.
  final String track;

  const AdditionalBundleConfig({required this.module, required this.track});

  /// The Gradle project name, which names the module's build folder.
  String get projectName => module.split(":").last;
}
