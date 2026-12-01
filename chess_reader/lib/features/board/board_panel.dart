import 'dart:math';

import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/settings/app_settings.dart';
import '../engine/state/analysis_provider.dart';
import 'engine_arrows.dart';
import '../../core/entitlements/pro_entitlement.dart';
import '../../core/entitlements/pro_purchase_dialog.dart';
import '../../core/state/game_session.dart';
import '../chessnut/presentation/chessnut_status_widget.dart';
import '../computer_opponent/domain/computer_opponent_models.dart';
import '../computer_opponent/presentation/computer_game_bar.dart';
import '../computer_opponent/presentation/computer_opponent_dialog.dart';
import '../computer_opponent/state/computer_opponent_provider.dart';
import '../engine/presentation/engine_panel.dart';
import '../guess_move/domain/guess_move_models.dart';
import '../guess_move/presentation/guess_move_bar.dart';
import '../guess_move/state/guess_move_provider.dart';
import '../reader/state/book_providers.dart';
import '../reader/state/reader_nav.dart';
import '../reader/state/reading_analysis.dart';
import 'board_3d.dart';
import 'external_links.dart';
import 'fen_anchor_dialog.dart';
import 'reading_analysis_arrows.dart';
import 'reading_analysis_bar.dart';

const _kShortPanelHeight = 480.0;

/// Interactive chessground board bound to the [gameSessionProvider].
///
/// Both sides are playable (free play): the board is the user's analysis
/// surface, not a game against an opponent. Moves played here that leave the
/// book line enter the variation sandbox; "back to book" snaps back.
class BoardPanel extends ConsumerStatefulWidget {
  const BoardPanel({super.key});

  @override
  ConsumerState<BoardPanel> createState() => _BoardPanelState();
}

class _BoardPanelState extends ConsumerState<BoardPanel> {
  late final ChessboardController _controller;
  Side _orientation = Side.white;
  bool _movesOpen = false;
  // The 3D board filling the window.
  final _largeBoard = OverlayPortalController();
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    _controller = ChessboardController(
      game: _gameDataFor(ref.read(gameSessionProvider)),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  GameData _gameDataFor(GameSessionState s) {
    // Display-only boards (unvalidated diagram placements) render the pieces
    // but offer no legal moves or check highlight.
    if (!s.legal) {
      return GameData(
        fen: s.fen,
        playerSide: PlayerSide.none,
        validMoves: const {},
        sideToMove: Side.white,
      );
    }

    final opponent = ref.read(computerOpponentProvider);
    final guess = ref.read(guessMoveProvider);
    final PlayerSide playerSide;
    if (guess.phase == GuessMovePhase.active) {
      playerSide = s.position.turn == Side.white
          ? PlayerSide.white
          : PlayerSide.black;
    } else if (guess.phase != GuessMovePhase.idle) {
      playerSide = PlayerSide.none;
    } else if (opponent.ownsBoard) {
      if (opponent.phase == ComputerGamePhase.humanTurn &&
          s.position.turn == opponent.humanSide) {
        playerSide = opponent.humanSide == Side.white
            ? PlayerSide.white
            : PlayerSide.black;
      } else {
        playerSide = PlayerSide.none;
      }
    } else {
      playerSide = s.position.turn == Side.white
          ? PlayerSide.white
          : PlayerSide.black;
    }

    return GameData(
      fen: s.fen,
      lastMove: s.lastMove,
      playerSide: playerSide,
      validMoves: playerSide == PlayerSide.none
          ? const {}
          : makeLegalMoves(s.position),
      sideToMove: s.position.turn,
      kingSquareInCheck: s.position.isCheck
          ? s.position.board.kingOf(s.position.turn)
          : null,
    );
  }

  void _setExpanded(bool expanded) {
    if (expanded == _expanded) return;
    setState(() => _expanded = expanded);
    expanded ? _largeBoard.show() : _largeBoard.hide();
  }

  @override
  Widget build(BuildContext context) {
    // Leaving 3D (including a load failure) closes the large view.
    ref.listen(board3dProvider, (previous, next) {
      if (!next) _setExpanded(false);
    });
    ref.listen(gameSessionProvider, (previous, next) {
      _controller.updatePosition(_gameDataFor(next), resetPremove: true);
    });
    ref.listen(computerOpponentProvider, (previous, next) {
      if (previous?.phase != next.phase ||
          previous?.humanSide != next.humanSide) {
        if (next.isGameActive) {
          if (next.humanSide == Side.black && _orientation != Side.black) {
            setState(() => _orientation = Side.black);
          } else if (next.humanSide == Side.white &&
              _orientation != Side.white) {
            setState(() => _orientation = Side.white);
          }
        }
        _controller.updatePosition(
          _gameDataFor(ref.read(gameSessionProvider)),
          resetPremove: true,
        );
      }
    });
    ref.listen(guessMoveProvider, (previous, next) {
      if (previous?.phase != next.phase ||
          previous?.target?.move != next.target?.move) {
        _controller.updatePosition(
          _gameDataFor(ref.read(gameSessionProvider)),
          resetPremove: true,
        );
      }
    });

    final session = ref.watch(gameSessionProvider);
    final analysis = ref.watch(readingAnalysisProvider);
    final analysisActions = ref.read(readingAnalysisProvider.notifier);
    final opponent = ref.watch(computerOpponentProvider);
    final guess = ref.watch(guessMoveProvider);
    final cursor = analysis.cursor;
    final arrows =
        cursor != null &&
            analysis.nodes[cursor].fen == session.fen &&
            !opponent.ownsBoard &&
            guess.phase == GuessMovePhase.idle
        ? readingAnalysisArrows(analysis)
        : const <Shape>{};
    final canShowMoves =
        cursor != null &&
        session.legal &&
        !opponent.ownsBoard &&
        guess.phase == GuessMovePhase.idle;
    final showMoves = canShowMoves && _movesOpen;
    // Offered on the starting position, before any move depends on the answer.
    final sideToChoose = canShowMoves && cursor == analysis.root
        ? analysis.startingSide
        : null;
    final activeLine = ref.watch(activeLineProvider);
    final guessHasProAccess = ref.watch(proEntitlementProvider);
    final canStartGuess =
        activeLine != null &&
        activeLine.index < activeLine.moves.length - 1 &&
        session.legal &&
        activeLine.moves[activeLine.index + 1].positionBefore.fen ==
            session.fen;
    final settings = ref.watch(settingsProvider);
    final threeDimensional = ref.watch(board3dProvider);
    final engineShapes =
        settings.showEngineArrows &&
            session.legal &&
            !opponent.ownsBoard &&
            guess.phase == GuessMovePhase.idle
        ? engineArrows(ref.watch(analysisProvider), session.fen)
        : const <Shape>{};
    // Engine suggestions take over from the analysis arrows, which use the
    // same colours.
    final shapes = engineShapes.isNotEmpty
        ? engineShapes
        : settings.showMoveArrows
        ? arrows
        : const <Shape>{};
    final boardSettings = ChessboardSettings(
      pieceAssets: settings.pieceSet.assets,
      colorScheme: settings.boardColors,
      enableCoordinates: true,
    );

    // Built in one place at a time: the panel or the large view.
    Widget board3d() => SideBoard3d(
      game: _gameDataFor(session),
      orientation: _orientation,
      shapes: shapes,
      onMove: (move) => ref.read(gameSessionProvider.notifier).playMove(move),
      expanded: _expanded,
      onToggleExpanded: () => _setExpanded(!_expanded),
    );

    final panelBody = LayoutBuilder(
      builder: (context, panel) {
        // A short panel (the phone default) keeps its height for the board.
        final short = panel.maxHeight < _kShortPanelHeight;
        return Column(
          children: [
            if (!showMoves || !short) const EnginePanel(),
            const SizedBox(height: 8),
            Expanded(
              child: Flex(
                direction:
                    panel.maxWidth >= 560 || short && panel.maxWidth >= 370
                    ? Axis.horizontal
                    : Axis.vertical,
                children: [
                  Expanded(
                    flex: 3,
                    child: Center(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final size = min(
                            constraints.maxWidth,
                            constraints.maxHeight,
                          );
                          if (threeDimensional) {
                            return SizedBox.square(
                              dimension: size,
                              child: _expanded ? null : board3d(),
                            );
                          }
                          return Chessboard(
                            controller: _controller,
                            size: size,
                            settings: boardSettings,
                            orientation: _orientation,
                            shapes: shapes,
                            onMove: (move, {viaDragAndDrop}) => ref
                                .read(gameSessionProvider.notifier)
                                .playMove(move),
                          );
                        },
                      ),
                    ),
                  ),
                  if (showMoves) ...[
                    const SizedBox(width: 8, height: 8),
                    const Expanded(flex: 2, child: ReadingAnalysisPanel()),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 8),
            if (guess.phase != GuessMovePhase.idle)
              const GuessMoveBar()
            else if (opponent.showsGameBar)
              const ComputerGameBar()
            else if (!session.onBookLine && (!short || !showMoves))
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: FilledButton.tonalIcon(
                  icon: const Icon(Icons.keyboard_return),
                  label: const Text('Back to book'),
                  onPressed: () =>
                      ref.read(gameSessionProvider.notifier).backToBook(),
                ),
              ),
            const ChessnutStatusWidget(),
            _Toolbar(
              singleRow: short,
              children: [
                if (canShowMoves)
                  TextButton.icon(
                    icon: Icon(
                      showMoves ? Icons.close : Icons.account_tree_outlined,
                    ),
                    label: Text(showMoves ? 'Hide moves' : 'Moves'),
                    onPressed: () => setState(() => _movesOpen = !showMoves),
                  ),
                if (sideToChoose != null)
                  _SideToMoveButton(side: sideToChoose),
                if (board3dSupported) const BoardDimensionSwitch(),
                const ChessnutConnectIconButton(),
                IconButton(
                  tooltip: 'Undo move',
                  icon: const Icon(Icons.undo),
                  onPressed:
                      (opponent.ownsBoard ||
                          guess.phase != GuessMovePhase.idle ||
                          (!analysisActions.canUndoEntry &&
                              (analysis.cursor != null || !session.canUndo)))
                      ? null
                      : () {
                          if (analysisActions.canUndoEntry) {
                            ref.read(activeLineProvider.notifier).clear();
                            analysisActions.undoEntry();
                          } else {
                            ref.read(gameSessionProvider.notifier).undo();
                          }
                        },
                ),
                TextButton.icon(
                  icon: const Icon(Icons.restart_alt),
                  label: const Text('New game'),
                  onPressed:
                      opponent.ownsBoard || guess.phase != GuessMovePhase.idle
                      ? null
                      : () {
                          final Object source =
                              ref.read(activeLineProvider)?.sourceKey ??
                              ref.read(currentPageProvider);
                          ref.read(activeLineProvider.notifier).clear();
                          ref
                              .read(readingAnalysisProvider.notifier)
                              .newGame(source);
                        },
                ),
                IconButton(
                  tooltip: 'Flip board',
                  icon: const Icon(Icons.swap_vert),
                  onPressed: () =>
                      setState(() => _orientation = _orientation.opposite),
                ),
                IconButton(
                  tooltip: 'Set position from FEN',
                  icon: const Icon(Icons.edit_location_alt_outlined),
                  onPressed:
                      opponent.ownsBoard || guess.phase != GuessMovePhase.idle
                      ? null
                      : () => showFenAnchorDialog(context, ref),
                ),
                IconButton(
                  tooltip: opponent.ownsBoard
                      ? 'Game vs computer in progress'
                      : 'Play vs computer',
                  icon: Icon(
                    opponent.ownsBoard
                        ? Icons.smart_toy
                        : Icons.smart_toy_outlined,
                    color: opponent.ownsBoard
                        ? Theme.of(context).colorScheme.primary
                        : null,
                  ),
                  onPressed:
                      opponent.ownsBoard || guess.phase != GuessMovePhase.idle
                      ? null
                      : () => showComputerOpponentDialog(context, ref),
                ),
                IconButton(
                  tooltip:
                      guess.phase == GuessMovePhase.idle && !guessHasProAccess
                      ? 'Guess the next move (Pro)'
                      : guess.phase == GuessMovePhase.idle
                      ? 'Guess the next move'
                      : 'Guess the move in progress',
                  icon: Icon(
                    guess.phase == GuessMovePhase.idle && !guessHasProAccess
                        ? Icons.lock_outline
                        : guess.phase == GuessMovePhase.idle
                        ? Icons.school_outlined
                        : Icons.school,
                    color:
                        guess.phase == GuessMovePhase.idle && !guessHasProAccess
                        ? Theme.of(context).colorScheme.primary
                        : guess.phase == GuessMovePhase.idle
                        ? null
                        : Theme.of(context).colorScheme.primary,
                  ),
                  onPressed:
                      opponent.ownsBoard || guess.phase != GuessMovePhase.idle
                      ? null
                      : canStartGuess
                      ? () async {
                          final proceed = await presentProFeatureGate(
                            context,
                            ref,
                            featureName: 'Guess the Move',
                            featureDescription:
                                "Test yourself by predicting each move before it's revealed.",
                          );
                          if (!context.mounted || !proceed) return;
                          ref.read(guessMoveProvider.notifier).start();
                        }
                      : null,
                ),
                const SizedBox(width: 12),
                IconButton(
                  tooltip: 'Open in Lichess',
                  icon: const Icon(Icons.open_in_new),
                  onPressed: () =>
                      launchUrl(Uri.parse(lichessAnalysisUrl(session.fen))),
                ),
                IconButton(
                  tooltip: 'Open in Chess.com',
                  icon: const Icon(Icons.language),
                  onPressed: () =>
                      launchUrl(Uri.parse(chessComAnalysisUrl(session.fen))),
                ),
              ],
            ),
          ],
        );
      },
    );

    return OverlayPortal(
      controller: _largeBoard,
      overlayLocation: OverlayChildLocation.rootOverlay,
      overlayChildBuilder: (context) => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              _setExpanded(false),
        },
        child: Focus(
          autofocus: true,
          child: Material(
            color: const Color(0xff14110e),
            child: SafeArea(child: board3d()),
          ),
        ),
      ),
      // The system back button leaves the large view first.
      child: PopScope(
        canPop: !_expanded,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _setExpanded(false);
        },
        child: panelBody,
      ),
    );
  }
}

/// Shows who moves first from a diagram or pasted position; tap to switch.
class _SideToMoveButton extends ConsumerWidget {
  const _SideToMoveButton({required this.side});
  final Side side;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final white = side == Side.white;
    return Tooltip(
      message: 'Change side to move',
      child: TextButton.icon(
        icon: Container(
          width: 16,
          height: 16,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: white ? Colors.white : Colors.black,
            border: Border.all(color: Theme.of(context).colorScheme.outline),
          ),
        ),
        label: Text(white ? 'White to move' : 'Black to move'),
        onPressed: () {
          ref.read(activeLineProvider.notifier).clear();
          final other = side.opposite;
          if (!ref
              .read(readingAnalysisProvider.notifier)
              .setStartingSide(other)) {
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              SnackBar(
                content: Text(
                  '${other == Side.white ? 'White' : 'Black'} cannot move '
                  'first in this position.',
                ),
              ),
            );
          }
        },
      ),
    );
  }
}

class _Toolbar extends StatelessWidget {
  const _Toolbar({required this.singleRow, required this.children});
  final bool singleRow;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => singleRow
      ? ScrollingRow(children: children)
      : Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: children,
        );
}
