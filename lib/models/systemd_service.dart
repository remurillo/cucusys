class SystemdService {
  const SystemdService({
    required this.unit,
    required this.loadState,
    required this.activeState,
    required this.subState,
    required this.description,
  });

  final String unit;
  final String loadState;
  final String activeState;
  final String subState;
  final String description;

  String get shortName =>
      unit.endsWith('.service') ? unit.substring(0, unit.length - 8) : unit;

  bool get isActive => activeState == 'active';
  bool get isFailed => activeState == 'failed' || subState == 'failed';

  Map<String, dynamic> toJson() => {
        'unit': unit,
        'loadState': loadState,
        'activeState': activeState,
        'subState': subState,
        'description': description,
      };

  factory SystemdService.fromJson(Map<String, dynamic> json) => SystemdService(
        unit: (json['unit'] as String?) ?? '',
        loadState: (json['loadState'] as String?) ?? '',
        activeState: (json['activeState'] as String?) ?? '',
        subState: (json['subState'] as String?) ?? '',
        description: (json['description'] as String?) ?? '',
      );
}
