import 'dart:io';

/// Runs `git` with the arguments given in a project and returns its trimmed
/// output, or null when git fails or prints nothing.
typedef GitRunner = String? Function(List<String> arguments);

/// Reads commits from the project's git repository. Every answer is null
/// when the project is not in one or git is not installed.
class GitHelper {
  final GitRunner _git;

  GitHelper({required String projectRoot})
    : _git = ((arguments) => _run(arguments, projectRoot));

  GitHelper.withRunner(this._git);

  /// The commit the working tree is on.
  String? headCommit() => _git(["rev-parse", "HEAD"]);

  /// The full commit [ref] names: a commit, a tag or a branch.
  String? resolveCommit(String ref) =>
      _git(["rev-parse", "--verify", "--quiet", "$ref^{commit}"]);

  static String? _run(List<String> arguments, String projectRoot) {
    try {
      final result = Process.runSync(
        "git",
        arguments,
        workingDirectory: projectRoot,
      );
      if (result.exitCode != 0) return null;
      final output = "${result.stdout}".trim();
      return output.isEmpty ? null : output;
    } on ProcessException {
      return null;
    }
  }
}
