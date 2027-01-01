class SftpEntry {
  const SftpEntry({
    required this.name,
    required this.fullPath,
    required this.isDirectory,
    required this.isSymlink,
    required this.sizeBytes,
    required this.permissions,
    this.modifiedAt,
  });

  final String name;
  final String fullPath;
  final bool isDirectory;
  final bool isSymlink;
  final int sizeBytes;
  final String permissions;
  final DateTime? modifiedAt;

  Map<String, dynamic> toJson() => {
        'name': name,
        'fullPath': fullPath,
        'isDirectory': isDirectory,
        'isSymlink': isSymlink,
        'sizeBytes': sizeBytes,
        'permissions': permissions,
        if (modifiedAt != null) 'modifiedAt': modifiedAt!.toIso8601String(),
      };

  factory SftpEntry.fromJson(Map<String, dynamic> json) => SftpEntry(
        name: (json['name'] as String?) ?? '',
        fullPath: (json['fullPath'] as String?) ?? '',
        isDirectory: (json['isDirectory'] as bool?) ?? false,
        isSymlink: (json['isSymlink'] as bool?) ?? false,
        sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
        permissions: (json['permissions'] as String?) ?? '',
        modifiedAt: json['modifiedAt'] != null
            ? DateTime.tryParse(json['modifiedAt'] as String)
            : null,
      );
}
