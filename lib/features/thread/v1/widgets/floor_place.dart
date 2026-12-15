import 'dart:math' as math;

/// How far the top of the list ([scrolled], a scroll offset) is into the floor whose top is at [floorTop], in
/// thousandths of the floor's [floorHeight]: the place inside the floor where the reading is (`TopFloorCallback`).
///
/// Only for a floor taller than the list ([viewport]): a shorter one is shown whole from its top, the place inside it
/// is not worth keeping. Rounded to the nearest thousandth: a place gone to ([floorPlaceOffset]) reads back as itself,
/// the floating point error of the offsets aside. Null as well while the top of the list is above the floor's top or
/// less than half a thousandth into it; at most 999 (the list at the floor's very end: the next floor is right below).
int? floorPlaceOf({
  required double floorTop,
  required double floorHeight,
  required double scrolled,
  required double viewport,
}) {
  if (floorHeight <= viewport) {
    return null;
  }
  final permille = ((scrolled - floorTop) / floorHeight * 1000).round();
  return permille < 1 ? null : math.min(permille, 999);
}

/// How far below the top of a floor [floorHeight] tall the place [permille] ([floorPlaceOf]) is; 0 for none.
///
/// 0 as well for a floor that fits the list ([viewport]), as [floorPlaceOf] keeps no place for one: laid out shorter
/// than when the place was kept (its pictures not loaded yet, a wider window), the floor is shown whole from its top.
double floorPlaceOffset(double floorHeight, int? permille, {required double viewport}) =>
    permille == null || floorHeight <= viewport ? 0 : floorHeight * permille.clamp(0, 999) / 1000;
