/// A shell command written with `{name}` placeholders, as `pubspec.yaml`
/// gives one for a symbol destination or a job.
class CommandTemplate {
  const CommandTemplate._();

  static final _placeholder = RegExp(r"\{(\w+)\}");

  /// The placeholder names [template] uses.
  static Set<String> namesIn(String template) => {
    for (final match in _placeholder.allMatches(template)) match.group(1)!,
  };

  /// [template] with every placeholder [values] knows replaced by its shell
  /// quoted value, and the ones it knows but has no value for. Only the
  /// placeholders [template] names are read. A name [values] does not know
  /// is left as written.
  static ({String command, List<String> missing}) render(
    String template,
    Map<String, String? Function()> values,
  ) {
    final missing = <String>[];
    final command = template.replaceAllMapped(_placeholder, (match) {
      final key = match.group(1)!;
      final read = values[key];
      if (read == null) return match.group(0)!;
      final value = read();
      if (value == null) {
        missing.add(key);
        return "";
      }
      return shellQuote(value);
    });
    return (command: command, missing: missing);
  }

  static String shellQuote(String value) =>
      "'${value.replaceAll("'", r"'\''")}'";
}
