import 'package:test/test.dart';
import 'package:uploader/src/enum/enums.dart';
import 'package:uploader/src/model/pubspec_parameters.dart';
import 'package:yaml/yaml.dart';

PubspecParameters parse(String yaml) =>
    PubspecParameters.fromPubspec(loadYaml(yaml) as Map);

void main() {
  group('defaults', () {
    final params = parse('''
uploader:
  platform: all
  uploadType: all
''');

    test('platform and upload type are read', () {
      expect(params.platform, AppPlatform.all);
      expect(params.uploadType, UploadType.all);
    });

    test('play store release defaults to a completed internal release', () {
      expect(params.androidTrack, AndroidTrack.internal);
      expect(params.androidReleaseStatus, ReleaseStatus.completed);
    });

    test('uploads are retried twice unless configured otherwise', () {
      expect(params.uploadRetryCount, 2);
    });

    test('optional lists stay null rather than empty', () {
      expect(params.extraBuildParameters, isNull);
      expect(params.appDistributionAndroidGroups, isNull);
      expect(params.appDistributionIosGroups, isNull);
      expect(params.appDistributionReleaseNotesPath, isNull);
      expect(params.appDistributionExtraBuildParameters, isNull);
      expect(params.storeExtraBuildParameters, isNull);
    });
  });

  test('a pubspec without an uploader section yields empty parameters', () {
    final params = parse('name: some_app\n');

    expect(params.platform, isNull);
    expect(params.uploadType, isNull);
    expect(params.extraBuildParameters, isNull);
    expect(params.uploadRetryCount, 2);
  });

  group('play store release controls', () {
    test('a draft release is read', () {
      final params = parse('''
uploader:
  platform: android
  uploadType: store
  playStoreConfig:
    track: beta
    releaseStatus: draft
''');

      expect(params.androidTrack, AndroidTrack.beta);
      expect(params.androidReleaseStatus, ReleaseStatus.draft);
    });

    test('an unknown status falls back to completed', () {
      final params = parse('''
uploader:
  playStoreConfig:
    releaseStatus: whatever
''');

      expect(params.androidReleaseStatus, ReleaseStatus.completed);
    });

    test('production is not a supported track', () {
      final params = parse('''
uploader:
  playStoreConfig:
    track: production
''');

      expect(params.androidTrack, AndroidTrack.internal);
      expect(
        AndroidTrack.values.map((track) => track.value),
        isNot(contains("production")),
      );
    });
  });

  group('app distribution groups', () {
    test('groups are read as plain lists', () {
      final params = parse('''
uploader:
  appDistributionConfig:
    androidGroups:
      - qa
      - internal
    iosGroups:
      - qa
''');

      expect(params.appDistributionAndroidGroups, ["qa", "internal"]);
      expect(params.appDistributionIosGroups, ["qa"]);
    });
  });

  test('release notes path is read from the app distribution section', () {
    final params = parse('''
uploader:
  appDistributionConfig:
    releaseNotesPath: notes.txt
''');

    expect(params.appDistributionReleaseNotesPath, "notes.txt");
  });

  group('upload retry count', () {
    test('an explicit count is honoured, including zero', () {
      expect(parse('uploader:\n  uploadRetryCount: 0\n').uploadRetryCount, 0);
      expect(parse('uploader:\n  uploadRetryCount: 5\n').uploadRetryCount, 5);
    });

    test('a negative count falls back to the default', () {
      expect(parse('uploader:\n  uploadRetryCount: -1\n').uploadRetryCount, 2);
    });
  });

  test('per target build parameters are read', () {
    final params = parse('''
uploader:
  extraBuildParameters:
    - --common
  appDistributionExtraBuildParameters:
    - --dart-define=APP_CHANNEL=staging
  storeExtraBuildParameters:
    - --store-only
''');

    expect(params.extraBuildParameters, ["--common"]);
    expect(params.appDistributionExtraBuildParameters, [
      "--dart-define=APP_CHANNEL=staging",
    ]);
    expect(params.storeExtraBuildParameters, ["--store-only"]);
  });

  test('per target build environments are read as strings', () {
    final params = parse('''
uploader:
  extraBuildEnvironment:
    COUNT: 2
  appDistributionExtraBuildEnvironment:
    FLUTTER_XCODE_STAGING: YES
    FLAG: true
  storeExtraBuildEnvironment:
    MODE: store
''');

    expect(params.extraBuildEnvironment, {'COUNT': '2'});
    expect(params.appDistributionExtraBuildEnvironment, {
      'FLUTTER_XCODE_STAGING': 'YES',
      'FLAG': 'YES',
    });
    expect(params.storeExtraBuildEnvironment, {'MODE': 'store'});
  });

  test('extra build parameters keep every element', () {
    final params = parse('''
uploader:
  extraBuildParameters:
    - --dart-define=A=1
    - --dart-define=B=2
''');

    expect(params.extraBuildParameters, [
      "--dart-define=A=1",
      "--dart-define=B=2",
    ]);
  });

  group('plugin stubs', () {
    test('each platform list is read', () {
      final params = parse('''
uploader:
  pluginStubs:
    all:
      - google_sign_in
    ios:
      - media_kit_libs_ios_video
''');

      expect(params.pluginStubs.strippedPlatforms, {
        "media_kit_libs_ios_video": AppPlatform.ios,
        "google_sign_in": AppPlatform.all,
      });
    });

    test('automatic stubs and the plugins they keep are read', () {
      final params = parse('''
uploader:
  pluginStubs:
    auto: true
    keep:
      - google_mobile_ads
''');

      expect(params.pluginStubs.auto, isTrue);
      expect(params.pluginStubs.keep, ["google_mobile_ads"]);
    });

    test('no pluginStubs key stubs nothing', () {
      expect(parse('uploader:\n  platform: all\n').pluginStubs.isEmpty, isTrue);
    });

    test('pruned assets are read per package', () {
      final params = parse('''
uploader:
  prunedAssets:
    paywall_kit:
      - assets/videos/**
''');

      expect(params.pluginStubs.prunedAssets, {
        "paywall_kit": ["assets/videos/**"],
      });
      expect(params.pluginStubs.isEmpty, isFalse);
    });

    test('pruned fonts are read per package', () {
      final params = parse('''
uploader:
  prunedFonts:
    phosphor_flutter:
      - PhosphorThin
''');

      expect(params.pluginStubs.prunedFonts, {
        "phosphor_flutter": ["PhosphorThin"],
      });
      expect(params.pluginStubs.isEmpty, isFalse);
    });

    test('a package entry that is not a list stops the parse', () {
      expect(
        () => parse('''
uploader:
  prunedFonts:
    phosphor_icons: PhosphorLight
'''),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            "message",
            contains("uploader.prunedFonts.phosphor_icons must be a list"),
          ),
        ),
      );
    });

    test('stubs are verified and plugins unchecked by default', () {
      final params = parse('uploader:\n  platform: all\n');

      expect(params.verifyPluginStubs, isTrue);
      expect(params.allowedPluginsPath, isNull);
    });

    test('the guard settings are read', () {
      final params = parse('''
uploader:
  allowedPluginsPath: tool/allowed_plugins.yaml
  verifyPluginStubs: false
''');

      expect(params.allowedPluginsPath, "tool/allowed_plugins.yaml");
      expect(params.verifyPluginStubs, isFalse);
    });
  });

  group('additionalBundles', () {
    PubspecParameters parseBundles(String bundles, {String track = ''}) =>
        parse('''
uploader:
  playStoreConfig:
    path: android/deploy_config.json
$track    additionalBundles:
$bundles
''');

    Matcher throwsMessage(String message) => throwsA(
      isA<FormatException>().having(
        (e) => e.message,
        "message",
        contains(message),
      ),
    );

    test('are empty when not configured', () {
      expect(
        parse('uploader:\n  platform: all\n').androidAdditionalBundles,
        isEmpty,
      );
    });

    test('a wear module follows the main track', () {
      final bundles = parseBundles('''
      - module: wear
        formFactor: wear
''').androidAdditionalBundles;

      expect(bundles, hasLength(1));
      final bundle = bundles.single;
      expect(bundle.module, "wear");
      expect(bundle.track, "wear:internal");
      expect(bundle.projectName, "wear");
    });

    test('the track can be overridden', () {
      final bundle = parseBundles('''
      - module: wear
        formFactor: wear
        track: wear:alpha
''').androidAdditionalBundles.single;

      expect(bundle.track, "wear:alpha");
    });

    test('a nested module builds under its last name', () {
      final bundle = parseBundles('''
      - module: features:wear
        formFactor: wear
''').androidAdditionalBundles.single;

      expect(bundle.projectName, "wear");
    });

    for (final mainTrack in AndroidTrack.values) {
      for (final formFactor in FormFactor.values) {
        test('${formFactor.value} on ${mainTrack.value} defaults to '
            '${formFactor.value}:${mainTrack.value}', () {
          final bundle = parseBundles('''
      - module: extra
        formFactor: ${formFactor.value}
''', track: '    track: ${mainTrack.value}\n').androidAdditionalBundles.single;

          expect(bundle.track, "${formFactor.value}:${mainTrack.value}");
        });
      }
    }

    test('a track of another form factor is rejected', () {
      expect(
        () => parseBundles('''
      - module: wear
        formFactor: wear
        track: internal
'''),
        throwsMessage("track must start with 'wear:', not internal"),
      );
    });

    test('an unknown form factor lists the valid ones', () {
      expect(
        () => parseBundles('''
      - module: wear
        formFactor: watch
'''),
        throwsMessage(
          "formFactor must be one of wear, tv, automotive, android_xr",
        ),
      );
    });

    test('a missing form factor is rejected', () {
      expect(
        () => parseBundles('      - module: wear\n'),
        throwsMessage("formFactor must be one of"),
      );
    });

    test('an empty module is rejected', () {
      expect(
        () => parseBundles('''
      - module: ""
        formFactor: wear
'''),
        throwsMessage("module must be a non-empty string"),
      );
      expect(
        () => parseBundles('      - formFactor: wear\n'),
        throwsMessage("additionalBundles[0].module is required"),
      );
    });

    test('an unknown key is rejected', () {
      expect(
        () => parseBundles('''
      - module: wear
        formFactor: wear
        bundlePath: build/wear.aab
'''),
        throwsMessage("unknown key(s) bundlePath"),
      );
    });

    test('a value that is not a list is rejected', () {
      expect(
        () => parseBundles('      module: wear\n'),
        throwsMessage("additionalBundles must be a list"),
      );
    });
  });
}
