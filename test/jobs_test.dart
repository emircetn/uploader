import 'dart:io';

import 'package:test/test.dart';
import 'package:uploader/src/enum/enums.dart';
import 'package:uploader/src/helper/git_helper.dart';
import 'package:uploader/src/model/job_config.dart';
import 'package:uploader/src/model/pubspec_parameters.dart';
import 'package:uploader/src/model/release_record.dart';
import 'package:uploader/src/service/job_service.dart';
import 'package:uploader/src/service/process_service.dart';
import 'package:uploader/src/service/release_history.dart';
import 'package:uploader/src/util/command_template.dart';
import 'package:yaml/yaml.dart';

ReleaseRecord record(String fullVersion, [String? commit]) {
  final [version, ...rest] = fullVersion.split("+");
  return ReleaseRecord(
    version: version,
    buildNumber: rest.firstOrNull,
    gitCommit: commit ?? "commit-$fullVersion",
    uploadedAt: DateTime(2026),
  );
}

/// A git that knows only the refs in [refs].
GitHelper gitWith([Map<String, String> refs = const {}]) =>
    GitHelper.withRunner((arguments) {
      if (arguments.first == "rev-parse" &&
          arguments.last.endsWith("^{commit}")) {
        final ref = arguments.last.replaceFirst("^{commit}", "");
        return refs[ref];
      }
      if (arguments case ["rev-parse", "HEAD"]) return "head-commit";
      return null;
    });

ReleaseBaseline resolve(
  List<String> recorded,
  String current, {
  String? previousVersionRef,
  Map<String, String> refs = const {},
}) {
  final [version, ...rest] = current.split("+");
  return ReleaseBaseline.resolve(
    records: [for (final r in recorded) record(r)],
    version: version,
    buildNumber: rest.firstOrNull,
    git: gitWith(refs),
    previousVersionRef: previousVersionRef,
  );
}

JobContext contextWith(ReleaseBaseline baseline) => JobContext(
  appName: "app",
  version: "2.7.0",
  buildNumber: "176",
  gitCommit: "head-commit",
  platform: AppPlatform.all,
  uploadType: UploadType.store,
  baseline: baseline,
);

void main() {
  group('compareVersions', () {
    for (final (a, b, order) in [
      ("2.7.0", "2.6.3", 1),
      ("2.6.3", "2.7.0", -1),
      ("2.10.0", "2.9.9", 1),
      ("2.7", "2.7.0", 0),
      ("2.7.1", "2.7", 1),
      ("1.0.0", "1.0.0", 0),
    ]) {
      test('$a against $b is $order', () {
        expect(compareVersions(a, b).sign, order);
      });
    }
  });

  group('ReleaseBaseline.resolve', () {
    test('nothing recorded leaves both empty', () {
      final baseline = resolve([], "2.7.0+174");
      expect(baseline.previousBuild, isNull);
      expect(baseline.previousVersion, isNull);
    });

    test('the first build of a version compares with the last build of '
        'the version before, twice', () {
      final baseline = resolve(["2.6.3+170", "2.6.3+173"], "2.7.0+174");
      expect(baseline.previousVersion?.label, "2.6.3+173");
      expect(baseline.previousBuild?.label, "2.6.3+173");
    });

    test('a later build compares with the build before it and with the '
        'previous version', () {
      final baseline = resolve([
        "2.6.3+173",
        "2.7.0+174",
        "2.7.0+175",
      ], "2.7.0+176");
      expect(baseline.previousBuild?.label, "2.7.0+175");
      expect(baseline.previousVersion?.label, "2.6.3+173");
    });

    test('a build already recorded is never its own baseline', () {
      final baseline = resolve([
        "2.6.3+173",
        "2.7.0+175",
        "2.7.0+176",
      ], "2.7.0+176");
      expect(baseline.previousBuild?.label, "2.7.0+175");
    });

    test('a hotfix of an older version uploaded later is the previous '
        'version, not the previous build', () {
      final baseline = resolve([
        "2.6.3+173",
        "2.7.0+174",
        "2.6.4+180",
      ], "2.7.0+175");
      expect(baseline.previousBuild?.label, "2.7.0+174");
      expect(baseline.previousVersion?.label, "2.6.4+180");
    });

    test('versions are ordered by number, not text', () {
      final baseline = resolve(["2.10.0+5", "2.9.0+9"], "2.11.0+1");
      expect(baseline.previousVersion?.label, "2.10.0+5");
    });

    test('higher versions are never a baseline', () {
      final baseline = resolve(["2.8.0+190"], "2.7.0+176");
      expect(baseline.previousBuild, isNull);
      expect(baseline.previousVersion, isNull);
    });

    group('jobsPreviousVersion', () {
      test('a recorded version is its last build', () {
        final baseline = resolve(
          ["2.6.2+160", "2.6.3+170", "2.6.3+173", "2.7.0+175"],
          "2.7.0+176",
          previousVersionRef: "2.6.2",
        );
        expect(baseline.previousVersion?.label, "2.6.2+160");
        expect(baseline.previousBuild?.label, "2.7.0+175");
      });

      test('a recorded build is that build', () {
        final baseline = resolve(
          ["2.6.3+170", "2.6.3+173"],
          "2.7.0+176",
          previousVersionRef: "2.6.3+170",
        );
        expect(baseline.previousVersion?.commit, "commit-2.6.3+170");
      });

      test('a git ref is resolved to its commit', () {
        final baseline = resolve(
          [],
          "2.7.0+176",
          previousVersionRef: "2.6.3",
          refs: {"2.6.3": "tag-commit"},
        );
        expect(baseline.previousVersion?.label, "2.6.3");
        expect(baseline.previousVersion?.commit, "tag-commit");
      });

      test('is the previous build too when the version has no earlier '
          'build', () {
        final baseline = resolve(
          [],
          "2.7.0+176",
          previousVersionRef: "abc123",
          refs: {"abc123": "full-abc123"},
        );
        expect(baseline.previousBuild?.commit, "full-abc123");
      });

      test('a value naming nothing stops the run', () {
        expect(
          () => resolve([], "2.7.0+176", previousVersionRef: "nope"),
          throwsStateError,
        );
      });
    });
  });

  group('ReleaseHistory', () {
    late Directory temp;
    late ReleaseHistory history;

    setUp(() {
      temp = Directory.systemTemp.createTempSync("uploader_jobs_test_");
      history = ReleaseHistory(File("${temp.path}/releases/app.json"));
    });

    tearDown(() => temp.deleteSync(recursive: true));

    test('a missing file is an empty history', () {
      expect(history.load(), isEmpty);
    });

    test('records are kept in upload order across loads', () {
      history.record(record("2.6.3+173", "a"));
      history.record(record("2.7.0+174", "b"));

      expect(
        [for (final r in history.load()) r.fullVersion],
        ["2.6.3+173", "2.7.0+174"],
      );
      expect(history.load().last.gitCommit, "b");
    });

    test('uploading a build again replaces it and makes it the newest', () {
      history.record(record("2.7.0+174", "a"));
      history.record(record("2.7.0+175", "b"));
      history.record(record("2.7.0+174", "c"));

      expect([for (final r in history.load()) r.gitCommit], ["b", "c"]);
    });

    test('a build without a number round-trips', () {
      history.record(record("2.7.0"));
      expect(history.load().single.buildNumber, isNull);
    });

    test('a file it did not write is reported, not overwritten', () {
      history.file
        ..createSync(recursive: true)
        ..writeAsStringSync("not json");

      expect(history.load, throwsFormatException);
      expect(() => history.record(record("2.7.0+1")), throwsFormatException);
      expect(history.file.readAsStringSync(), "not json");
    });
  });

  group('uploader.jobs', () {
    PubspecParameters parse(String jobs) => PubspecParameters.fromPubspec(
      loadYaml('''
uploader:
  platform: all
  uploadType: all
  jobs:
$jobs
''')
          as Map,
    );

    test('is empty when not configured', () {
      final params = PubspecParameters.fromPubspec(
        loadYaml("uploader:\n  platform: all\n") as Map,
      );
      expect(params.jobs, isEmpty);
    });

    test('reads name, run and failOnError, which defaults to false', () {
      final jobs = parse('''
    - name: langChanges
      run: dart tool/lang_changes.dart --from {previousBuildCommit}
    - name: strict
      run: "true"
      failOnError: true
''').jobs;

      expect(jobs.first.name, "langChanges");
      expect(
        jobs.first.run,
        "dart tool/lang_changes.dart --from {previousBuildCommit}",
      );
      expect(jobs.first.failOnError, isFalse);
      expect(jobs.last.failOnError, isTrue);
    });

    test('jobsPreviousVersion is read when jobs are configured', () {
      final params = PubspecParameters.fromPubspec(
        loadYaml('''
uploader:
  jobsPreviousVersion: 2.6.3
  jobs:
    - {name: a, run: echo}
''')
            as Map,
      );
      expect(params.jobsPreviousVersion, "2.6.3");
    });

    test('jobsPreviousVersion read as a number asks for quotes', () {
      expect(
        () => PubspecParameters.fromPubspec(
          loadYaml(
                "uploader:\n  jobsPreviousVersion: 2.7\n  jobs:\n"
                "    - {name: a, run: echo}\n",
              )
              as Map,
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            "message",
            contains('"2.7"'),
          ),
        ),
      );
    });

    test('jobsPreviousVersion without jobs is rejected', () {
      expect(
        () => PubspecParameters.fromPubspec(
          loadYaml("uploader:\n  jobsPreviousVersion: 2.6.3\n") as Map,
        ),
        throwsFormatException,
      );
    });

    for (final (reason, jobs) in [
      ("a job without a name", "    - run: echo"),
      ("a job without run", "    - name: a"),
      ("an unknown key", "    - {name: a, run: echo, stage: before}"),
      (
        "a failOnError that is not a bool",
        "    - {name: a, run: echo, failOnError: yes please}",
      ),
      (
        "two jobs with one name",
        "    - {name: a, run: echo}\n    - {name: a, run: ls}",
      ),
    ]) {
      test('rejects $reason', () {
        expect(() => parse(jobs), throwsFormatException);
      });
    }
  });

  group('JobContext.placeholders', () {
    test('give the build and both baselines', () {
      final context = contextWith(
        ReleaseBaseline(
          previousBuild: const ReleasePoint(label: "2.7.0+175", commit: "b"),
          previousVersion: const ReleasePoint(label: "2.6.3+173", commit: "v"),
        ),
      );
      final rendered = CommandTemplate.render(
        "x {appName} {fullVersion} {gitCommit} {uploadType} {previousBuild} "
        "{previousBuildCommit} {previousVersion} {previousVersionCommit}",
        context.placeholders,
      );
      expect(
        rendered.command,
        "x 'app' '2.7.0+176' 'head-commit' 'store' '2.7.0+175' 'b' "
        "'2.6.3+173' 'v'",
      );
      expect(rendered.missing, isEmpty);
    });
  });

  group('JobService', () {
    late Directory temp;

    setUp(() {
      temp = Directory.systemTemp.createTempSync("uploader_job_service_test_");
    });

    tearDown(() => temp.deleteSync(recursive: true));

    JobService serviceWith(List<JobConfig> jobs) => JobService(
      jobs: jobs,
      processService: ProcessService(),
      projectRoot: temp.path,
    );

    const empty = ReleaseBaseline();
    const recorded = ReleaseBaseline(
      previousBuild: ReleasePoint(label: "2.7.0+175", commit: "b"),
      previousVersion: ReleasePoint(label: "2.6.3+173", commit: "v"),
    );

    test('runs the command in the project with placeholders filled', () async {
      const job = JobConfig(
        name: "write",
        run: "echo {previousBuildCommit} > out.txt",
      );
      final outcome = await serviceWith([job]).run(job, contextWith(recorded));

      expect(outcome, JobOutcome.done);
      expect(File("${temp.path}/out.txt").readAsStringSync().trim(), "b");
    });

    test('skips a job whose placeholder has no value', () async {
      const job = JobConfig(name: "a", run: "touch {previousBuildCommit}");
      final outcome = await serviceWith([job]).run(job, contextWith(empty));

      expect(outcome, JobOutcome.skipped);
      expect(temp.listSync(), isEmpty);
    });

    test('a failing job fails the run only with failOnError', () async {
      expect(
        await serviceWith([
          const JobConfig(name: "a", run: "exit 3"),
        ]).runAll(contextWith(recorded)),
        isTrue,
      );
      expect(
        await serviceWith([
          const JobConfig(name: "a", run: "exit 3", failOnError: true),
        ]).runAll(contextWith(recorded)),
        isFalse,
      );
    });

    test('a skipped job never fails the run', () async {
      expect(
        await serviceWith([
          const JobConfig(
            name: "a",
            run: "exit {previousBuildCommit}",
            failOnError: true,
          ),
        ]).runAll(contextWith(empty)),
        isTrue,
      );
    });

    test('jobs after a failing one still run', () async {
      final isSuccess = await serviceWith([
        const JobConfig(name: "a", run: "exit 1"),
        const JobConfig(name: "b", run: "touch b.txt"),
      ]).runAll(contextWith(recorded));

      expect(isSuccess, isTrue);
      expect(File("${temp.path}/b.txt").existsSync(), isTrue);
    });
  });
}
