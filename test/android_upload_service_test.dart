import 'dart:convert';
import 'dart:io';

import 'package:googleapis/androidpublisher/v3.dart';
import 'package:test/fake.dart';
import 'package:test/test.dart';
import 'package:uploader/src/config/android/additional_bundle_config.dart';
import 'package:uploader/src/config/android/android_account_config.dart';
import 'package:uploader/src/config/android/android_config.dart';
import 'package:uploader/src/config/uploader_config.dart';
import 'package:uploader/src/enum/enums.dart';
import 'package:uploader/src/service/android_upload_service.dart';
import 'package:uploader/src/service/process_service.dart';

const wear = AdditionalBundleConfig(module: "wear", track: "wear:internal");

void writeBundle(String path, String content) => File(path)
  ..createSync(recursive: true)
  ..writeAsStringSync(content);

/// Stands in for `flutter build appbundle`, whose Gradle run also builds
/// every module with the same bundle task: each bundle it writes names its
/// module in its content.
class FakeProcessService extends ProcessService {
  final List<String> log;
  final bool writesWearBundle;

  FakeProcessService(this.log, {this.writesWearBundle = true});

  @override
  Future<bool> buildAbb({
    String? skslPath,
    List<String>? extraBuildParameters,
    Map<String, String>? environment,
  }) async {
    log.add("flutter build appbundle");
    final root = Directory.current.path;
    writeBundle(
      "$root/build/app/outputs/bundle/release/app-release.aab",
      "app",
    );
    if (writesWearBundle) {
      writeBundle(
        "$root/build/wear/outputs/bundle/release/wear-release.aab",
        "wear",
      );
    }
    return true;
  }
}

class FakePublisher extends Fake implements AndroidPublisherApi {
  @override
  final FakeEdits edits;

  FakePublisher(this.edits);
}

/// Records each call as a line in [log]; a bundle's version code is read
/// from [versionCodes] by the content [FakeProcessService] gave it.
class FakeEdits extends Fake implements EditsResource {
  final List<String> log;

  @override
  late final FakeBundles bundles = FakeBundles(this);
  @override
  late final FakeTracks tracks = FakeTracks(this);

  final Map<String, int> versionCodes = {"app": 10, "wear": 100000010};
  final String? failingUpload;
  final String? failingTrack;

  FakeEdits(this.log, {this.failingUpload, this.failingTrack});

  @override
  Future<AppEdit> insert(
    AppEdit request,
    String packageName, {
    String? $fields,
  }) async {
    log.add("insert $packageName");
    return AppEdit(id: "edit-1");
  }

  @override
  Future<AppEdit> commit(
    String packageName,
    String editId, {
    String? changesInReviewBehavior,
    bool? changesNotSentForReview,
    String? $fields,
  }) async {
    log.add("commit $editId");
    return AppEdit(id: editId);
  }
}

class FakeBundles extends Fake implements EditsBundlesResource {
  final FakeEdits edits;

  FakeBundles(this.edits);

  @override
  Future<Bundle> upload(
    String packageName,
    String editId, {
    bool? ackBundleInstallationWarning,
    String? deviceTierConfigId,
    String? $fields,
    UploadOptions uploadOptions = UploadOptions.defaultOptions,
    Media? uploadMedia,
  }) async {
    final content = await utf8.decodeStream(uploadMedia!.stream);
    edits.log.add("upload $content to $editId");
    if (content == edits.failingUpload) throw Exception("upload failed");
    return Bundle(versionCode: edits.versionCodes[content]);
  }
}

class FakeTracks extends Fake implements EditsTracksResource {
  final FakeEdits edits;

  FakeTracks(this.edits);

  @override
  Future<Track> update(
    Track request,
    String packageName,
    String editId,
    String track, {
    String? $fields,
  }) async {
    final release = request.releases!.single;
    edits.log.add(
      "release ${release.versionCodes!.single} on ${request.track} "
      "as ${release.status}",
    );
    if (track == edits.failingTrack) throw Exception("Track not found");
    return request;
  }
}

void main() {
  late Directory root;
  late Directory previousCurrent;
  late List<String> log;

  setUp(() {
    previousCurrent = Directory.current;
    root = Directory.systemTemp.createTempSync("android_upload_");
    Directory.current = root;
    log = [];
  });

  tearDown(() {
    Directory.current = previousCurrent;
    root.deleteSync(recursive: true);
  });

  UploaderConfig config({
    List<AdditionalBundleConfig> additionalBundles = const [wear],
    Map<String, String>? storeEnvironment,
  }) => UploaderConfig(
    uploadType: UploadType.store,
    platform: AppPlatform.android,
    playStoreConfig: AndroidConfig(
      packageName: "com.example.app",
      skslPath: null,
      accountConfig: AndroidAccountConfig(
        clientEmail: "uploader@example.com",
        clientId: "1",
        privateKey: "key",
      ),
      additionalBundles: additionalBundles,
    ),
    storeExtraBuildEnvironment: storeEnvironment,
    useParallelUpload: false,
    enableLogFileCreation: false,
    uploadRetryCount: 0,
  );

  AndroidUploadService service(
    UploaderConfig config, {
    FakeProcessService? process,
    FakeEdits? edits,
  }) => AndroidUploadService(
    config,
    processService: process ?? FakeProcessService(log),
    createPublisher: (_) async => FakePublisher(edits ?? FakeEdits(log)),
  );

  group('upload', () {
    test('uploads the wear bundle the Flutter build wrote in the same edit, '
        'committed last', () async {
      expect(await service(config()).upload(null), isTrue);

      expect(log, [
        "flutter build appbundle",
        "insert com.example.app",
        "upload app to edit-1",
        "upload wear to edit-1",
        "release 10 on internal as completed",
        "release 100000010 on wear:internal as completed",
        "commit edit-1",
      ]);
    });

    test('without additional bundles the upload is as before', () async {
      expect(
        await service(config(additionalBundles: const [])).upload(null),
        isTrue,
      );

      expect(log, [
        "flutter build appbundle",
        "insert com.example.app",
        "upload app to edit-1",
        "release 10 on internal as completed",
        "commit edit-1",
      ]);
    });

    test('a failed wear upload leaves the edit uncommitted', () async {
      final edits = FakeEdits(log, failingUpload: "wear");

      expect(await service(config(), edits: edits).upload(null), isFalse);
      expect(log, contains("upload wear to edit-1"));
      expect(log.where((line) => line.startsWith("commit")), isEmpty);
    });

    test('a wear track that cannot be released leaves the edit '
        'uncommitted', () async {
      final edits = FakeEdits(log, failingTrack: "wear:internal");

      expect(await service(config(), edits: edits).upload(null), isFalse);
      expect(log, contains("release 100000010 on wear:internal as completed"));
      expect(log.where((line) => line.startsWith("commit")), isEmpty);
    });

    test('a missing wear bundle stops before anything is uploaded', () async {
      final process = FakeProcessService(log, writesWearBundle: false);

      expect(await service(config(), process: process).upload(null), isFalse);
      expect(log, ["flutter build appbundle"]);
    });

    test('a bundle left by an earlier build is not uploaded', () async {
      writeBundle(
        "${root.path}/android/wear/build/outputs/bundle/release/"
            "wear-release.aab",
        "stale",
      );
      final process = FakeProcessService(log, writesWearBundle: false);

      expect(await service(config(), process: process).upload(null), isFalse);
      expect(log.where((line) => line.startsWith("insert")), isEmpty);
    });
  });
}
