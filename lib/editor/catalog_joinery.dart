part of 'project_templates.dart';

extension _CatalogJoinery on _Parts {
  void stile(
    String name,
    double x,
    double y,
    double z,
    double wide,
    double deep,
    double high,
  ) => add(name, x, y, z, high, wide, deep, 2, 0);
}
