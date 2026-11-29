import 'package:chess_reader/core/entitlements/pro_trial.dart';
import 'package:chess_reader/core/entitlements/purchase_service.dart';
import 'package:chess_reader/core/settings/app_settings.dart';
import 'package:chess_reader/core/state/game_session.dart';
import 'package:chess_reader/features/board/board_3d.dart';
import 'package:chess_reader/features/board/board_panel.dart';
import 'package:chess_reader/features/board/chess_scene_board.dart';
import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/fake_pro_store_gateway.dart';

void main() {
  late SharedPreferences prefs;

  Future<ProviderContainer> pumpBoard(
    WidgetTester tester, {
    Map<String, Object> saved = const {},
  }) async {
    SharedPreferences.setMockInitialValues(saved);
    prefs = await SharedPreferences.getInstance();
    final c = ProviderContainer(
      overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        proStoreGatewayProvider.overrideWithValue(FakeProStoreGateway()),
      ],
    );
    addTearDown(c.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: const MaterialApp(home: Scaffold(body: BoardPanel())),
      ),
    );
    await tester.pump();
    return c;
  }

  const mac = TargetPlatformVariant({TargetPlatform.macOS});

  testWidgets(
    '3D asks through the Pro gate and spends one trial session',
    skip: kBoard3dFree,
    (tester) async {
      final c = await pumpBoard(tester);
      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      expect(c.read(board3dProvider), isFalse);
      expect(c.read(proTrialRemainingProvider), kProTrialCredits);

      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      // The test renderer has no Flutter GPU, so the scene reports a load
      // failure and the panel returns to 2D.
      await tester.pumpAndSettle();
      expect(c.read(proTrialRemainingProvider), kProTrialCredits - 1);
      expect(c.read(board3dTrialProvider), isTrue);
      expect(
        find.text('The 3D board could not load on this device.'),
        findsOneWidget,
      );
      expect(c.read(board3dProvider), isFalse);
      expect(find.byType(Chessboard), findsOneWidget);
    },
    variant: mac,
  );

  testWidgets('3D is free in the DMG build', skip: !kBoard3dFree, (
    tester,
  ) async {
    final c = await pumpBoard(tester, saved: {'board3d': true});
    // The saved choice is honoured without a gate: the scene is attempted and,
    // with no Flutter GPU in tests, reports its load failure.
    await tester.pumpAndSettle();
    expect(prefs.getBool('board3d'), isFalse);
    expect(find.byType(Chessboard), findsOneWidget);
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    expect(find.text('Continue'), findsNothing);
    expect(c.read(proTrialRemainingProvider), kProTrialCredits);
  }, variant: mac);

  testWidgets(
    'a saved 3D choice does not outlast a free trial run',
    skip: kBoard3dFree,
    (tester) async {
      final c = await pumpBoard(tester, saved: {'board3d': true});
      expect(c.read(board3dProvider), isFalse);
      expect(find.byType(Chessboard), findsOneWidget);
    },
    variant: mac,
  );

  testWidgets('the switch is hidden where 3D is not set up yet', (
    tester,
  ) async {
    await pumpBoard(tester);
    expect(find.byType(BoardDimensionSwitch), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  Future<List<Move>> pumpScene(
    WidgetTester tester,
    String fen, {
    PlayerSide? playerSide,
  }) async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    final position = Chess.fromSetup(Setup.parseFen(fen));
    final played = <Move>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
        child: MaterialApp(
          home: Scaffold(
            body: SideBoard3d(
              game: GameData(
                fen: fen,
                playerSide: playerSide ?? PlayerSide.white,
                validMoves: makeLegalMoves(position),
                sideToMove: position.turn,
              ),
              orientation: Side.white,
              shapes: const {},
              onMove: played.add,
            ),
          ),
        ),
      ),
    );
    return played;
  }

  ChessSceneBoard scene(WidgetTester tester) =>
      tester.widget<ChessSceneBoard>(find.byType(ChessSceneBoard));

  testWidgets('3D taps select a piece, show its targets and move it', (
    tester,
  ) async {
    final played = await pumpScene(tester, Chess.initial.fen);
    scene(tester).onSquareTapped!('e2');
    await tester.pump();
    expect(scene(tester).legalTargets, {'e3', 'e4'});
    expect(scene(tester).highlights.keys, contains('e2'));
    // Another own piece takes the selection; tapping it again clears it.
    scene(tester).onSquareTapped!('g1');
    await tester.pump();
    expect(scene(tester).legalTargets, {'f3', 'h3'});
    scene(tester).onSquareTapped!('g1');
    await tester.pump();
    expect(scene(tester).legalTargets, isEmpty);
    expect(played, isEmpty);
    scene(tester).onSquareTapped!('e2');
    await tester.pump();
    scene(tester).onSquareTapped!('e4');
    await tester.pump();
    expect(played.map((m) => m.uci), ['e2e4']);
  });

  testWidgets('3D drags play only legal moves, including castling', (
    tester,
  ) async {
    const fen = 'r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1';
    final played = await pumpScene(tester, fen);
    scene(tester).onSquaresDragged!('e1', 'e3');
    scene(tester).onSquaresDragged!('e8', 'g8');
    scene(tester).onSquaresDragged!('e1', 'g1');
    await tester.pump();
    expect(played.map((m) => m.uci), ['e1g1']);
    final position = Chess.fromSetup(Setup.parseFen(fen));
    expect(position.isLegal(played.single), isTrue);
  });

  testWidgets('3D asks which piece to promote to', (tester) async {
    const fen = '8/P6k/8/8/8/8/7K/8 w - - 0 1';
    final played = await pumpScene(tester, fen);
    // The unloaded scene keeps its spinner turning, so settle by time.
    Future<void> settle() => tester.pump(const Duration(seconds: 1));
    scene(tester).onSquaresDragged!('a7', 'a8');
    await settle();
    await tester.tapAt(const Offset(2, 2));
    await settle();
    expect(played, isEmpty);
    scene(tester).onSquaresDragged!('a7', 'a8');
    await settle();
    await tester.tap(find.text('Knight'));
    await settle();
    expect(played.map((m) => m.uci), ['a7a8n']);
  });

  testWidgets('3D takes no moves when the player may not move', (tester) async {
    await pumpScene(tester, Chess.initial.fen, playerSide: PlayerSide.none);
    expect(scene(tester).onSquareTapped, isNull);
    expect(scene(tester).onSquaresDragged, isNull);
  });

  testWidgets('the large 3D view fills the window, plays moves and closes', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    final c = ProviderContainer(
      overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        proStoreGatewayProvider.overrideWithValue(FakeProStoreGateway()),
        // Stays in 3D although the test renderer cannot load the scene.
        board3dProvider.overrideWithValue(true),
      ],
    );
    addTearDown(c.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: const MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(width: 400, height: 500, child: BoardPanel()),
            ),
          ),
        ),
      ),
    );
    Future<void> settle() => tester.pump(const Duration(seconds: 1));
    final board = find.byType(ChessSceneBoard);
    expect(scene(tester).expanded, isFalse);

    scene(tester).onToggleExpanded!();
    await settle();
    expect(board, findsOneWidget);
    expect(scene(tester).expanded, isTrue);
    expect(tester.getSize(board), const Size(800, 600));

    // The large view stays live as moves are played on it.
    scene(tester).onSquaresDragged!('e2', 'e4');
    await settle();
    expect(scene(tester).pieces['e4'], 'P');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle();
    expect(board, findsOneWidget);
    expect(scene(tester).expanded, isFalse);
    expect(tester.getSize(board).width, lessThan(401));

    scene(tester).onToggleExpanded!();
    await settle();
    await tester.binding.handlePopRoute();
    await settle();
    expect(scene(tester).expanded, isFalse);

    // The promotion picker appears above the large view.
    c
        .read(gameSessionProvider.notifier)
        .loadFen('8/P6k/8/8/8/8/7K/8 w - - 0 1');
    await settle();
    scene(tester).onToggleExpanded!();
    await settle();
    scene(tester).onSquaresDragged!('a7', 'a8');
    await settle();
    await settle();
    await tester.tap(find.text('Rook'));
    await settle();
    expect(scene(tester).pieces['a8'], 'R');
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));
}
