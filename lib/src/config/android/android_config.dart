import 'package:uploader/src/config/android/additional_bundle_config.dart';
import 'package:uploader/src/config/android/android_account_config.dart';
import 'package:uploader/src/enum/enums.dart';

final class AndroidConfig {
  final String packageName;
  final AndroidTrack track;
  final String? skslPath;
  final AndroidAccountConfig? accountConfig;
  final ReleaseStatus releaseStatus;

  /// Bundles of other modules uploaded in the same edit, each to its own
  /// form factor track. Empty leaves the upload exactly as it was.
  final List<AdditionalBundleConfig> additionalBundles;

  AndroidConfig({
    required this.packageName,
    this.track = AndroidTrack.internal,
    required this.skslPath,
    this.accountConfig,
    this.releaseStatus = ReleaseStatus.completed,
    this.additionalBundles = const [],
  });
}
