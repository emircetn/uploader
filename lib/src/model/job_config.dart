/// A shell command run once at the end of a run whose uploads all went
/// through, with the build and the builds before it substituted for
/// placeholders such as `{previousBuildCommit}`.
class JobConfig {
  final String name;
  final String run;

  /// Whether a failing command fails the run. Off by default: the build is
  /// already out, and the job can be repeated with `--run-job`.
  final bool failOnError;

  const JobConfig({
    required this.name,
    required this.run,
    this.failOnError = false,
  });
}
