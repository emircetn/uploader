import 'package:uploader/src/enum/enums.dart';
import 'package:uploader/src/helper/git_helper.dart';
import 'package:uploader/src/model/app_detail.dart';
import 'package:uploader/src/model/job_config.dart';
import 'package:uploader/src/model/release_record.dart';
import 'package:uploader/src/service/process_service.dart';
import 'package:uploader/src/service/release_history.dart';
import 'package:uploader/src/util/build_parameters.dart';
import 'package:uploader/src/util/command_template.dart';
import 'package:uploader/src/util/printer.dart';

/// What a run's jobs are told about the build.
class JobContext {
  final String appName;
  final String version;
  final String? buildNumber;
  final String? gitCommit;
  final AppPlatform? platform;
  final UploadType? uploadType;
  final ReleaseBaseline baseline;

  const JobContext({
    required this.appName,
    required this.version,
    required this.buildNumber,
    required this.gitCommit,
    required this.platform,
    required this.uploadType,
    required this.baseline,
  });

  /// The context of a build of [appDetail] with [buildParameters], whose
  /// `--build-name` and `--build-number` win over `pubspec.yaml`, compared
  /// with the builds [history] recorded. Throws a [FormatException] for a
  /// history file it cannot read and a [StateError] for a
  /// [previousVersionRef] that names nothing.
  static JobContext resolve({
    required AppDetail appDetail,
    required List<String> buildParameters,
    required AppPlatform? platform,
    required UploadType? uploadType,
    required ReleaseHistory history,
    required GitHelper git,
    String? previousVersionRef,
  }) {
    final version =
        BuildParameters.buildName(buildParameters) ?? appDetail.buildVersion;
    final buildNumber =
        BuildParameters.buildNumber(buildParameters) ?? appDetail.buildNumber;
    return JobContext(
      appName: appDetail.appName,
      version: version,
      buildNumber: buildNumber,
      gitCommit: git.headCommit(),
      platform: platform,
      uploadType: uploadType,
      baseline: ReleaseBaseline.resolve(
        records: history.load(),
        version: version,
        buildNumber: buildNumber,
        git: git,
        previousVersionRef: previousVersionRef,
      ),
    );
  }

  String get fullVersion => ReleaseRecord.fullVersionOf(version, buildNumber);

  Map<String, String? Function()> get placeholders => {
    "appName": () => appName,
    "version": () => version,
    "buildNumber": () => buildNumber,
    "fullVersion": () => fullVersion,
    "gitCommit": () => gitCommit,
    "platform": () => platform?.value,
    "uploadType": () => uploadType?.value,
    "previousBuild": () => baseline.previousBuild?.label,
    "previousBuildCommit": () => baseline.previousBuild?.commit,
    "previousVersion": () => baseline.previousVersion?.label,
    "previousVersionCommit": () => baseline.previousVersion?.commit,
  };
}

enum JobOutcome { done, skipped, failed }

/// Runs the configured jobs in the project folder, one after another.
class JobService {
  final List<JobConfig> jobs;
  final ProcessService processService;
  final String projectRoot;

  JobService({
    required this.jobs,
    required this.processService,
    required this.projectRoot,
  });

  /// Runs every job at the end of a run. False only when a job with
  /// `failOnError` failed: a skipped job, or one that may fail, does not
  /// fail a release that is already out.
  Future<bool> runAll(JobContext context) async {
    var isSuccess = true;
    for (final job in jobs) {
      if (await run(job, context) != JobOutcome.failed) continue;
      if (job.failOnError) {
        isSuccess = false;
      } else {
        Printer.warning(
          "[job ${job.name}] the run goes on; repeat it with "
          "`dart run uploader --run-job ${job.name}`",
        );
      }
    }
    return isSuccess;
  }

  /// Runs [job]. It is skipped when it names a placeholder the build has no
  /// value for, such as `{previousBuildCommit}` before any build was
  /// recorded.
  Future<JobOutcome> run(JobConfig job, JobContext context) async {
    final tag = "[job ${job.name}]";
    final rendered = CommandTemplate.render(job.run, context.placeholders);
    if (rendered.missing.isNotEmpty) {
      Printer.warning(
        "$tag skipped: this build has no "
        "${rendered.missing.map((name) => "{$name}").join(", ")}",
      );
      return JobOutcome.skipped;
    }

    Printer.info("$tag running");
    final isSuccess = await processService.run(
      platform: AppPlatform.all,
      executable: "sh",
      arguments: ["-c", rendered.command],
      workingDirectory: projectRoot,
    );
    if (!isSuccess) {
      Printer.error("$tag failed");
      return JobOutcome.failed;
    }
    Printer.success("$tag done");
    return JobOutcome.done;
  }
}
