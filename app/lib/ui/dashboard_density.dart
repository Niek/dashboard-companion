import 'package:material_ui/material_ui.dart';

enum DashboardDensity {
  compact(tileHeight: 52, columnGap: 6, rowGap: 4),
  comfortable(tileHeight: 64, columnGap: 8, rowGap: 8);

  const DashboardDensity({
    required this.tileHeight,
    required this.columnGap,
    required this.rowGap,
  });

  final double tileHeight, columnGap, rowGap;

  // Keep short wall panels and landscape phones usable without shrinking
  // portrait phones just because they have a narrow screen.
  static DashboardDensity of(BuildContext context) =>
      MediaQuery.sizeOf(context).height <= 520 ? compact : comfortable;
}
