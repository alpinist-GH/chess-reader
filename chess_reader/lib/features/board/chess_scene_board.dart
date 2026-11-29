import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/foundation.dart' show listEquals, mapEquals, setEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_scene/scene.dart' hide Animation, Material;
import 'package:vector_math/vector_math.dart' as vm;

/// An arrow between two squares such as `e2` and `e4`.
typedef SceneArrow = ({String from, String to, Color color});

/// A 3D chessboard, ported from the sister app Chessformator.
///
/// The scene owns only presentation nodes: the position and legal targets
/// arrive through this widget's inputs, and taps and drags are reported back as
/// squares. While moves can be dragged, the camera turns only in view mode.
class ChessSceneBoard extends StatefulWidget {
  const ChessSceneBoard({
    super.key,
    required this.pieces,
    required this.orientation,
    required this.onLoadFailed,
    this.highlights = const {},
    this.arrows = const [],
    this.lastMoveFrom,
    this.lastMoveTo,
    this.legalTargets = const {},
    this.onSquareTapped,
    this.onSquaresDragged,
    this.expanded = false,
    this.onToggleExpanded,
  });

  /// FEN piece letters by square name.
  final Map<String, String> pieces;
  final Side orientation;

  /// Called once if this device cannot render the scene.
  final VoidCallback onLoadFailed;
  final Map<String, Color> highlights;
  final List<SceneArrow> arrows;
  final String? lastMoveFrom;
  final String? lastMoveTo;

  /// Squares the selected piece may move to.
  final Set<String> legalTargets;
  final ValueChanged<String>? onSquareTapped;

  /// Null when no move can be made, which leaves dragging to turn the view.
  final void Function(String from, String to)? onSquaresDragged;

  /// Whether this is the large view, and the button that enters or leaves it.
  final bool expanded;
  final VoidCallback? onToggleExpanded;

  @override
  State<ChessSceneBoard> createState() => _ChessSceneBoardState();
}

class _ChessSceneBoardState extends State<ChessSceneBoard>
    with SingleTickerProviderStateMixin {
  static const _lightWoodSquare = Color(0xfff0d29c);
  static const _lightWoodGrain = Color(0xffcf9d5c);
  static const _darkWoodSquare = Color(0xff8a5434);
  static const _darkWoodGrain = Color(0xff4f2a16);

  // Created inside the load guard: construction needs Flutter GPU.
  late final Scene _scene;
  final Map<String, Node> _squareNodes = {};
  final Map<String, PhysicallyBasedMaterial> _squareMaterials = {};
  final Map<String, Node> _pieceNodes = {};
  final Map<String, String> _position = {};
  final Map<String, Node> _targetNodes = {};
  final Map<String, bool> _targetOccupancy = {};
  final List<Node> _arrowNodes = [];
  final Map<String, Geometry> _geometry = {};
  final Map<String, PhysicallyBasedMaterial> _materials = {};
  final Map<String, Texture2D> _woodTextures = {};
  // Sculpted piece meshes authored in Blender (tool/blender/make_pieces.py),
  // keyed by role. Missing files fall back to the procedural pieces below.
  final Map<String, (Geometry, vm.Matrix4)> _modelParts = {};

  late final AnimationController _moveAnimation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 360),
  )..addListener(_animatePiece);
  late final Animation<double> _moveCurve = CurvedAnimation(
    parent: _moveAnimation,
    curve: Curves.easeInOutCubic,
  );

  bool _ready = false;
  double _yaw = 0;
  double _zoom = 1.0;
  double _zoomStart = 1.0;
  double _elevation = 1.0;
  // When true, one finger orbits the camera and two fingers pinch to zoom.
  bool _viewMode = false;
  Size _viewSize = Size.zero;
  PerspectiveCamera? _camera;
  Offset? _dragStart;
  Offset? _dragEnd;
  Node? _movingNode;
  vm.Vector3? _moveFromWorld;
  vm.Vector3? _moveToWorld;

  double get _homeYaw => widget.orientation == Side.white ? 0 : math.pi;

  @override
  void initState() {
    super.initState();
    _yaw = _homeYaw;
    _initializeScene();
  }

  Future<void> _initializeScene() async {
    try {
      await Scene.initializeStaticResources();
      await _loadPieceModels();
      if (!mounted) return;
      _scene = Scene();
      _createGeometryAndMaterials();
      _buildBoard();
      _updateHighlights();
      _reconcilePieces(const {}, widget.pieces);
      _updateTargets(const {}, widget.legalTargets);
      _updateArrows(widget.arrows);
      setState(() => _ready = true);
    } catch (error) {
      debugPrint('3D board failed to load: $error');
      if (mounted) widget.onLoadFailed();
    }
  }

  Future<void> _loadPieceModels() async {
    for (final role in const ['p', 'r', 'b', 'q', 'k', 'n']) {
      try {
        final root = await Node.fromGlbAsset('assets/models/pieces/$role.glb');
        final node = root.meshNodes.first;
        _modelParts[role] = (
          node.mesh!.primitives.first.geometry,
          node.globalTransform.clone(),
        );
      } catch (_) {
        // Keep the procedural piece for this role.
      }
    }
  }

  void _createGeometryAndMaterials() {
    _geometry.addAll({
      'board': CuboidGeometry(vm.Vector3(9.6, .24, 9.6)),
      'table': CuboidGeometry(vm.Vector3(60, .1, 60)),
      'rimLongLow': CuboidGeometry(vm.Vector3(9.6, .1, .75)),
      'rimLongHigh': CuboidGeometry(vm.Vector3(9.4, .05, .5)),
      'rimShortLow': CuboidGeometry(vm.Vector3(.75, .1, 8.1)),
      'rimShortHigh': CuboidGeometry(vm.Vector3(.5, .05, 8.1)),
      'square': CuboidGeometry(vm.Vector3(1, .035, 1)),
      'cylinder': CylinderGeometry(
        bottomRadius: .4,
        topRadius: .4,
        height: .1,
        radialSegments: 32,
      ),
      'sphere': SphereGeometry(radius: .5, segments: 24, rings: 16),
      'cone': CylinderGeometry(
        bottomRadius: .3,
        topRadius: 0,
        height: .5,
        radialSegments: 24,
      ),
      'torus': TorusGeometry(
        radius: .34,
        tubeRadius: .035,
        radialSegments: 24,
        tubularSegments: 8,
      ),
      'cube': CuboidGeometry(vm.Vector3(.12, .12, .12)),
      'marker': CylinderGeometry(
        bottomRadius: .14,
        topRadius: .14,
        height: .018,
        radialSegments: 24,
      ),
      'targetRing': TorusGeometry(
        radius: .36,
        tubeRadius: .035,
        radialSegments: 24,
        tubularSegments: 8,
      ),
      'arrow': CylinderGeometry(
        bottomRadius: .035,
        topRadius: .035,
        height: 1,
        radialSegments: 12,
      ),
      'arrowHead': CylinderGeometry(
        bottomRadius: .11,
        topRadius: 0,
        height: .24,
        radialSegments: 16,
      ),
      'crossbar': CuboidGeometry(vm.Vector3(.34, .075, .085)),
      'crossStem': CuboidGeometry(vm.Vector3(.085, .31, .085)),
      'battlement': CuboidGeometry(vm.Vector3(.12, .14, .12)),
    });

    for (final role in ['p', 'r', 'b', 'q', 'k', 'n']) {
      _geometry['piece:$role'] = _latheGeometry(_pieceProfile(role));
    }
    _geometry['knightHead'] = _knightHeadGeometry();

    // Large flat parts (frame, table) use a clean satin walnut colour: one
    // 256px texture stretched over a 9-unit slab only looks blurry.
    _materials['frame'] = _linearPbr(const Color(0xff4f2c1c), roughness: .34)
      ..clearcoat = .3
      ..clearcoatRoughness = .25;
    _materials['table'] = _linearPbr(const Color(0xff2a180e), roughness: .5);
    // Boxwood: pale, fine straight grain with a satin finish.
    _materials['whitePiece'] = _woodMaterial(
      const Color(0xffd9b97c),
      const Color(0xffae8446),
      roughness: .42,
      vertical: true,
      ringWeight: .16,
      fiberWeight: .34,
      rings: 30,
      clearcoat: .18,
    );
    // Rosewood: deep red-brown with dark streaks.
    _materials['blackPiece'] = _woodMaterial(
      const Color(0xff5e2d1c),
      const Color(0xff1c0b06),
      roughness: .42,
      vertical: true,
      ringWeight: .26,
      fiberWeight: .36,
      rings: 26,
      blotchWeight: .2,
      clearcoat: .22,
    );
    _materials['detail'] = _pbr(const Color(0xff120c08), roughness: .3);
    _materials['blackDetail'] = _pbr(const Color(0xffe9d5b5), roughness: .4);
    _materials['lightAccent'] = _woodMaterial(
      const Color(0xffcfae70),
      const Color(0xffa07a3c),
      roughness: .44,
      vertical: true,
      ringWeight: .16,
      fiberWeight: .3,
      rings: 30,
      clearcoat: .18,
    );
    _materials['darkAccent'] = _woodMaterial(
      const Color(0xff4e2416),
      const Color(0xff1c0b06),
      roughness: .44,
      vertical: true,
      ringWeight: .26,
      fiberWeight: .36,
      rings: 26,
      blotchWeight: .2,
      clearcoat: .22,
    );
    _materials['lightEye'] = _pbr(const Color(0xfff7edda), roughness: .4);
    _materials['target'] = _pbr(const Color(0xff247c39), roughness: .48);
    _materials['whiteSquare'] = _woodMaterial(
      _lightWoodSquare,
      _lightWoodGrain,
      roughness: .58,
    );
    _materials['blackSquare'] = _woodMaterial(
      _darkWoodSquare,
      _darkWoodGrain,
      roughness: .6,
    );

    _scene.directionalLight = DirectionalLight(
      direction: vm.Vector3(-.55, -1, -.45),
      color: vm.Vector3(1, .91, .78),
      intensity: 4.2,
      castsShadow: true,
      shadowAmbientStrength: .3,
      shadowSoftness: .16,
      shadowMapResolution: 1024,
      shadowCascadeCount: 2,
      shadowMaxDistance: 18,
      contactShadows: true,
    );
    _scene.environmentSettings = EnvironmentSettings(
      toneMapping: ToneMappingMode.aces,
      exposure: .95,
      environmentIntensity: .55,
      ambientOcclusionEnabled: true,
      ambientOcclusionMethod: AmbientOcclusionMethod.groundTruth,
      ambientOcclusionIntensity: 1.1,
      ambientOcclusionHalfResolution: true,
      colorGradingEnabled: true,
      saturation: 1.05,
      contrast: 1.14,
      temperature: .06,
      vignetteEnabled: true,
      vignetteIntensity: .3,
    );
  }

  PhysicallyBasedMaterial _pbr(
    Color color, {
    double roughness = .4,
    double metallic = 0,
  }) => PhysicallyBasedMaterial()
    ..baseColorFactor = _colorVector(color)
    ..roughnessFactor = roughness
    ..metallicFactor = metallic
    ..clearcoat = .12
    ..clearcoatRoughness = .48;

  /// Solid colour given in sRGB, converted to the linear values the material
  /// expects (textures are decoded to linear by the GPU, factors are not).
  PhysicallyBasedMaterial _linearPbr(Color color, {double roughness = .4}) =>
      PhysicallyBasedMaterial()
        ..baseColorFactor = vm.Vector4(
          math.pow(color.r, 2.2).toDouble(),
          math.pow(color.g, 2.2).toDouble(),
          math.pow(color.b, 2.2).toDouble(),
          1,
        )
        ..roughnessFactor = roughness
        ..metallicFactor = 0;

  PhysicallyBasedMaterial _woodMaterial(
    Color base,
    Color grain, {
    required double roughness,
    bool vertical = false,
    int variant = 0,
    double ringWeight = .3,
    double fiberWeight = .26,
    double curl = 0,
    int rings = 20,
    double blotchWeight = .28,
    double warpAmount = 1,
    double clearcoat = .3,
  }) {
    final material = _pbr(Colors.white, roughness: roughness)
      ..baseColorTexture = _woodTextures.putIfAbsent(
        '${base.toARGB32()}:${grain.toARGB32()}:$vertical:$variant:$ringWeight:$curl:$rings:$blotchWeight:$warpAmount',
        () => _woodGrainTexture(
          base,
          grain,
          vertical: vertical,
          variant: variant,
          ringWeight: ringWeight,
          fiberWeight: fiberWeight,
          curl: curl,
          rings: rings,
          blotchWeight: blotchWeight,
          warpAmount: warpAmount,
        ),
      )
      ..clearcoat = clearcoat
      ..clearcoatRoughness = .3;
    return material;
  }

  // Tileable value noise: integer lattice wraps every [period] cells.
  double _hash(int x, int y, int seed) {
    var h = x * 374761393 + y * 668265263 + seed * 1274126177;
    h = (h ^ (h >> 13)) * 1274126177;
    h = h ^ (h >> 16);
    return (h & 0xffff) / 65535.0;
  }

  double _noise(double x, double y, int px, int py, int seed) {
    final xi = x.floor();
    final yi = y.floor();
    final fx = x - xi;
    final fy = y - yi;
    final sx = fx * fx * (3 - 2 * fx);
    final sy = fy * fy * (3 - 2 * fy);
    double at(int dx, int dy) => _hash((xi + dx) % px, (yi + dy) % py, seed);
    final top = at(0, 0) + (at(1, 0) - at(0, 0)) * sx;
    final bottom = at(0, 1) + (at(1, 1) - at(0, 1)) * sx;
    return top + (bottom - top) * sy;
  }

  Texture2D _woodGrainTexture(
    Color base,
    Color grain, {
    bool vertical = false,
    int variant = 0,
    double ringWeight = .3,
    double fiberWeight = .26,
    double curl = 0,
    int rings = 20,
    double blotchWeight = .28,
    double warpAmount = 1,
  }) {
    const size = 256;
    final seed = 11 + variant * 37;
    final pixels = Uint8List(size * size * 4);
    for (var y = 0; y < size; y++) {
      for (var x = 0; x < size; x++) {
        // [along] runs with the grain, [across] runs over the growth rings.
        // Vertical grain swaps the axes so lines run along the piece / board.
        final along = (vertical ? y : x) / size;
        final across = (vertical ? x : y) / size;
        final warp =
            (_noise(along * 2, across * 2, 2, 2, seed) - .5) * .35 +
            (_noise(along * 6, across * 6, 6, 6, seed + 1) - .5) * .12;
        final ringPhase = across * rings + warp * 3 * warpAmount;
        final ring = math.pow((math.sin(ringPhase * math.pi * 2) + 1) / 2, 1.4);
        final fibers = _noise(along * 4, across * 128, 4, 128, seed + 2);
        final pores = _noise(along * 48, across * 192, 48, 192, seed + 3);
        final blotch = _noise(along * 2, across * 2, 2, 2, seed + 4);
        // Curly figure: faint bands across the grain, like tiger maple.
        final band = curl == 0
            ? 0.0
            : (math.sin((along * 14 + warp * 5) * math.pi * 2) + 1) / 2;
        final tone =
            (ring * ringWeight +
                    fibers * fiberWeight +
                    blotch * blotchWeight +
                    band * curl -
                    (pores > .9 ? .12 : 0))
                .clamp(0.0, 1.0);
        final color = Color.lerp(base, grain, tone)!;
        final offset = (y * size + x) * 4;
        pixels[offset] = (color.r * 255).round();
        pixels[offset + 1] = (color.g * 255).round();
        pixels[offset + 2] = (color.b * 255).round();
        pixels[offset + 3] = 255;
      }
    }
    return Texture2D.fromPixels(pixels, size, size);
  }

  vm.Vector4 _colorVector(Color color) =>
      vm.Vector4(color.r, color.g, color.b, color.a);

  void _buildBoard() {
    final frame = Node(
      name: 'board-frame',
      mesh: Mesh(_geometry['board']!, _materials['frame']!),
    );
    _scene.add(frame);
    _scene.add(
      Node(name: 'table', mesh: Mesh(_geometry['table']!, _materials['table']!))
        ..position = vm.Vector3(0, -.2, 0),
    );
    final rim = _materials['frame']!;
    for (final side in const [-1.0, 1.0]) {
      const centre = 4.395;
      _scene.add(
        Node(mesh: Mesh(_geometry['rimLongLow']!, rim))
          ..position = vm.Vector3(0, .17, side * centre),
      );
      _scene.add(
        Node(mesh: Mesh(_geometry['rimLongHigh']!, rim))
          ..position = vm.Vector3(0, .245, side * (centre + .1)),
      );
      _scene.add(
        Node(mesh: Mesh(_geometry['rimShortLow']!, rim))
          ..position = vm.Vector3(side * centre, .17, 0),
      );
      _scene.add(
        Node(mesh: Mesh(_geometry['rimShortHigh']!, rim))
          ..position = vm.Vector3(side * (centre + .1), .245, 0),
      );
    }

    for (var rank = 1; rank <= 8; rank++) {
      for (var file = 0; file < 8; file++) {
        final coordinate = '${String.fromCharCode(97 + file)}$rank';
        final isDark = (file + rank - 1).isEven;
        final colorKey = isDark ? 'blackSquare' : 'whiteSquare';
        final material = _woodMaterial(
          isDark ? _darkWoodSquare : _lightWoodSquare,
          isDark ? _darkWoodGrain : _lightWoodGrain,
          roughness: isDark ? .5 : .42,
          variant: (file * 3 + rank * 5) % 4,
          vertical: true,
          ringWeight: isDark ? .22 : .2,
          fiberWeight: isDark ? .45 : .3,
          curl: isDark ? 0 : .16,
          rings: isDark ? 30 : 36,
          clearcoat: .22,
        );
        final node =
            Node(
                name: 'square:$coordinate',
                mesh: Mesh(_geometry['square']!, material),
              )
              ..position = _squareWorld(coordinate, y: .14)
              ..raycastable = true;
        _squareNodes[coordinate] = node;
        _squareMaterials[coordinate] = material;
        _materials[colorKey] ??= material;
        _scene.add(node);
      }
    }
  }

  vm.Vector3 _squareWorld(String square, {double y = .21}) {
    final file = square.codeUnitAt(0) - 0x61;
    final rank = square.codeUnitAt(1) - 0x31;
    // The scene draws +x towards the left of the screen, so the a-file sits
    // at +x to put it on White's left.
    return vm.Vector3(3.5 - file, y, 3.5 - rank);
  }

  void _addPart(
    Node parent,
    String geometry,
    PhysicallyBasedMaterial material,
    vm.Vector3 position, {
    vm.Vector3? scale,
    vm.Quaternion? rotation,
  }) {
    final part = Node(mesh: Mesh(_geometry[geometry]!, material))
      ..position = position;
    if (scale != null) part.scale = scale;
    if (rotation != null) part.rotation = rotation;
    parent.add(part);
  }

  List<(double, double)> _pieceProfile(String role) {
    final base = <(double, double)>[
      (0, 0),
      (.27, 0),
      (.34, .018),
      (.37, .045),
      (.36, .073),
      (.31, .096),
      (.24, .112),
      (.235, .138),
      (.29, .158),
      (.30, .184),
      (.26, .208),
      (.20, .244),
      (.16, .285),
    ];
    final body = switch (role) {
      'p' => <(double, double)>[
        (.145, .34),
        (.15, .46),
        (.19, .51),
        (.235, .545),
        (.245, .575),
        (.22, .61),
        (.16, .635),
        (.135, .675),
        (.16, .70),
        (.17, .75),
        (.13, .79),
        (0, .80),
      ],
      'r' => <(double, double)>[
        (.15, .34),
        (.15, .46),
        (.185, .52),
        (.225, .56),
        (.235, .60),
        (.22, .64),
        (.215, .82),
        (.27, .84),
        (.295, .87),
        (.295, .90),
        (.265, .93),
        (.265, .98),
        (.31, .995),
        (.34, 1.025),
        (.34, 1.055),
        (.30, 1.085),
        (.25, 1.085),
        (0, 1.085),
      ],
      'b' => <(double, double)>[
        (.15, .34),
        (.15, .46),
        (.19, .51),
        (.23, .55),
        (.24, .59),
        (.20, .63),
        (.17, .68),
        (.16, .75),
        (.14, .83),
        (.125, .94),
        (.095, 1.04),
        (.07, 1.14),
        (.035, 1.23),
        (0, 1.29),
      ],
      'q' => <(double, double)>[
        (.15, .34),
        (.15, .46),
        (.19, .51),
        (.235, .55),
        (.245, .59),
        (.21, .63),
        (.16, .67),
        (.145, .75),
        (.18, .82),
        (.24, .89),
        (.29, .96),
        (.31, 1.015),
        (.28, 1.055),
        (.21, 1.075),
        (.18, 1.11),
        (.215, 1.135),
        (.18, 1.16),
        (.13, 1.17),
        (.09, 1.21),
        (0, 1.24),
      ],
      'k' => <(double, double)>[
        (.15, .34),
        (.15, .46),
        (.19, .51),
        (.235, .55),
        (.245, .59),
        (.21, .63),
        (.16, .67),
        (.145, .76),
        (.18, .83),
        (.25, .90),
        (.30, .98),
        (.30, 1.035),
        (.26, 1.07),
        (.19, 1.09),
        (.145, 1.13),
        (.14, 1.20),
        (.105, 1.23),
        (0, 1.24),
      ],
      'n' => <(double, double)>[
        (.15, .34),
        (.15, .46),
        (.19, .51),
        (.235, .55),
        (.245, .59),
        (.21, .63),
        (.16, .67),
        (.145, .75),
        (.17, .79),
        (.19, .82),
        (0, .82),
      ],
      _ => <(double, double)>[(0, .8)],
    };
    return _softenProfileCorners([...base, ...body]);
  }

  List<(double, double)> _softenProfileCorners(List<(double, double)> points) {
    if (points.length < 3) return points;
    final rounded = <(double, double)>[points.first];
    for (var i = 1; i < points.length - 1; i++) {
      final previous = points[i - 1];
      final corner = points[i];
      final next = points[i + 1];
      const inset = .22;
      final start = (
        previous.$1 + (corner.$1 - previous.$1) * (1 - inset),
        previous.$2 + (corner.$2 - previous.$2) * (1 - inset),
      );
      final finish = (
        corner.$1 + (next.$1 - corner.$1) * inset,
        corner.$2 + (next.$2 - corner.$2) * inset,
      );
      rounded.add(start);
      for (var step = 1; step <= 3; step++) {
        final t = step / 4;
        final inverse = 1 - t;
        rounded.add((
          inverse * inverse * start.$1 +
              2 * inverse * t * corner.$1 +
              t * t * finish.$1,
          inverse * inverse * start.$2 +
              2 * inverse * t * corner.$2 +
              t * t * finish.$2,
        ));
      }
    }
    rounded.add(points.last);
    return rounded;
  }

  Geometry _latheGeometry(List<(double, double)> profile) {
    const segments = 48;
    final builder = GeometryBuilder(deduplicate: false);
    final rings = <List<int>>[];
    for (var row = 0; row < profile.length; row++) {
      final before = profile[row == 0 ? row : row - 1];
      final after = profile[row == profile.length - 1 ? row : row + 1];
      final dr = after.$1 - before.$1;
      final dy = after.$2 - before.$2;
      final normalLength = math.sqrt(dr * dr + dy * dy);
      final ring = <int>[];
      for (var segment = 0; segment <= segments; segment++) {
        final angle = math.pi * 2 * segment / segments;
        final cosine = math.cos(angle);
        final sine = math.sin(angle);
        final normal = vm.Vector3(
          dy * cosine / normalLength,
          -dr / normalLength,
          dy * sine / normalLength,
        );
        builder.normal(normal);
        builder.texCoord(
          vm.Vector2(segment / segments, row / (profile.length - 1)),
        );
        ring.add(
          builder.addVertex(
            vm.Vector3(
              profile[row].$1 * cosine,
              profile[row].$2,
              profile[row].$1 * sine,
            ),
          ),
        );
      }
      rings.add(ring);
    }

    for (var row = 0; row < rings.length - 1; row++) {
      for (var segment = 0; segment < segments; segment++) {
        final lower = rings[row];
        final upper = rings[row + 1];
        final a = lower[segment];
        final b = lower[segment + 1];
        final c = upper[segment];
        final d = upper[segment + 1];
        builder
          ..addTriangle(a, c, b)
          ..addTriangle(b, c, d);
      }
    }
    return builder.build();
  }

  Geometry _knightHeadGeometry() {
    // A raised horse profile with a long neck, two ears, and tapered muzzle.
    var outline = <vm.Vector2>[
      vm.Vector2(-.30, .62),
      vm.Vector2(.005, .62),
      vm.Vector2(.11, .72),
      vm.Vector2(.18, .86),
      vm.Vector2(.30, .91),
      vm.Vector2(.33, .98),
      vm.Vector2(.27, 1.035),
      vm.Vector2(.19, 1.065),
      vm.Vector2(.14, 1.12),
      vm.Vector2(.16, 1.34),
      vm.Vector2(.075, 1.25),
      vm.Vector2(.005, 1.42),
      vm.Vector2(-.065, 1.23),
      vm.Vector2(-.14, 1.20),
      vm.Vector2(-.20, 1.25),
      vm.Vector2(-.245, 1.16),
      vm.Vector2(-.30, 1.18),
      vm.Vector2(-.34, 1.05),
      vm.Vector2(-.32, .86),
    ];
    if (_polygonArea(outline) < 0) outline = outline.reversed.toList();
    final triangles = _triangulate(outline);
    const halfDepth = .19;
    const bevelDepth = .085;
    const capScale = .88;
    final center = vm.Vector2(
      outline.map((point) => point.x).reduce((a, b) => a + b) / outline.length,
      outline.map((point) => point.y).reduce((a, b) => a + b) / outline.length,
    );
    final builder = GeometryBuilder(deduplicate: false);
    List<int> addRing({
      required double scale,
      required double z,
      required double sideNormal,
      required double depthNormal,
    }) {
      final ring = <int>[];
      for (var i = 0; i < outline.length; i++) {
        final previous = outline[(i - 1 + outline.length) % outline.length];
        final point = outline[i];
        final next = outline[(i + 1) % outline.length];
        final before = vm.Vector2(point.y - previous.y, previous.x - point.x)
          ..normalize();
        final after = vm.Vector2(next.y - point.y, point.x - next.x)
          ..normalize();
        final side = before + after
          ..normalize();
        final normal = vm.Vector3(
          side.x * sideNormal,
          side.y * sideNormal,
          depthNormal,
        )..normalize();
        builder
          ..normal(normal)
          ..texCoord(vm.Vector2((point.x + .35) / .7, point.y / 1.5));
        final x = center.x + (point.x - center.x) * scale;
        final y = center.y + (point.y - center.y) * scale;
        ring.add(builder.addVertex(vm.Vector3(x, y, z)));
      }
      return ring;
    }

    final backCap = addRing(
      scale: capScale,
      z: -halfDepth,
      sideNormal: 0,
      depthNormal: -1,
    );
    final backBevel = addRing(
      scale: 1,
      z: -halfDepth + bevelDepth,
      sideNormal: .7,
      depthNormal: -.7,
    );
    final frontBevel = addRing(
      scale: 1,
      z: halfDepth - bevelDepth,
      sideNormal: .7,
      depthNormal: .7,
    );
    final frontCap = addRing(
      scale: capScale,
      z: halfDepth,
      sideNormal: 0,
      depthNormal: 1,
    );

    void connectRings(List<int> outer, List<int> inner) {
      for (var i = 0; i < outline.length; i++) {
        final next = (i + 1) % outline.length;
        final a = outer[i];
        final b = outer[next];
        final c = inner[i];
        final d = inner[next];
        builder
          ..addTriangle(a, b, d)
          ..addTriangle(a, d, c);
      }
    }

    connectRings(backBevel, frontBevel);
    connectRings(frontBevel, frontCap);
    connectRings(backCap, backBevel);

    for (var i = 0; i < triangles.length; i += 3) {
      builder
        ..addTriangle(
          frontCap[triangles[i]],
          frontCap[triangles[i + 1]],
          frontCap[triangles[i + 2]],
        )
        ..addTriangle(
          backCap[triangles[i + 2]],
          backCap[triangles[i + 1]],
          backCap[triangles[i]],
        );
    }
    return builder.build();
  }

  double _polygonArea(List<vm.Vector2> polygon) {
    var area = 0.0;
    for (var i = 0; i < polygon.length; i++) {
      final current = polygon[i];
      final next = polygon[(i + 1) % polygon.length];
      area += current.x * next.y - next.x * current.y;
    }
    return area / 2;
  }

  List<int> _triangulate(List<vm.Vector2> polygon) {
    final remaining = List<int>.generate(polygon.length, (i) => i);
    final result = <int>[];
    while (remaining.length > 3) {
      var clipped = false;
      for (var i = 0; i < remaining.length; i++) {
        final previous =
            remaining[(i - 1 + remaining.length) % remaining.length];
        final current = remaining[i];
        final next = remaining[(i + 1) % remaining.length];
        final a = polygon[previous];
        final b = polygon[current];
        final c = polygon[next];
        if (_cross2(a, b, c) <= 1e-8) continue;
        if (remaining.any((candidate) {
          if (candidate == previous ||
              candidate == current ||
              candidate == next) {
            return false;
          }
          return _insideTriangle(polygon[candidate], a, b, c);
        })) {
          continue;
        }
        result
          ..add(previous)
          ..add(current)
          ..add(next);
        remaining.removeAt(i);
        clipped = true;
        break;
      }
      if (!clipped) {
        throw StateError('Could not triangulate the Staunton knight profile.');
      }
    }
    result.addAll(remaining);
    return result;
  }

  double _cross2(vm.Vector2 a, vm.Vector2 b, vm.Vector2 c) =>
      (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);

  bool _insideTriangle(
    vm.Vector2 point,
    vm.Vector2 a,
    vm.Vector2 b,
    vm.Vector2 c,
  ) {
    const epsilon = -1e-8;
    return _cross2(a, b, point) >= epsilon &&
        _cross2(b, c, point) >= epsilon &&
        _cross2(c, a, point) >= epsilon;
  }

  Node _makePiece(String square, String fen) {
    final white = fen == fen.toUpperCase();
    final wood = _materials[white ? 'whitePiece' : 'blackPiece']!;
    final accent = _materials[white ? 'lightAccent' : 'darkAccent']!;
    final role = fen.toLowerCase();
    final root = Node(name: 'piece:$square:$fen')
      ..position = _squareWorld(square, y: .16);
    if (role == 'n') {
      // Knights turn about 35 degrees off the file, always looking across to
      // the middle of the board: the a-d side faces right and the e-h side
      // faces left, and each colour looks toward the opposing side.
      final file = square.codeUnitAt(0) - 0x61;
      // White turns less so its profile stays visible from White's camera.
      final turn = white ? math.pi * .11 : -math.pi * .2;
      root.rotation = vm.Quaternion.axisAngle(
        vm.Vector3(0, 1, 0),
        file < 4 ? math.pi - turn : turn,
      );
    } else if (!white) {
      root.rotation = vm.Quaternion.axisAngle(vm.Vector3(0, 1, 0), math.pi);
    }

    final model = _modelParts[role];
    if (model != null) {
      root.add(
        Node(mesh: Mesh(model.$1, wood))..localTransform = model.$2.clone(),
      );
      return root;
    }

    _addPart(root, 'piece:$role', wood, vm.Vector3.zero());
    _addPart(
      root,
      'torus',
      accent,
      vm.Vector3(0, .075, 0),
      scale: vm.Vector3(1, .75, 1),
    );
    _addPart(
      root,
      'torus',
      accent,
      vm.Vector3(0, .18, 0),
      scale: vm.Vector3(.82, .68, .82),
    );

    switch (role) {
      case 'p':
        _addPart(
          root,
          'sphere',
          wood,
          vm.Vector3(0, .91, 0),
          scale: vm.Vector3(.34, .34, .34),
        );
      case 'r':
        _addPart(
          root,
          'torus',
          accent,
          vm.Vector3(0, 1.075, 0),
          scale: vm.Vector3(.82, .72, .82),
        );
        for (final x in const [-.17, .17]) {
          for (final z in const [-.17, .17]) {
            _addPart(root, 'battlement', wood, vm.Vector3(x, 1.13, z));
          }
        }
      case 'b':
        _addPart(
          root,
          'sphere',
          _materials[white ? 'detail' : 'blackDetail']!,
          vm.Vector3(.055, .94, .12),
          scale: vm.Vector3(.035, .17, .025),
          rotation: vm.Quaternion.axisAngle(vm.Vector3(0, 0, 1), -.42),
        );
        _addPart(
          root,
          'sphere',
          accent,
          vm.Vector3(0, 1.31, 0),
          scale: vm.Vector3(.08, .08, .08),
        );
      case 'q':
        _addPart(
          root,
          'torus',
          accent,
          vm.Vector3(0, 1.10, 0),
          scale: vm.Vector3(.78, .72, .78),
        );
        for (var i = 0; i < 6; i++) {
          final angle = math.pi * 2 * i / 6;
          _addPart(
            root,
            'sphere',
            wood,
            vm.Vector3(math.cos(angle) * .22, 1.145, math.sin(angle) * .22),
            scale: vm.Vector3(.09, .09, .09),
          );
        }
        _addPart(
          root,
          'sphere',
          wood,
          vm.Vector3(0, 1.34, 0),
          scale: vm.Vector3(.11, .11, .11),
        );
      case 'k':
        _addPart(root, 'crossStem', wood, vm.Vector3(0, 1.385, 0));
        _addPart(root, 'crossbar', wood, vm.Vector3(0, 1.43, 0));
        _addPart(
          root,
          'sphere',
          accent,
          vm.Vector3(0, 1.55, 0),
          scale: vm.Vector3(.065, .065, .065),
        );
      case 'n':
        _addPart(
          root,
          'knightHead',
          wood,
          vm.Vector3.zero(),
          scale: vm.Vector3(1, .9, 1),
        );
        for (final side in const [-1.0, 1.0]) {
          _addPart(
            root,
            'sphere',
            wood,
            vm.Vector3(-.015, .96, side * .15),
            scale: vm.Vector3(.22, .22, .09),
          );
          _addPart(
            root,
            'sphere',
            _materials[white ? 'detail' : 'lightEye']!,
            vm.Vector3(.15, 1.07, side * .223),
            scale: vm.Vector3(.04, .04, .022),
          );
          _addPart(
            root,
            'sphere',
            _materials[white ? 'detail' : 'blackDetail']!,
            vm.Vector3(.285, .965, side * .142),
            scale: vm.Vector3(.018, .024, .018),
          );
          for (final (x, y, angle) in [(-.18, 1.12, .5), (-.255, .94, .42)]) {
            _addPart(
              root,
              'sphere',
              accent,
              vm.Vector3(x, y, side * .19),
              scale: vm.Vector3(.045, .16, .028),
              rotation: vm.Quaternion.axisAngle(vm.Vector3(0, 0, 1), angle),
            );
          }
        }
        _addPart(
          root,
          'sphere',
          accent,
          vm.Vector3(.23, .91, 0),
          scale: vm.Vector3(.11, .09, .12),
        );
    }
    return root;
  }

  void _reconcilePieces(
    Map<String, String> oldPieces,
    Map<String, String> next,
  ) {
    for (final entry in _pieceNodes.entries.toList()) {
      if (next[entry.key] != oldPieces[entry.key] ||
          next[entry.key] != entry.value.name.split(':').last) {
        _scene.remove(entry.value);
        _pieceNodes.remove(entry.key);
      }
    }
    for (final entry in next.entries) {
      if (_pieceNodes.containsKey(entry.key)) continue;
      final node = _makePiece(entry.key, entry.value);
      _pieceNodes[entry.key] = node;
      _scene.add(node);
    }
    _position
      ..clear()
      ..addAll(next);
  }

  void _syncPieces(Map<String, String> oldPieces, Map<String, String> next) {
    final from = widget.lastMoveFrom;
    final to = widget.lastMoveTo;
    final sourceFen = from == null ? null : oldPieces[from];
    final targetFen = to == null ? null : next[to];
    final canSlide =
        from != null &&
        to != null &&
        from != to &&
        _validSquare(from) &&
        _validSquare(to) &&
        sourceFen != null &&
        targetFen != null &&
        (targetFen.toLowerCase() == sourceFen.toLowerCase() ||
            (sourceFen.toLowerCase() == 'p' &&
                const {'q', 'r', 'b', 'n'}.contains(targetFen.toLowerCase())));

    if (!canSlide) {
      _reconcilePieces(oldPieces, next);
      return;
    }

    final moving = _pieceNodes.remove(from);
    if (moving == null) {
      _reconcilePieces(oldPieces, next);
      return;
    }
    final captured = _pieceNodes.remove(to);
    if (captured != null) _scene.remove(captured);
    var slideNode = moving;
    if (targetFen != sourceFen) {
      _scene.remove(moving);
      slideNode = _makePiece(from, targetFen);
      _scene.add(slideNode);
    }
    final start = _squareWorld(from, y: .16);
    final finish = _squareWorld(to, y: .16);
    slideNode.position = start;
    _movingNode = slideNode;
    _moveFromWorld = start;
    _moveToWorld = finish;

    // Reconcile captures, promotions, and any other changed pieces (including
    // the rook in castling) while the selected piece slides on the scene.
    final remaining = Map<String, String>.from(next)..remove(to);
    final oldRemaining = Map<String, String>.from(oldPieces)
      ..remove(from)
      ..remove(to);
    _reconcilePieces(oldRemaining, remaining);
    _pieceNodes[to] = slideNode;
    _position
      ..clear()
      ..addAll(next);
    _moveAnimation.forward(from: 0);
  }

  void _animatePiece() {
    final node = _movingNode;
    final from = _moveFromWorld;
    final to = _moveToWorld;
    if (node == null || from == null || to == null) return;
    final t = _moveCurve.value;
    node.position = vm.Vector3(
      from.x + (to.x - from.x) * t,
      .16,
      from.z + (to.z - from.z) * t,
    );
    if (_moveAnimation.isCompleted) {
      _movingNode = null;
      _moveFromWorld = null;
      _moveToWorld = null;
    }
  }

  bool _validSquare(String square) => RegExp(r'^[a-h][1-8]$').hasMatch(square);

  void _updateTargets(Set<String> oldTargets, Set<String> nextTargets) {
    for (final square in oldTargets.difference(nextTargets)) {
      final node = _targetNodes.remove(square);
      if (node != null) _scene.remove(node);
      _targetOccupancy.remove(square);
    }
    for (final square in nextTargets) {
      if (!_validSquare(square)) continue;
      final occupied = widget.pieces.containsKey(square);
      if (oldTargets.contains(square) && _targetOccupancy[square] == occupied) {
        continue;
      }
      final previous = _targetNodes.remove(square);
      if (previous != null) _scene.remove(previous);
      final marker =
          Node(
              name: 'legal-target:$square',
              mesh: Mesh(
                _geometry[occupied ? 'targetRing' : 'marker']!,
                _materials['target']!,
              ),
            )
            ..position = _squareWorld(square, y: .22)
            ..raycastable = false;
      _targetNodes[square] = marker;
      _targetOccupancy[square] = occupied;
      _scene.add(marker);
    }
  }

  void _updateArrows(List<SceneArrow> nextArrows) {
    for (final node in _arrowNodes) {
      _scene.remove(node);
    }
    _arrowNodes.clear();
    for (final arrow in nextArrows) {
      if (!_validSquare(arrow.from) || !_validSquare(arrow.to)) continue;
      final start = _squareWorld(arrow.from, y: .25);
      final end = _squareWorld(arrow.to, y: .25);
      final delta = end - start;
      final length = delta.length;
      if (length < .1) continue;
      final rotation = vm.Quaternion.fromTwoVectors(
        vm.Vector3(0, 1, 0),
        delta.normalized(),
      );
      final material = _pbr(arrow.color, roughness: .45);
      final line =
          Node(
              name: 'arrow-line:${arrow.from}-${arrow.to}',
              mesh: Mesh(_geometry['arrow']!, material),
            )
            ..position = (start + end) * .5
            ..scale = vm.Vector3(1, length * .68, 1)
            ..rotation = rotation
            ..raycastable = false;
      final head =
          Node(
              name: 'arrow-head:${arrow.from}-${arrow.to}',
              mesh: Mesh(_geometry['arrowHead']!, material),
            )
            ..position = start + delta * .86
            ..rotation = rotation
            ..raycastable = false;
      _arrowNodes
        ..add(line)
        ..add(head);
      _scene
        ..add(line)
        ..add(head);
    }
  }

  void _updateHighlights() {
    for (final entry in _squareMaterials.entries) {
      final square = entry.key;
      final highlight = widget.highlights[square];
      const base = Colors.white;
      entry.value.baseColorFactor = _colorVector(
        highlight == null ? base : Color.alphaBlend(highlight, base),
      );
      entry.value.roughnessFactor = .58;
    }
  }

  @override
  void didUpdateWidget(ChessSceneBoard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.orientation != widget.orientation) _yaw = _homeYaw;
    if (!_ready) return;
    if (!mapEquals(oldWidget.pieces, widget.pieces)) {
      _syncPieces(_position, widget.pieces);
    }
    if (!mapEquals(oldWidget.highlights, widget.highlights)) {
      _updateHighlights();
    }
    if (!setEquals(oldWidget.legalTargets, widget.legalTargets) ||
        !mapEquals(oldWidget.pieces, widget.pieces)) {
      _updateTargets(oldWidget.legalTargets, widget.legalTargets);
    }
    if (!listEquals(oldWidget.arrows, widget.arrows)) {
      _updateArrows(widget.arrows);
    }
  }

  void _viewScaleStart(ScaleStartDetails details) => _zoomStart = _zoom;

  void _viewScaleUpdate(ScaleUpdateDetails details) {
    setState(() {
      final d = details.focalPointDelta;
      _yaw = (_yaw + d.dx * .008) % (math.pi * 2);
      _elevation = (_elevation - d.dy * .006).clamp(.32, 1.25).toDouble();
      if (details.pointerCount > 1) {
        _zoom = (_zoomStart / details.scale).clamp(.6, 1.5).toDouble();
      }
    });
  }

  PerspectiveCamera _cameraFor(Size size) {
    // A view taller than it is wide backs off until the board's width fits.
    final aspect = size.height <= 0 ? 1.0 : size.width / size.height;
    final distance = math.max(21.5, 22.5 / aspect) * _zoom;
    final horizontal = distance * math.cos(_elevation);
    final target = vm.Vector3(0, .35, 0);
    final eye =
        target +
        vm.Vector3(
          math.sin(_yaw) * horizontal,
          distance * math.sin(_elevation) + .3,
          math.cos(_yaw) * horizontal,
        );
    return PerspectiveCamera(
      fovRadiansY: 27 * vm.degrees2Radians,
      position: eye,
      target: target,
    );
  }

  void _wheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    // Claim the scroll so nothing behind the board moves with it.
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      setState(() {
        _zoom = (_zoom * math.exp(event.scrollDelta.dy * .0015))
            .clamp(.6, 1.5)
            .toDouble();
      });
    });
  }

  /// The piece node a mesh node belongs to, or null.
  Node? _pieceRootOf(Node node) {
    for (Node? n = node; n != null; n = n.parent) {
      if (n.name.startsWith('piece:')) return n;
    }
    return null;
  }

  /// The square under a touch. Pieces count as well as squares, so tapping the
  /// head of a tall piece picks the piece's own square instead of the square
  /// the ray reaches behind it.
  String? _hitSquare(Offset local) {
    final camera = _camera;
    if (camera == null || _viewSize.isEmpty) return null;
    final ray = camera.screenPointToRay(local, _viewSize);
    final hit = _scene.raycast(
      ray,
      where: (node) =>
          node.name.startsWith('square:') || _pieceRootOf(node) != null,
    );
    if (hit == null) return null;
    final name = hit.node.name;
    if (name.startsWith('square:')) return name.substring('square:'.length);
    final root = _pieceRootOf(hit.node);
    if (root == null) return null;
    for (final entry in _pieceNodes.entries) {
      if (identical(entry.value, root)) return entry.key;
    }
    return null;
  }

  void _tap(TapUpDetails details) {
    final square = _hitSquare(details.localPosition);
    if (square != null) widget.onSquareTapped?.call(square);
  }

  void _panStart(DragStartDetails details) {
    _dragStart = details.localPosition;
    _dragEnd = details.localPosition;
  }

  void _panUpdate(DragUpdateDetails details) {
    _dragEnd = details.localPosition;
  }

  void _panEnd(DragEndDetails details) {
    final from = _dragStart == null ? null : _hitSquare(_dragStart!);
    final to = _dragEnd == null ? null : _hitSquare(_dragEnd!);
    _dragStart = null;
    _dragEnd = null;
    if (from != null && to != null && from != to) {
      widget.onSquaresDragged?.call(from, to);
    }
  }

  void _resetCamera() {
    setState(() {
      _yaw = _homeYaw;
      _elevation = 1.0;
      _zoom = 1.0;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return const Center(child: CircularProgressIndicator());
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        _viewSize = Size(constraints.maxWidth, constraints.maxHeight);
        _camera = _cameraFor(_viewSize);
        final movable = widget.onSquaresDragged != null;
        final turning = _viewMode || !movable;
        return Stack(
          fit: StackFit.expand,
          children: [
            Listener(
              onPointerSignal: _wheel,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                // A drag starts on the square where the pointer went down.
                dragStartBehavior: DragStartBehavior.down,
                onTapUp: _tap,
                onPanStart: turning ? null : _panStart,
                onPanUpdate: turning ? null : _panUpdate,
                onPanEnd: turning ? null : _panEnd,
                onScaleStart: turning ? _viewScaleStart : null,
                onScaleUpdate: turning ? _viewScaleUpdate : null,
                child: SceneView(
                  _scene,
                  camera: _camera,
                  loadingBuilder: (_, _) =>
                      const Center(child: CircularProgressIndicator()),
                ),
              ),
            ),
            Positioned(
              top: 4,
              right: 4,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (movable)
                    IconButton.filledTonal(
                      tooltip: _viewMode
                          ? 'Move pieces'
                          : 'Move view: drag to rotate, pinch to zoom',
                      visualDensity: VisualDensity.compact,
                      isSelected: _viewMode,
                      onPressed: () => setState(() => _viewMode = !_viewMode),
                      icon: const Icon(Icons.threed_rotation, size: 18),
                      selectedIcon: Icon(
                        Icons.threed_rotation,
                        size: 18,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  IconButton.filledTonal(
                    tooltip: 'Reset board view',
                    visualDensity: VisualDensity.compact,
                    onPressed: _resetCamera,
                    icon: const Icon(Icons.center_focus_strong, size: 18),
                  ),
                  if (widget.onToggleExpanded != null)
                    IconButton.filledTonal(
                      tooltip: widget.expanded
                          ? 'Close large board'
                          : 'Large board',
                      visualDensity: VisualDensity.compact,
                      onPressed: widget.onToggleExpanded,
                      icon: Icon(
                        widget.expanded
                            ? Icons.close_fullscreen
                            : Icons.open_in_full,
                        size: 18,
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  void dispose() {
    _moveAnimation.dispose();
    super.dispose();
  }
}
