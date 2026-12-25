class FinanceCategory {
  const FinanceCategory(
      {required this.id,
      required this.name,
      required this.type,
      this.isSystem = true});
  final int id;
  final String name;
  final String type;
  final bool isSystem;

  factory FinanceCategory.fromJson(Map<String, dynamic> json) =>
      FinanceCategory(
        id: (json['id'] as num).toInt(),
        name: json['name'] as String,
        type: json['type'] as String,
        isSystem: json['is_system'] as bool? ?? true,
      );
}
