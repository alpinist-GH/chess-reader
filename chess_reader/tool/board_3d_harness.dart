// ignore_for_file: avoid_print
// Dev-only: renders the 3D side board on its own and prints a
// base64 PNG snapshot.
// Run: flutter run -d macos -t tool/board_3d_harness.dart
import 'dart:convert';
import 'dart:io' as io;
import 'dart:math';
import 'dart:ui' as ui;

import 'package:chess_reader/features/board/chess_scene_board.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

void main() {
  final boundary = GlobalKey();
  final tapped = <String>[];
  final position = Chess.initial.playUnchecked(Move.parse('e2e4')!);
  // The snapshot is 520 logical pixels square, or the screen width if less.
  var side = 520.0;
  runApp(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: LayoutBuilder(
          builder: (context, screen) {
            side = min(520, screen.biggest.shortestSide);
            return Center(
              child: RepaintBoundary(
                key: boundary,
                child: SizedBox.square(
                  dimension: side,
                  child: ChessSceneBoard(
                    pieces: {
                      for (final (square, piece) in position.board.pieces)
                        square.name: piece.fenChar,
                    },
                    orientation: Side.white,
                    lastMoveFrom: 'e2',
                    lastMoveTo: 'e4',
                    highlights: const {
                      'e2': Color(0x809cc700),
                      'e4': Color(0x809cc700),
                    },
                    arrows: const [
                      (from: 'e7', to: 'e5', color: Color(0x992E8B57)),
                    ],
                    legalTargets: const {'d3', 'd4'},
                    onSquareTapped: tapped.add,
                    onSquaresDragged: (from, to) => tapped.add('$from-$to'),
                    onToggleExpanded: () {},
                    onLoadFailed: () => print('HARNESS load failed'),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
  Future<void>.delayed(const Duration(seconds: 8), () async {
    final render =
        boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    // Click and drag real screen points to check how the scene picks squares.
    // Points are pixels in the 1040px snapshot.
    var pointer = 1;
    Offset global(double x, double y) =>
        render.localToGlobal(Offset(x / 2, y / 2) * (side / 520));
    Future<void> gesture(Offset from, [Offset? to]) async {
      final id = pointer++;
      final binding = GestureBinding.instance;
      binding.handlePointerEvent(PointerDownEvent(pointer: id, position: from));
      if (to != null) {
        for (var step = 1; step <= 8; step++) {
          final at = Offset.lerp(from, to, step / 8)!;
          binding.handlePointerEvent(
            PointerMoveEvent(pointer: id, position: at, delta: (to - from) / 8),
          );
        }
      }
      binding.handlePointerEvent(
        PointerUpEvent(pointer: id, position: to ?? from),
      );
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }

    for (final (name, x, y) in const [
      ('d4 empty', 469.0, 572.0),
      ('c5 empty', 372.0, 489.0),
      ('e4 pawn head', 571.0, 528.0),
      ('e1 king head', 577.0, 772.0),
      ('a8 rook top', 190.0, 197.0),
      ('d2 pawn head', 466.0, 713.0),
    ]) {
      tapped.clear();
      await gesture(global(x, y));
      print('HARNESS tap expected $name got $tapped');
    }
    tapped.clear();
    await gesture(global(466, 713), global(469, 572));
    print('HARNESS drag expected d2-d4 got $tapped');
    final image = await render.toImage(pixelRatio: 2);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    // On iOS take the picture with `xcrun simctl io booted screenshot`.
    if (io.Platform.isIOS) return;
    // Printed because the sandboxed app's files are private to it.
    print('HARNESS png ${base64Encode(png!.buffer.asUint8List())}');
  });
}
