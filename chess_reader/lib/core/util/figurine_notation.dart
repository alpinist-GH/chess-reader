/// Display-only figurine notation. Stored moves, PGN export and search keep
/// SAN letters.
library;

const _figurines = {'K': '♔', 'Q': '♕', 'R': '♖', 'B': '♗', 'N': '♘'};

/// A piece letter counts only where SAN puts one: before a destination square,
/// or as a promotion piece. This leaves words such as "Notation" alone.
final _pieceLetter = RegExp(
  r'(?<![A-Za-z])[KQRBN](?=[a-h]?[1-8]?x?[a-h][1-8])'
  r'|(?:(?<==)|(?<=[a-h][18]))[KQRBN](?![A-Za-z])',
);

/// Replaces the piece letters of any SAN moves in [text] with chess symbols.
/// Both sides use the outline symbols, as in printed figurine notation.
String toFigurines(String text) =>
    text.replaceAllMapped(_pieceLetter, (m) => _figurines[m[0]]!);

/// [text] as the reader should show it, given the user's notation preference.
String displayNotation(String text, {required bool figurine}) =>
    figurine ? toFigurines(text) : text;
