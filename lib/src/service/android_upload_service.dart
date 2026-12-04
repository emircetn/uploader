import 'dart:io';

import 'package:googleapis/androidpublisher/v3.dart';
import 'package:googleapis_auth/auth_io.dart';
import 'package:uploader/src/config/android/additional_bundle_config.dart';
import 'package:uploader/src/config/android/android_account_config.dart';
import 'package:uploader/src/config/uploader_config.dart';
import 'package:uploader/src/constants/path_constants.dart';
import 'package:uploader/src/enum/enums.dart';
import 'package:uploader/src/service/process_service.dart';
import 'package:uploader/src/service/symbol/symbol_service.dart';
import 'package:uploader/src/util/printer.dart';
import 'package:uploader/src/util/retry_utils.dart';

class AndroidUploadService {
  final UploaderConfig config;

  /// Archives and uploads each build's symbols; null when `symbols` is not
  /// configured.
  final SymbolService? symbolService;

  final ProcessService processService;

  /// Opens the Play Developer API; replaced in tests.
  final Future<AndroidPublisherApi> Function(AndroidAccountConfig)
  _createPublisher;

  AndroidUploadService(
    this.config, {
    this.symbolService,
    ProcessService? processService,
    Future<AndroidPublisherApi> Function(AndroidAccountConfig)? createPublisher,
  }) : processService =
           processService ?? ProcessService(dryRun: config.isDryRun),
       _createPublisher = createPublisher ?? _playPublisher;

  List<AdditionalBundleConfig> get _additionalBundles =>
      config.playStoreConfig!.additionalBundles;

  Future<bool> upload(String? firebaseAppId) async {
    Printer.infoAndroid(
      "[android] UPLOAD PROCESS STARTED FOR ANDROID",
      bold: true,
    );
    final uploadType = config.uploadType;

    if (uploadType.availableOnAppDistribution && firebaseAppId == null) {
      return Printer.error(
        "[android] app distribution was requested but the firebase app id "
        "could not be resolved",
      );
    }

    if (uploadType.availableOnAppDistribution) {
      final isSuccess = await uploadToAppDistribution(
        firebaseAppId: firebaseAppId!,
      );
      if (!isSuccess) return false;
    }

    if (uploadType.availableOnStore) {
      // Built separately from the App Distribution artifact so the two can
      // carry different parameters. In abb mode that means two bundles when
      // both targets are requested. Its Gradle bundle task runs without a
      // project, so every module with that task, such as a Wear OS app, is
      // built too; old bundles are removed first so the found ones are new.
      if (!config.isDryRun) {
        for (final bundle in _additionalBundles) {
          for (final file in _bundlesOf(bundle)) {
            file.deleteSync();
          }
        }
      }
      if (!await buildAbb(BuildTarget.store)) return false;
      if (!config.isDryRun) {
        for (final bundle in _additionalBundles) {
          if (_bundlesOf(bundle).length != 1) {
            return Printer.error(
              "[android] process cannot continue because the build did not "
              "write one ${bundle.module} bundle. Check that settings.gradle "
              "includes it and, with --flavor, that it has the same flavor",
            );
          }
        }
      }

      final isSuccess = await uploadToPlayConsole(
        accountConfig: config.playStoreConfig!.accountConfig!,
      );
      if (!isSuccess) return false;
    }

    Printer.success(
      "[android] UPLOAD PROCESS COMPLETED FOR ANDROID",
      bold: true,
    );
    return true;
  }

  Future<bool> buildAbb(BuildTarget target) async {
    Printer.infoAndroid("[android] abb building...");

    final isSuccess = await processService.buildAbb(
      skslPath: config.playStoreConfig!.skslPath,
      extraBuildParameters: config.buildParametersFor(target),
      environment: config.buildEnvironmentFor(target),
    );

    if (!isSuccess) {
      return Printer.error(
        "[android] process cannot continue because "
        "ABB file could not be created",
      );
    }

    Printer.success(
      "[android] ABB file created: "
      "${PathConstants.abbPath}",
    );

    return await _handleSymbols(target);
  }

  /// The bundles in [bundle]'s build folder: under the root `build/` when
  /// `android/build.gradle` moves it there, as the Flutter template does, or
  /// under the module.
  List<File> _bundlesOf(AdditionalBundleConfig bundle) => [
    for (final path in [
      "build/${bundle.projectName}/outputs/bundle",
      "android/${bundle.projectName}/build/outputs/bundle",
    ])
      if (Directory(path).existsSync())
        ...Directory(path)
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => file.path.endsWith(".aab")),
  ];

  Future<bool> buildApk() async {
    Printer.infoAndroid("[android] apk building...");

    final isSuccess = await processService.buildApk(
      extraBuildParameters: config.buildParametersFor(
        BuildTarget.appDistribution,
      ),
      environment: config.buildEnvironmentFor(BuildTarget.appDistribution),
    );

    if (!isSuccess) {
      return Printer.error(
        "[android] process cannot continue because "
        "APK file could not be created",
      );
    }

    Printer.success(
      "[android] APK file created: "
      "${PathConstants.apkPath}",
    );

    return await _handleSymbols(BuildTarget.appDistribution);
  }

  /// Runs right after a build, before anything else can overwrite what it
  /// left in `build/`.
  Future<bool> _handleSymbols(BuildTarget target) async {
    final symbolService = this.symbolService;
    if (symbolService == null) return true;
    return await symbolService.handleBuild(
      platform: AppPlatform.android,
      target: target,
      buildParameters: config.buildParametersFor(target),
    );
  }

  Future<bool> uploadToAppDistribution({required String firebaseAppId}) async {
    final appDistributionConfig = config.appDistributionConfig!;

    if (appDistributionConfig.androidBuildType.isApk) {
      if (!await buildApk()) return false;

      Printer.infoAndroid("[android] apk uploading to app distribution...");

      final isSuccess = await RetryUtils.run(
        () => processService.uploadApkToAppDistribution(
          firebaseAppId: firebaseAppId,
          testers: appDistributionConfig.androidTesters,
          groups: appDistributionConfig.androidGroups,
          releaseNotes: appDistributionConfig.formattedReleaseNotes,
        ),
        retryCount: config.uploadRetryCount,
        label: "[android] apk upload to app distribution",
      );
      if (!isSuccess) {
        return Printer.error(
          "[android] process cannot continue because "
          "APK file could not be uploaded to distribution",
        );
      }

      return Printer.success("[android] APK file uploaded to app distribution");
    } else {
      if (!await buildAbb(BuildTarget.appDistribution)) return false;

      Printer.infoAndroid("[android] abb uploading to app distribution...");

      final isSuccess = await RetryUtils.run(
        () => processService.uploadAbbToAppDistribution(
          firebaseAppId: firebaseAppId,
          testers: appDistributionConfig.androidTesters,
          groups: appDistributionConfig.androidGroups,
          releaseNotes: appDistributionConfig.formattedReleaseNotes,
        ),
        retryCount: config.uploadRetryCount,
        label: "[android] abb upload to app distribution",
      );
      if (!isSuccess) {
        return Printer.error(
          "[android] process cannot continue because "
          "ABB file could not be uploaded to app distribution",
        );
      }
      return Printer.success("[android] ABB file uploaded to app distribution");
    }
  }

  Future<bool> uploadToPlayConsole({
    required AndroidAccountConfig accountConfig,
  }) async {
    Printer.infoAndroid("[android] abb uploading to play console...");

    final playStoreConfig = config.playStoreConfig!;

    if (config.isDryRun) {
      Printer.info(
        "[android] would upload ${PathConstants.abbRelativePath} to "
        "${playStoreConfig.packageName} on track "
        "'${playStoreConfig.track.value}' with status "
        "'${playStoreConfig.releaseStatus.value}'",
      );
      for (final bundle in _additionalBundles) {
        Printer.info(
          "[android] would upload the ${bundle.module} bundle on track "
          "'${bundle.track}' in the same edit",
        );
      }
      return true;
    }

    return await RetryUtils.run(
      () => _uploadToPlayConsole(accountConfig),
      retryCount: config.uploadRetryCount,
      label: "[android] abb upload to play console",
    );
  }

  /// Uploads every bundle and releases each on its track in one edit, which
  /// is committed only when all of them succeeded.
  Future<bool> _uploadToPlayConsole(AndroidAccountConfig accountConfig) async {
    final playStoreConfig = config.playStoreConfig!;
    final packageName = playStoreConfig.packageName;
    final status = playStoreConfig.releaseStatus.value;
    final tracks = [
      (track: playStoreConfig.track.value, file: File(PathConstants.abbPath)),
      for (final bundle in _additionalBundles)
        (track: bundle.track, file: _bundlesOf(bundle).single),
    ];

    try {
      final androidPublisher = await _createPublisher(accountConfig);

      final editId = (await androidPublisher.edits.insert(
        AppEdit(),
        packageName,
      )).id;
      if (editId == null) return false;

      final versionCodes = [
        for (final (track: _, :file) in tracks)
          (await androidPublisher.edits.bundles.upload(
            packageName,
            editId,
            uploadMedia: Media(file.openRead(), await file.length()),
          )).versionCode,
      ];

      for (final (index, (:track, file: _)) in tracks.indexed) {
        await androidPublisher.edits.tracks.update(
          Track(
            track: track,
            releases: [
              TrackRelease(
                versionCodes: ["${versionCodes[index]}"],
                status: status,
              ),
            ],
          ),
          packageName,
          editId,
          track,
        );
      }

      await androidPublisher.edits.commit(packageName, editId);
    } catch (e) {
      Printer.error("$e");
      return Printer.error(
        "[android] process cannot continue because "
        "ABB file could not be uploaded to play console",
      );
    }

    return Printer.success(
      "ABB file uploaded to Play Console "
      "(track: ${tracks.map((t) => t.track).join(", ")}, status: $status)",
    );
  }

  static Future<AndroidPublisherApi> _playPublisher(
    AndroidAccountConfig accountConfig,
  ) async => AndroidPublisherApi(await _createCredentials(accountConfig));

  static Future<AutoRefreshingAuthClient> _createCredentials(
    AndroidAccountConfig accountConfig,
  ) async {
    return await clientViaServiceAccount(
      ServiceAccountCredentials(
        accountConfig.clientEmail,
        ClientId(accountConfig.clientId),
        accountConfig.privateKey,
      ),
      ['https://www.googleapis.com/auth/androidpublisher'],
    );
  }
}
