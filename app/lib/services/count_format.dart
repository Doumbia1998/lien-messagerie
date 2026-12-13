/// Nombre court à la française pour les compteurs de profil : 999, 1,2 k, 12 k, 4,6 M.
String compactCount(int n) {
  if (n < 0) n = 0;
  if (n < 1000) return '$n';
  String fmt(double v, String unit) {
    // Une décimale sous 10 (1,2 k), aucune au-delà (12 k), jamais « ,0 ».
    final s = v < 10 ? (v * 10).floor() / 10 : v.floorToDouble();
    final txt = s == s.roundToDouble() ? s.toStringAsFixed(0) : s.toStringAsFixed(1).replaceAll('.', ',');
    return '$txt $unit';
  }

  if (n < 1000000) return fmt(n / 1000, 'k');
  if (n < 1000000000) return fmt(n / 1000000, 'M');
  return fmt(n / 1000000000, 'Md');
}
