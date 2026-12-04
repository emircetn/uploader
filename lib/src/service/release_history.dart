import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:uploader/src/helper/git_helper.dart';
import 'package:uploader/src/model/release_record.dart';
import 'package:uploader/src/util/path_utils.dart';

/// Every build the uploader uploaded for an app, oldest first, in a file
/// outside the project so it outlives `flutter clean` and branch switches.
/// Nothing is ever removed from it: an entry is a few lines.
class ReleaseHistory {
  static const String defaultFolder = "~/.uploader/releases";

  final File file;

  ReleaseHistory(this.file);

  factory ReleaseHistory.forApp(
    String appName, {
    required String projectRoot,
    required Map<String, String> environment,
  }) => ReleaseHistory(
    File(
      "${PathUtils.resolve(defaultFolder, projectRoot: projectRoot, environment: environment)}/$appName.json",
    ),
  );

  /// The recorded builds, oldest first. Throws a [FormatException] for a
  /// file that is not one this class wrote.
  List<ReleaseRecord> load() {
    if (!file.existsSync()) return const [];
    try {
      final json = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      return [
        for (final release in json["releases"] as List<dynamic>)
          ReleaseRecord.fromJson(release as Map<String, dynamic>),
      ];
    } on FormatException catch (e) {
      throw FormatException("${file.path} is not valid JSON: ${e.message}");
    } on TypeError catch (e) {
      throw FormatException("${file.path} has an unexpected shape: $e");
    }
  }

  /// Adds [release] as the newest build. A build of the same version and
  /// number uploaded before, such as to App Distribution in an earlier run,
  /// is replaced.
  void record(ReleaseRecord release) {
    final updated = [
      ...load().where((r) => r.fullVersion != release.fullVersion),
      release,
    ];

    file.parent.createSync(recursive: true);
    final temporary = File("${file.path}.tmp");
    temporary.writeAsStringSync(
      const JsonEncoder.withIndent("  ").convert({
        "releases": [for (final r in updated) r.toJson()],
      }),
    );
    temporary.renameSync(file.path);
  }
}

/// A commit a job compares the build with, and how to name it.
class ReleasePoint {
  /// A version such as `2.7.0+175`, or the `jobsPreviousVersion` value it
  /// came from.
  final String label;
  final String commit;

  const ReleasePoint({required this.label, required this.commit});

  factory ReleasePoint.of(ReleaseRecord record) =>
      ReleasePoint(label: record.fullVersion, commit: record.gitCommit);

  String get description =>
      "$label (${commit.substring(0, commit.length.clamp(0, 7))})";
}

/// The two builds a run's jobs compare it with.
class ReleaseBaseline {
  /// The last build of the same version uploaded before this one or, for
  /// the first build of a version, [previousVersion].
  final ReleasePoint? previousBuild;

  /// The last build of the highest version below this one, or what
  /// `jobsPreviousVersion` names.
  final ReleasePoint? previousVersion;

  const ReleaseBaseline({this.previousBuild, this.previousVersion});

  /// Resolves the baseline of the build [version]+[buildNumber] from
  /// [records]. The build itself, if a run already recorded it, is never
  /// its own baseline. [previousVersionRef], a recorded version or a git
  /// ref, replaces the previous version; a value that is neither throws a
  /// [StateError].
  static ReleaseBaseline resolve({
    required List<ReleaseRecord> records,
    required String version,
    required String? buildNumber,
    required GitHelper git,
    String? previousVersionRef,
  }) {
    final current = ReleaseRecord.fullVersionOf(version, buildNumber);
    final others = records.where((r) => r.fullVersion != current).toList();

    final previousVersion = previousVersionRef != null
        ? _resolveRef(previousVersionRef, others, git)
        : _lastOfHighestBelow(version, others);

    final sameVersion = others.lastWhereOrNull((r) => r.version == version);

    return ReleaseBaseline(
      previousBuild: sameVersion != null
          ? ReleasePoint.of(sameVersion)
          : previousVersion,
      previousVersion: previousVersion,
    );
  }

  static ReleasePoint? _lastOfHighestBelow(
    String version,
    List<ReleaseRecord> records,
  ) {
    ReleaseRecord? best;
    for (final record in records) {
      if (compareVersions(record.version, version) >= 0) continue;
      if (best == null || compareVersions(record.version, best.version) >= 0) {
        best = record;
      }
    }
    return best == null ? null : ReleasePoint.of(best);
  }

  static ReleasePoint _resolveRef(
    String ref,
    List<ReleaseRecord> records,
    GitHelper git,
  ) {
    final recorded =
        records.lastWhereOrNull((r) => r.fullVersion == ref) ??
        records.lastWhereOrNull((r) => r.version == ref);
    if (recorded != null) return ReleasePoint.of(recorded);

    final commit = git.resolveCommit(ref);
    if (commit == null) {
      throw StateError(
        "uploader.jobsPreviousVersion $ref is neither an uploaded version "
        "nor a git commit, tag or branch",
      );
    }
    return ReleasePoint(label: ref, commit: commit);
  }
}

/// Orders dotted versions by their numbers: `2.10.0` comes after `2.9.1`. A
/// part that is not a number is compared as text.
int compareVersions(String a, String b) {
  final left = a.split(".");
  final right = b.split(".");
  for (var i = 0; i < left.length || i < right.length; i++) {
    final l = i < left.length ? left[i] : "0";
    final r = i < right.length ? right[i] : "0";
    final ln = int.tryParse(l);
    final rn = int.tryParse(r);
    final order = ln != null && rn != null ? ln.compareTo(rn) : l.compareTo(r);
    if (order != 0) return order;
  }
  return 0;
}
