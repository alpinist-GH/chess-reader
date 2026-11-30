import 'package:dartchess/dartchess.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/settings/app_settings.dart';
import '../../core/util/figurine_notation.dart';
import '../reader/state/book_providers.dart';
import '../reader/state/reading_analysis.dart';

void _selectMove(WidgetRef ref, int id) {
  ref.read(activeLineProvider.notifier).clear();
  ref.read(readingAnalysisProvider.notifier).select(id);
}

/// One centered row that scrolls sideways instead of wrapping when too wide.
class ScrollingRow extends StatelessWidget {
  const ScrollingRow({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: ConstrainedBox(
        constraints: BoxConstraints(minWidth: constraints.maxWidth),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: children,
        ),
      ),
    ),
  );
}

class ReadingAnalysisPanel extends ConsumerStatefulWidget {
  const ReadingAnalysisPanel({super.key});

  @override
  ConsumerState<ReadingAnalysisPanel> createState() =>
      _ReadingAnalysisPanelState();
}

enum _MoveAction { promote, deleteVariation, delete }

enum _AnalysisAction { start, main, copy, clear }

class _ReadingAnalysisPanelState extends ConsumerState<ReadingAnalysisPanel> {
  final _selectedKey = GlobalKey();
  String? _sideError;

  void _revealSelection() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _selectedKey.currentContext;
      if (target != null) Scrollable.ensureVisible(target, alignment: 0.25);
    });
  }

  String _formatLocation(String location, {required bool isEpub}) {
    if (location.startsWith('Diagram:')) {
      final page = location.substring('Diagram:'.length).split(':').first;
      return int.tryParse(page) == null
          ? 'Book diagram'
          : 'Diagram · ${isEpub ? 'Chapter' : 'Page'} $page';
    }
    if (location.startsWith('int:')) {
      return '${isEpub ? 'Chapter' : 'Page'} ${location.substring(4)}';
    }
    if (location.startsWith('String:pg')) {
      final idx = int.tryParse(location.substring(9));
      return 'Page ${idx != null ? idx + 1 : location.substring(9)}';
    }
    if (location.startsWith('String:ch')) {
      final idx = int.tryParse(location.substring(9));
      return 'Chapter ${idx != null ? idx + 1 : location.substring(9)}';
    }
    return location;
  }

  Future<bool> _confirm(String title, String description, String action) async {
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(title),
            content: Text(description),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(action),
              ),
            ],
          ),
        ) ??
        false;
  }

  /// Right-click, tap-and-hold, or a second tap on the highlighted move.
  /// [variationStart] is the first move of the variation holding [id], or null
  /// for a main-line move.
  Future<void> _showMoveMenu(
    BuildContext anchor,
    ReadingAnalysisState tree,
    int id, {
    required int? variationStart,
  }) async {
    final box = anchor.findRenderObject()! as RenderBox;
    final overlay = Overlay.of(anchor).context.findRenderObject()! as RenderBox;
    final hasContinuation = tree.children(id).isNotEmpty;
    final action = await showMenu<_MoveAction>(
      context: context,
      position: RelativeRect.fromRect(
        box.localToGlobal(Offset(0, box.size.height), ancestor: overlay) &
            Size(box.size.width, 0),
        Offset.zero & overlay.size,
      ),
      items: [
        if (variationStart != null) ...const [
          PopupMenuItem(
            value: _MoveAction.promote,
            child: Text('Promote to main line'),
          ),
          PopupMenuItem(
            value: _MoveAction.deleteVariation,
            child: Text('Delete variation'),
          ),
        ],
        // On a variation's first move this would repeat "Delete variation".
        if (id != variationStart)
          PopupMenuItem(
            value: _MoveAction.delete,
            child: Text(hasContinuation ? 'Delete from here' : 'Delete move'),
          ),
      ],
    );
    // The tree may have changed while a menu or dialog was open.
    bool stale() =>
        !mounted ||
        !identical(ref.read(readingAnalysisProvider).nodes, tree.nodes);
    if (action == null || stale()) return;
    final actions = ref.read(readingAnalysisProvider.notifier);
    if (action == _MoveAction.promote) {
      actions.promoteToMain(id);
      _revealSelection();
      return;
    }
    final variation = action == _MoveAction.deleteVariation;
    final target = variation ? variationStart! : id;
    final label = displayNotation(
      tree.nodes[target].label,
      figurine: ref.read(settingsProvider).figurineNotation,
    );
    if (tree.children(target).isNotEmpty &&
        !await _confirm(
          variation ? 'Delete variation?' : 'Delete from here?',
          variation
              ? 'This removes the variation starting with $label.'
              : 'This removes $label and every move played after it in this branch.',
          'Delete',
        )) {
      return;
    }
    if (stale()) return;
    actions.deleteMove(target);
    _revealSelection();
  }

  @override
  void initState() {
    super.initState();
    _revealSelection();
  }

  @override
  Widget build(BuildContext context) {
    final tree = ref.watch(readingAnalysisProvider);
    final cursor = tree.cursor;
    if (cursor == null) return const SizedBox.shrink();
    ref.listen(readingAnalysisProvider.select((tree) => tree.cursor), (_, _) {
      _revealSelection();
    });
    final actions = ref.read(readingAnalysisProvider.notifier);
    final isEpub =
        ref.watch(openedBookProvider)?.toLowerCase().endsWith('.epub') ?? false;
    final root = tree.root;
    final children = <int, List<int>>{};
    for (var id = 0; id < tree.nodes.length; id++) {
      final parent = tree.nodes[id].parent;
      if (parent != null) (children[parent] ??= []).add(id);
    }
    final hasMoves = children.containsKey(root);
    final startingSide = tree.startingSide;
    final theme = Theme.of(context);
    final figurine = ref.watch(
      settingsProvider.select((s) => s.figurineNotation),
    );

    Widget move(int id, {required bool first, required int? variationStart}) {
      final node = tree.nodes[id];
      // As in printed games, Black's move number appears only where a line
      // starts or resumes.
      final black = RegExp(r'^\d+\.\.\.').firstMatch(node.label);
      final label = black == null || first
          ? node.label
          : node.label.substring(black.end);
      final selected = id == cursor;
      return Material(
        key: selected ? _selectedKey : null,
        color: selected
            ? theme.colorScheme.secondaryContainer
            : Colors.transparent,
        borderRadius: BorderRadius.circular(4),
        child: Builder(
          builder: (anchor) {
            void openMenu() =>
                _showMoveMenu(anchor, tree, id, variationStart: variationStart);
            return InkWell(
              borderRadius: BorderRadius.circular(4),
              onTap: selected ? openMenu : () => _selectMove(ref, id),
              onLongPress: openMenu,
              onSecondaryTap: openMenu,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 7),
                child: Text(
                  displayNotation(label, figurine: figurine),
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontWeight: variationStart == null ? FontWeight.bold : null,
                    color: selected
                        ? theme.colorScheme.onSecondaryContainer
                        : variationStart == null
                        ? theme.colorScheme.onSurface
                        : theme.colorScheme.primary,
                  ),
                ),
              ),
            );
          },
        ),
      );
    }

    final rows = <Widget>[];
    // Standard PGN order: a move, then the alternatives to it, then the line
    // resumes. Alternatives indent one level under the line they leave.
    void addLine(int start, int depth, {String? letter}) {
      final variationStart = depth == 0 ? null : start;
      var run = <int>[];
      var prefix = letter;
      void flush() {
        if (run.isEmpty) return;
        rows.add(
          Padding(
            padding: EdgeInsets.only(left: depth.clamp(0, 5) * 16.0),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (prefix != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 2),
                    child: Text(
                      '$prefix:',
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                for (var i = 0; i < run.length; i++)
                  move(run[i], first: i == 0, variationStart: variationStart),
              ],
            ),
          ),
        );
        run = [];
        prefix = null;
      }

      for (int? id = start; id != null; id = children[id]?.first) {
        run.add(id);
        final siblings = children[tree.nodes[id].parent]!;
        if (siblings.first != id || siblings.length == 1) continue;
        flush();
        final alternatives = siblings.sublist(1);
        for (var i = 0; i < alternatives.length; i++) {
          addLine(
            alternatives[i],
            depth + 1,
            letter: alternatives.length > 1
                ? String.fromCharCode('A'.codeUnitAt(0) + i)
                : null,
          );
        }
      }
      flush();
    }

    final firstMoves = children[root];
    if (firstMoves != null) addLine(firstMoves.first, 0);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: DropdownButton<int>(
                    value: root,
                    isExpanded: true,
                    items: [
                      for (var id = 0; id < tree.nodes.length; id++)
                        if (tree.nodes[id].parent == null)
                          DropdownMenuItem(
                            value: id,
                            child: Text(
                              '${tree.nodes[id].label} · ${_formatLocation(tree.nodes[id].location, isEpub: isEpub)}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                    ],
                    onChanged: (id) {
                      if (id != null) {
                        setState(() => _sideError = null);
                        _selectMove(ref, id);
                      }
                    },
                  ),
                ),
                PopupMenuButton<_AnalysisAction>(
                  tooltip: 'Analysis actions',
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: _AnalysisAction.start,
                      enabled: cursor != root,
                      child: const Text('Go to start'),
                    ),
                    PopupMenuItem(
                      value: _AnalysisAction.main,
                      enabled: tree.main != null && cursor != tree.main,
                      child: const Text('Main line'),
                    ),
                    PopupMenuItem(
                      value: _AnalysisAction.copy,
                      enabled: hasMoves,
                      child: const Text('Copy PGN'),
                    ),
                    PopupMenuItem(
                      value: _AnalysisAction.clear,
                      enabled: hasMoves,
                      child: const Text('Clear analysis…'),
                    ),
                  ],
                  onSelected: (action) async {
                    if (!mounted ||
                        !identical(ref.read(readingAnalysisProvider), tree)) {
                      return;
                    }
                    switch (action) {
                      case _AnalysisAction.start:
                        _selectMove(ref, root);
                      case _AnalysisAction.main:
                        _selectMove(ref, tree.main!);
                      case _AnalysisAction.copy:
                        await Clipboard.setData(
                          ClipboardData(text: actions.exportPgn()),
                        );
                        if (context.mounted) {
                          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                            const SnackBar(content: Text('PGN copied')),
                          );
                        }
                      case _AnalysisAction.clear:
                        if (await _confirm(
                              'Clear analysis?',
                              'All moves and variations for this starting position will be removed.',
                              'Clear',
                            ) &&
                            mounted &&
                            identical(
                              ref.read(readingAnalysisProvider),
                              tree,
                            )) {
                          actions.clearAnalysis();
                        }
                    }
                  },
                ),
              ],
            ),
            if (startingSide != null)
              Row(
                children: [
                  const Expanded(child: Text('Starting side to move')),
                  DropdownButton<Side>(
                    value: startingSide,
                    items: const [
                      DropdownMenuItem(value: Side.white, child: Text('White')),
                      DropdownMenuItem(value: Side.black, child: Text('Black')),
                    ],
                    onChanged: (side) {
                      if (side == null || side == startingSide) return;
                      ref.read(activeLineProvider.notifier).clear();
                      final changed = actions.setStartingSide(side);
                      setState(() {
                        _sideError = changed
                            ? null
                            : '${side == Side.white ? 'White' : 'Black'} cannot move first in this position.';
                      });
                    },
                  ),
                ],
              ),
            if (startingSide != null && _sideError != null) Text(_sideError!),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: rows,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
