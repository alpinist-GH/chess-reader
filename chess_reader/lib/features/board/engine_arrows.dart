import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/material.dart';

import '../engine/state/analysis_provider.dart';

/// Colours of the engine's first, second and third choice.
const engineArrowColors = [
  Color(0xB34278D8), // blue
  Color(0xB32E8B57), // green
  Color(0xB3E0B000), // yellow
];

/// Arrows for the engine's best replies to the position on the board, best
/// first. Empty until the engine has reported on exactly [fen].
Set<Shape> engineArrows(AnalysisState analysis, String fen) {
  if (!analysis.enabled || analysis.fen != fen) return const {};
  final arrows = <(Square, Square), Arrow>{};
  for (var rank = 1; rank <= engineArrowColors.length; rank++) {
    final uci = analysis.lines[rank]?.pvUci.firstOrNull;
    final move = uci == null ? null : Move.parse(uci);
    if (move is! NormalMove) continue;
    arrows.putIfAbsent(
      (move.from, move.to),
      () => Arrow(
        orig: move.from,
        dest: move.to,
        color: engineArrowColors[rank - 1],
      ),
    );
  }
  return arrows.values.toSet();
}
