/// A build a run uploaded, with the commit it was built from.
class ReleaseRecord {
  final String version;
  final String? buildNumber;
  final String gitCommit;
  final DateTime uploadedAt;

  const ReleaseRecord({
    required this.version,
    this.buildNumber,
    required this.gitCommit,
    required this.uploadedAt,
  });

  String get fullVersion => fullVersionOf(version, buildNumber);

  static String fullVersionOf(String version, String? buildNumber) =>
      buildNumber == null ? version : "$version+$buildNumber";

  Map<String, dynamic> toJson() => {
    "version": version,
    if (buildNumber != null) "buildNumber": buildNumber,
    "gitCommit": gitCommit,
    "uploadedAt": uploadedAt.toIso8601String(),
  };

  static ReleaseRecord fromJson(Map<String, dynamic> json) => ReleaseRecord(
    version: json["version"] as String,
    buildNumber: json["buildNumber"] as String?,
    gitCommit: json["gitCommit"] as String,
    uploadedAt: DateTime.parse(json["uploadedAt"] as String),
  );
}
