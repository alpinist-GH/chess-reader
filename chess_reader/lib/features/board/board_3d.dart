import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/entitlements/pro_purchase_dialog.dart';
import '../../core/entitlements/pro_trial.dart';
import '../../core/entitlements/purchase_service.dart';
import '../../core/settings/app_settings.dart';
import 'chess_scene_board.dart';

/// Platforms whose runner turns Flutter GPU on and has been tried with the 3D
/// board.
bool get board3dSupported =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.iOS);

/// The direct-download DMG cannot sell Pro, so 3D is free there.
const kBoard3dFree = kIsDevIdDistribution;

/// Whether this run already unlocked 3D with a free trial session.
class Board3dTrial extends Notifier<bool> {
  @override
  bool build() => false;

  void unlock() => state = true;
}

final board3dTrialProvider = NotifierProvider<Board3dTrial, bool>(
  Board3dTrial.new,
);

/// Whether the side board shows in 3D. The saved choice applies for Pro
/// owners; on the free trial it lasts until the app is closed.
final board3dProvider = Provider<bool>(
  (ref) =>
      board3dSupported &&
      ref.watch(settingsProvider.select((s) => s.board3d)) &&
      (kBoard3dFree ||
          ref.watch(proPurchasedProvider) ||
          ref.watch(board3dTrialProvider)),
);

/// The 2D | 3D switch. Turning 3D on passes the Pro gate; one free trial
/// session covers switching back and forth until the app is closed.
class BoardDimensionSwitch extends ConsumerWidget {
  const BoardDimensionSwitch({super.key});

  Future<void> _select(BuildContext context, WidgetRef ref, bool next) async {
    final settings = ref.read(settingsProvider.notifier);
    if (next &&
        !kBoard3dFree &&
        !ref.read(proPurchasedProvider) &&
        !ref.read(board3dTrialProvider)) {
      final proceed = await presentProFeatureGate(
        context,
        ref,
        featureName: '3D Board',
        featureDescription: 'Play and view moves on a 3D board you can turn.',
      );
      if (!context.mounted || !proceed) return;
      ref.read(proTrialRemainingProvider.notifier).consumeIfEligible();
      ref.read(board3dTrialProvider.notifier).unlock();
    }
    settings.setBoard3d(next);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final threeDimensional = ref.watch(board3dProvider);
    return SegmentedButton<bool>(
      showSelectedIcon: false,
      style: const ButtonStyle(visualDensity: VisualDensity.compact),
      segments: const [
        ButtonSegment(value: false, label: Text('2D'), tooltip: '2D board'),
        ButtonSegment(
          value: true,
          label: Text('3D'),
          tooltip: kBoard3dFree ? '3D board' : '3D board (Pro)',
        ),
      ],
      selected: {threeDimensional},
      onSelectionChanged: (selection) => _select(context, ref, selection.first),
    );
  }
}

/// The side board drawn in 3D, fed with the same data as the 2D board. It owns
/// the piece selection the 2D board component otherwise handles.
class SideBoard3d extends ConsumerStatefulWidget {
  const SideBoard3d({
    super.key,
    required this.game,
    required this.orientation,
    required this.shapes,
    required this.onMove,
    this.expanded = false,
    this.onToggleExpanded,
  });

  /// Position, legal moves and which side may move.
  final GameData game;
  final Side orientation;
  final Set<Shape> shapes;
  final ValueChanged<Move> onMove;
  final bool expanded;
  final VoidCallback? onToggleExpanded;

  @override
  ConsumerState<SideBoard3d> createState() => _SideBoard3dState();
}

class _SideBoard3dState extends ConsumerState<SideBoard3d> {
  Square? _selected;

  @override
  void didUpdateWidget(SideBoard3d old) {
    super.didUpdateWidget(old);
    // The position or the turn moved on; the selection no longer applies.
    if (old.game.fen != widget.game.fen ||
        old.game.playerSide != widget.game.playerSide) {
      _selected = null;
    }
  }

  bool get _movable {
    final side = widget.game.playerSide;
    return side == PlayerSide.both ||
        side ==
            (widget.game.sideToMove == Side.white
                ? PlayerSide.white
                : PlayerSide.black);
  }

  Set<Square> _targets(Square from) =>
      _movable ? widget.game.validMoves[from] ?? const {} : const {};

  void _tap(String name) {
    final square = Square.fromName(name);
    final from = _selected;
    if (from != null && _targets(from).contains(square)) {
      _move(from, square);
      return;
    }
    setState(() {
      _selected = square != from && _targets(square).isNotEmpty ? square : null;
    });
  }

  void _drag(String fromName, String toName) {
    final from = Square.fromName(fromName);
    final to = Square.fromName(toName);
    if (_targets(from).contains(to)) _move(from, to);
  }

  Future<void> _move(Square from, Square to) async {
    setState(() => _selected = null);
    final fen = widget.game.fen;
    final board = Setup.parseFen(fen).board;
    Role? promotion;
    if (board.roleAt(from) == Role.pawn &&
        (to.rank == Rank.first || to.rank == Rank.eighth)) {
      promotion = await _choosePromotion();
      // Cancelled, or the position changed while the picker was open.
      if (promotion == null || !mounted || widget.game.fen != fen) return;
    }
    widget.onMove(NormalMove(from: from, to: to, promotion: promotion));
  }

  Future<Role?> _choosePromotion() => showDialog<Role>(
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('Promote to'),
      children: [
        for (final (role, name) in const [
          (Role.queen, 'Queen'),
          (Role.rook, 'Rook'),
          (Role.bishop, 'Bishop'),
          (Role.knight, 'Knight'),
        ])
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, role),
            child: Text(name),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final move = widget.game.lastMove;
    final selected = _selected;
    const lastMoveColor = Color(0x809cc700);
    const selectedColor = Color(0x9014a51e);
    return ChessSceneBoard(
      pieces: {
        for (final (square, piece) in Setup.parseFen(
          widget.game.fen,
        ).board.pieces)
          square.name: piece.fenChar,
      },
      orientation: widget.orientation,
      lastMoveFrom: move is NormalMove ? move.from.name : null,
      lastMoveTo: move?.to.name,
      highlights: {
        if (move is NormalMove) move.from.name: lastMoveColor,
        if (move != null) move.to.name: lastMoveColor,
        if (selected != null) selected.name: selectedColor,
      },
      legalTargets: {
        if (selected != null)
          for (final square in _targets(selected)) square.name,
      },
      arrows: [
        for (final arrow in widget.shapes.whereType<Arrow>())
          (from: arrow.orig.name, to: arrow.dest.name, color: arrow.color),
      ],
      onSquareTapped: _movable ? _tap : null,
      onSquaresDragged: _movable ? _drag : null,
      expanded: widget.expanded,
      onToggleExpanded: widget.onToggleExpanded,
      onLoadFailed: () {
        ref.read(settingsProvider.notifier).setBoard3d(false);
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: Text('The 3D board could not load on this device.'),
          ),
        );
      },
    );
  }
}
