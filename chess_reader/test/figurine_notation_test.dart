import 'package:chess_reader/core/util/figurine_notation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('replaces piece letters in SAN', () {
    expect(
      toFigurines('12.Nf3 12...Qxd4+ Nbd2 R1e2 Qh4e1 Bxc4# Kf1'),
      '12.♘f3 12...♕xd4+ ♘bd2 ♖1e2 ♕h4e1 ♗xc4# ♔f1',
    );
  });

  test('replaces promotion pieces', () {
    expect(toFigurines('e8=Q+ bxa1=N d8R'), 'e8=♕+ bxa1=♘ d8♖');
  });

  test('leaves pawn moves, castling and prose alone', () {
    const text = 'Notation: e4 exd5 O-O-O. Black Resigns, N-KB3';
    expect(toFigurines(text), text);
    expect(toFigurines('Correct: Nf3 — next move'), 'Correct: ♘f3 — next move');
  });

  test('letters are kept when the option is off', () {
    expect(displayNotation('Nf3', figurine: false), 'Nf3');
  });
}
