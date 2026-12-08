## 1.4.1

- Fixed the process not exiting at the end of a run when `enableLogFileCreation` is on: the log file's Ctrl+C handler is now removed when the log is closed

## 1.4.0

### Wear OS and other form factors

- Added `playStoreConfig.additionalBundles`: bundles of other Gradle modules of the same app, such as a Wear OS app, are uploaded in the same Play edit as the Flutter bundle, each released on its form factor track (`wear:internal` by default for `track: internal`). The edit is committed only when every bundle and track went through. See "Wear OS and other form factors" in the README
- The modules are built by the store `flutter build appbundle` itself, whose Gradle task runs in every module that has it; the uploader finds each bundle in the module's build folder and removes bundles left by an earlier build first
- `formFactor`, `track` and unknown keys under `additionalBundles` are checked before anything is built; a track of another form factor is rejected
- The confirmation screen and `--dry-run` list each additional bundle with its track

### Jobs

- Added `jobs`: shell commands run once at the end of a run whose uploads all went through, after the project is restored from plugin stubs. A failing job warns unless `failOnError` is set. See "Jobs" in the README
- Every successful run records the build's version, number and commit in `~/.uploader/releases/<app>.json`. Jobs get the previous build of the same version and the previous version through placeholders such as `{previousBuildCommit}` and `{previousVersionCommit}`; a job whose placeholder has no value is skipped
- Added `jobsPreviousVersion` to name the previous version (a recorded version or a git ref) in place of the recorded one, and `--run-job` to run one job without building
- The confirmation screen lists the jobs with both baselines

## 1.3.0

### Crash symbols

- Added `symbols`: each build's `mapping.txt`, Crashlytics mapping file id, unstripped native libraries, dSYMs and `--split-debug-info` output are compressed into an archive outside the project as soon as the build ends, before the next build of the same run overwrites them. They are uploaded once the run's distribution uploads are done, so a crash reporter never holds back a release. See "Crash symbols" in the README
- Added `symbols.crashlytics`, `symbols.newRelic` and `symbols.commands`: archived symbols are sent to Firebase Crashlytics, to New Relic (Android mapping tagged with the build's New Relic build id, iOS dSYMs) or through any shell command. Each New Relic token's source, an environment variable or a key in a file, is written in `pubspec.yaml`; the token itself never is
- A symbol upload that still fails after its retries is recorded as pending and does not fail the run unless `failOnUploadError` is set. Added `--upload-symbols` to retry pending uploads without building
- Archived runs are filed under the version the build was given, `--build-name` and `--build-number` winning over `pubspec.yaml`
- Archived runs beyond `keepLast` (default 10) are removed, except up to `keepLast` more runs with an upload still pending. An upload that can never succeed, such as a mapping file without its Crashlytics mapping file id or a destination since removed from `symbols`, is recorded as skipped and does not hold its run
- Android symbols are read from the variant `--flavor` selects; `--split-debug-info` output is archived per platform; empty folders are treated as not produced
- New Relic uploads time out when they stall, scaled to the file size, and are retried
- Unknown keys under `symbols` stop the run before anything is built
- `--dry-run` masks `--apiKey` and `--apiIssuer` and prints the tester count instead of the list

## 1.2.0

### Trimming plugins and assets

- Added `pluginStubs`: the listed plugins lose their native side on `all`, `ios` or `android` for the run, through a copy of the package and a generated `pubspec_overrides.yaml`. The Dart API stays, so nothing stops compiling, and the project is restored when the run ends, fails or is interrupted. Nothing is committed. See "Trimming plugins and assets" in the README
- Added `pluginStubs.auto` and `pluginStubs.keep`: every plugin the code size analysis finds unreached from Dart is stubbed too, except the ones listed in `keep`, plugins the app's native code imports, plugins a staying plugin depends on or may load, and SDKs that work at startup (`firebase_*`, `appsflyer_sdk` and others)
- Added `verifyPluginStubs`, on by default: each platform a stub strips is built once with `--analyze-size`, and the run stops if a stubbed package still has Dart code in the AOT snapshot
- Added `--audit`: builds each platform once for code size analysis and reports which registered plugins the Dart code still reaches. Nothing is stubbed or uploaded
- Added `prunedAssets` and `prunedFonts`: asset files matching glob patterns and whole font families are left out of a package's bundle
- Added `allowedPluginsPath`: a run stops before building when a platform registers a plugin the file does not list, so a dependency update cannot add native code unnoticed
- Pub workspace members (`resolution: workspace`) are not supported by these options yet; a run that uses them stops before building

### Build environment

- Added `extraBuildEnvironment`, `appDistributionExtraBuildEnvironment` and `storeExtraBuildEnvironment`: environment variables a build process receives, merged like the build parameters. A `FLUTTER_XCODE_` build setting meant for testers no longer has to reach the store build. See "Build environment" in the README

## 1.1.0

### iOS

- After each IPA is built, the run now reports its payload size against the App Store's 200 MB over-the-air download limit. Within 15 MB of the limit it prints a warning, and over the limit an error, both listing the fifteen largest frameworks, bundles and asset folders so a build that grew says what grew. The check never stops a run and needs `unzip` on the `PATH`. See "iOS size check" in the README

## 1.0.0

First stable release. The API and the `pubspec.yaml` schema are now considered
stable and will follow semantic versioning.

- **BREAKING CHANGE**: Minimum Dart SDK is now 3.9.0 (Flutter 3.35), required by the updated Google APIs dependencies
- **BREAKING CHANGE**: The package is now a pure Dart package and no longer depends on the Flutter SDK. It can still be used as a `dev_dependency` in Flutter projects exactly as before
- Registered `uploader` as an executable, so it can be run with `dart run uploader`

### Dependencies

- Updated `googleapis` to 17.x and `googleapis_auth` to 2.x
- Widened the `dio` constraint to `^5.0.0` and added `args: ^2.5.0`, deliberately loose so the package does not clash with the host app's own pins

### Command line

- The process now exits with a non-zero status when the upload fails, so it can be used as a CI step
- Added `--yes` to skip the confirmation prompt, `--dry-run` to print every command without running it, plus `--help`

### Build parameters

- Added `appDistributionExtraBuildParameters` and `storeExtraBuildParameters`, applied on top of `extraBuildParameters` for that target's builds only. A flag meant for testers no longer has to reach the store binary
- Each target is now built separately on Android. Previously a single app bundle was produced and sent to both App Distribution and the Play Console, so the two could not differ. With `uploadType: all` in `abb` mode this now produces two bundles
- `uploadType: appDistribution` with `androidBuildType: apk` no longer builds an app bundle nobody uses
- The confirmation screen now prints the resolved build parameters per target before anything is built

### Play Console

- Added `releaseStatus` (`completed` or `draft`), so a release can be staged in the Play Console instead of going live immediately. Previously every release was published as `completed`

### Firebase App Distribution

- Added `androidGroups` and `iosGroups` for distributing to tester groups instead of listing individual testers

### Reliability

- Upload steps are now retried on failure, twice by default, configurable with `uploadRetryCount`. Builds are not retried
- Fixed `extraBuildParameters` being passed to `flutter build` as a single comma joined argument, which silently broke any configuration with more than one parameter
- Fixed the APK path resolving to the AAB output, which uploaded the wrong artifact when `androidBuildType` was `apk`
- Fixed a run reporting success when App Distribution was requested but the Firebase app id could not be resolved, so nothing was uploaded. The check now runs before the build instead of after
- `pubspec.yaml` is now parsed with the `yaml` package instead of line matching, which mistook any line containing `name:` for the project name and failed on versions without a build number
- Merged the duplicated `constant`/`constants` folders and added unit tests

## 0.1.4

- Android package name is now automatically retrieved, removing the need to provide it as a parameter
- Fixed a bug that occurred during the upload process to Firebase App Distribution

## 0.1.3

- Update readme

## 0.1.2

- Update readme

## 0.1.1

- **BREAKING CHANGE**: Replaced `androidConfig` and `iosConfig` with `playStoreConfig` and `testFlightConfig` for better platform-specific configuration clarity
- Enhanced project details display for better readability
- Added TestFlight and Play Store configuration improvements

## 0.1.0

- Added log system support to enable logging functionality.
- Added parallel upload support for faster upload processes.
- Updated config parameter types for improved flexibility and clarity.

## 0.0.9

- Update readme and packages

## 0.0.8

- Update readme

## 0.0.7

- removed unnecessary use of 'only' from enums

## 0.0.6

- Update readme

## 0.0.5

- Update description

## 0.0.4

- Add example

## 0.0.3

- Update readme

## 0.0.2

- All project files moved to the src folder

## 0.0.1

- First Release
