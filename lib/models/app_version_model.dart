enum UpdateRequirement {
  none,
  optional,
  mandatory,
}

class AppVersionInfo {
  final String latestVersion;
  final String minRequiredVersion;
  final String apkUrl;
  final String releaseNotes;
  final DateTime? updatedAt;

  const AppVersionInfo({
    required this.latestVersion,
    required this.minRequiredVersion,
    required this.apkUrl,
    required this.releaseNotes,
    this.updatedAt,
  });

  factory AppVersionInfo.fromJson(Map<String, dynamic> json) {
    return AppVersionInfo(
      latestVersion: (json['latest_version'] as String?)?.trim() ?? '1.0.0',
      minRequiredVersion:
          (json['min_required_version'] as String?)?.trim() ?? '1.0.0',
      apkUrl: (json['apk_url'] as String?)?.trim() ?? '',
      releaseNotes: (json['release_notes'] as String?)?.trim() ?? '',
      updatedAt: json['updated_at'] != null
          ? DateTime.tryParse(json['updated_at'].toString())
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'latest_version': latestVersion.trim(),
      'min_required_version': minRequiredVersion.trim(),
      'apk_url': apkUrl.trim(),
      'release_notes': releaseNotes.trim(),
    };
  }
}

class VersionCheckResult {
  final String installedVersion;
  final AppVersionInfo remote;
  final UpdateRequirement requirement;

  const VersionCheckResult({
    required this.installedVersion,
    required this.remote,
    required this.requirement,
  });

  bool get hasUpdate => requirement != UpdateRequirement.none;
  bool get isMandatory => requirement == UpdateRequirement.mandatory;
}

List<int> _parseSemverCore(String raw) {
  final core = raw.trim().split('+').first;
  final parts = core
      .split('.')
      .map((p) => int.tryParse(p.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
      .toList();
  while (parts.length < 3) {
    parts.add(0);
  }
  return parts.take(3).toList();
}

int? _parseBuildNumber(String raw) {
  final idx = raw.indexOf('+');
  if (idx == -1) return null;
  return int.tryParse(raw.substring(idx + 1).trim());
}

/// Returns negative if [a] < [b], 0 if equal, positive if [a] > [b].
int compareSemanticVersions(String a, String b) {
  final aParts = _parseSemverCore(a);
  final bParts = _parseSemverCore(b);
  for (var i = 0; i < 3; i++) {
    if (aParts[i] != bParts[i]) {
      return aParts[i].compareTo(bParts[i]);
    }
  }
  final aBuild = _parseBuildNumber(a);
  final bBuild = _parseBuildNumber(b);
  if (aBuild != null && bBuild != null && aBuild != bBuild) {
    return aBuild.compareTo(bBuild);
  }
  return 0;
}

UpdateRequirement evaluateUpdateRequirement(
  String installedVersion,
  AppVersionInfo remote,
) {
  if (compareSemanticVersions(installedVersion, remote.minRequiredVersion) < 0) {
    return UpdateRequirement.mandatory;
  }
  if (compareSemanticVersions(installedVersion, remote.latestVersion) < 0) {
    return UpdateRequirement.optional;
  }
  return UpdateRequirement.none;
}
