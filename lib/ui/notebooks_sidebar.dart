import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../core/toast.dart';
import '../data/folders.dart';
import '../data/note.dart';
import 'app_logo.dart';
import 'back_entry.dart';
import 'editor/editor_context_menu.dart' show kapyTextFieldMenu;
import 'folders_ui.dart' show folderRefusalText;
import 'note_lift.dart';
import 'notebook_actions.dart' show saveNotebookName;
import 'notebook_cover.dart';
import 'page_turn.dart' show EdgePull, SidePull;
import 'tag_ui.dart' show notesCount;

/// The colours of the sidebar's paper, light and dark (KAPY-286's Paper
/// design, Sanjay's pick).
@immutable
class SidebarPaper {
  const SidebarPaper._({
    required this.paper,
    required this.ink,
    required this.quiet,
    required this.icon,
    required this.here,
    required this.well,
    required this.wellOn,
    required this.switchOn,
    required this.switchOff,
    required this.dim,
    required this.shadow,
    required this.edge,
    required this.wire,
    required this.highlight,
    required this.hole,
  });

  static const light = SidebarPaper._(
    paper: Color(0xFFFFFCF7),
    ink: Color(0xFF2A211A),
    quiet: Color(0xFFA39687),
    icon: Color(0xFF525252),
    here: Color(0x1FE8772E),
    well: Color(0x0D2A211A),
    wellOn: Color(0xFFFFFFFF),
    switchOn: Color(0xFF171717),
    switchOff: Color(0xFF8C8C8C),
    dim: Color(0x2E1C1612),
    shadow: Color(0x262A211A),
    edge: Color(0x142A211A),
    wire: Color(0xFF7C766F),
    highlight: Color(0xFFE6E1DA),
    hole: Color(0xFFB8B1A8),
  );

  static const dark = SidebarPaper._(
    paper: Color(0xFF1F1C18),
    ink: Color(0xFFF4EFE8),
    quiet: Color(0xFF8A8279),
    icon: Color(0xFFA8A8A8),
    here: Color(0x29E8772E),
    well: Color(0x12FFFFFF),
    wellOn: Color(0x2EFFFFFF),
    switchOn: Color(0xFFF2F2F2),
    switchOff: Color(0xFF7A7A7A),
    dim: Color(0x2E000000),
    shadow: Color(0x80000000),
    edge: Color(0x00000000),
    wire: Color(0xFF6E6962),
    highlight: Color(0xFF9A948C),
    hole: Color(0xFF0B0A09),
  );

  static SidebarPaper of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? dark : light;

  final Color paper;
  final Color ink;
  final Color quiet;
  final Color icon;

  /// "Where you are": a soft orange tint.
  final Color here;
  final Color well;
  final Color wellOn;
  final Color switchOn;
  final Color switchOff;
  final Color dim;
  final Color shadow;
  final Color edge;
  final Color wire;
  final Color highlight;
  final Color hole;

  /// The orange of New notebook's + and of a place's icon where you are.
  static const accent = Color(0xFFD9692A);
}

/// How the sidebar lays out at a screen's width and text size.
@immutable
class SidebarMetrics {
  const SidebarMetrics._({
    required this.width,
    required this.full,
    required this.largeText,
  });

  /// The screen's width less 97, at most 340; below 375 wide, or at the
  /// accessibility text sizes, the whole width, with ✕ to close it.
  factory SidebarMetrics.of(BuildContext context) {
    final media = MediaQuery.of(context);
    final screen = media.size.width;
    final scale = media.textScaler.scale(17) / 17;
    final full = screen < narrowest || scale >= accessibilityScale;
    return SidebarMetrics._(
      width: full ? screen : math.min(widest, screen - room),
      full: full,
      largeText: scale >= largestStandardScale,
    );
  }

  final double width;
  final bool full;

  /// At the largest standard text size or past it, where the list and grid
  /// switch moves up beside "Notebooks".
  final bool largeText;

  static const double widest = 340;
  static const double room = 97;
  static const double narrowest = 375;

  /// iOS's largest standard size, xxxL, reads body text at 23 over 17.
  static const double largestStandardScale = 1.3;

  /// The first accessibility size, AX1, reads body text at 28 over 17.
  static const double accessibilityScale = 1.6;
}

/// Opens and closes the sidebar, and lets a drag from the screen's edge or
/// a swipe on Notes pull it in (see [SidePull]).
class NotebooksSidebarController extends ChangeNotifier implements SidePull {
  _NotebooksSidebarHostState? _host;

  /// Whether it is open or opening.
  bool get isOpen => _host?._open ?? false;

  void open() => _host?._settle(true);
  void close() => _host?._settle(false);

  @override
  void start() => _host?._dragStart(opening: true);

  @override
  void update(double across) => _host?._dragBy(across);

  @override
  void end(double velocity) => _host?._dragEnd(velocity);

  void _changed() => notifyListeners();
}

/// The sidebar over [child], which stays still: the panel slides in from
/// the left over an 18% dim that fades with it, in about 300 ms with no
/// bounce, or fades in place under reduce motion. A tap on the page or a
/// drag left closes it, and so does Back, first. With [edgePull], a drag
/// from the screen's left 20 pt opens it, as on an iPhone's tabs.
class NotebooksSidebarHost extends StatefulWidget {
  const NotebooksSidebarHost({
    super.key,
    required this.controller,
    required this.panel,
    required this.child,
    this.edgePull = false,
  });

  final NotebooksSidebarController controller;
  final WidgetBuilder panel;
  final Widget child;
  final bool edgePull;

  static const Duration motion = Duration(milliseconds: 300);
  static const Duration fade = Duration(milliseconds: 200);

  /// The settle: quick out of the start, easing into place, never past it.
  static const Curve curve = Cubic(0.32, 0.72, 0, 1);

  /// How far, or how fast, a drag has to go to open or close it.
  static const double openShare = 0.33;
  static const double closeShare = 0.67;
  static const double flick = 700;

  @override
  State<NotebooksSidebarHost> createState() => _NotebooksSidebarHostState();
}

class _NotebooksSidebarHostState extends State<NotebooksSidebarHost>
    with SingleTickerProviderStateMixin {
  // Reduce Motion gets its own fade rather than a cut short slide.
  late final _shown = AnimationController(
    vsync: this,
    duration: NotebooksSidebarHost.motion,
    animationBehavior: AnimationBehavior.preserve,
  )..addListener(_moved);

  bool _open = false;
  bool _dragging = false;
  double _width = 300;
  late final _back = BackEntry(() => _settle(false));

  bool get _still => MediaQuery.disableAnimationsOf(context);

  @override
  void initState() {
    super.initState();
    widget.controller._host = this;
  }

  @override
  void didUpdateWidget(NotebooksSidebarHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      if (oldWidget.controller._host == this) oldWidget.controller._host = null;
      widget.controller._host = this;
    }
  }

  @override
  void dispose() {
    if (widget.controller._host == this) widget.controller._host = null;
    _back.close();
    _shown.dispose();
    super.dispose();
  }

  void _moved() => setState(() {});

  void _setOpen(bool open) {
    if (_open == open) return;
    _open = open;
    if (open) {
      _back.open(context);
    } else {
      _back.close();
    }
    widget.controller._changed();
  }

  void _settle(bool open, {double velocity = 0}) {
    if (!mounted) return;
    _dragging = false;
    _setOpen(open);
    if (!open) FocusManager.instance.primaryFocus?.unfocus();
    final target = open ? 1.0 : 0.0;
    if (_still) {
      _shown.animateTo(
        target,
        duration: NotebooksSidebarHost.fade,
        curve: Curves.linear,
      );
      return;
    }
    final left = (target - _shown.value).abs();
    _shown.animateTo(
      target,
      duration: NotebooksSidebarHost.motion * math.max(left, 0.35),
      curve: NotebooksSidebarHost.curve,
    );
  }

  void _dragStart({required bool opening}) {
    _shown.stop();
    _dragging = true;
    if (opening) _setOpen(true);
  }

  void _dragBy(double across) {
    if (!_dragging) return;
    _shown.value = (_shown.value + across / _width).clamp(0.0, 1.0);
  }

  void _dragEnd(double velocity) {
    if (!_dragging) return;
    final open = velocity.abs() >= NotebooksSidebarHost.flick
        ? velocity > 0
        : _shown.value > NotebooksSidebarHost.openShare;
    _settle(open, velocity: velocity);
  }

  /// A drag left on the panel or the page beside it.
  void _closeDragStart(DragStartDetails _) => _dragStart(opening: false);
  void _closeDragUpdate(DragUpdateDetails details) =>
      _dragBy(details.primaryDelta ?? 0);
  void _closeDragEnd(DragEndDetails details) {
    if (!_dragging) return;
    final velocity = details.primaryVelocity ?? 0;
    final open = velocity.abs() >= NotebooksSidebarHost.flick
        ? velocity > 0
        : _shown.value > NotebooksSidebarHost.closeShare;
    _settle(open, velocity: velocity);
  }

  @override
  Widget build(BuildContext context) {
    final metrics = SidebarMetrics.of(context);
    _width = metrics.width;
    final paper = SidebarPaper.of(context);
    final value = _shown.value;
    final shown = value > 0 || _open;
    final still = _still;
    final t = value;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        widget.child,
        // Kept as the sidebar comes in, so the drag that pulls it goes on to
        // its end; the dim over it takes every touch once it shows.
        if (widget.edgePull) EdgePull(pull: widget.controller),
        if (shown) ...[
          Positioned.fill(
            child: Semantics(
              button: true,
              label: 'Close sidebar',
              onTap: () => _settle(false),
              excludeSemantics: true,
              child: GestureDetector(
                key: const ValueKey('sidebar-dim'),
                behavior: HitTestBehavior.opaque,
                onTap: () => _settle(false),
                onHorizontalDragStart: _closeDragStart,
                onHorizontalDragUpdate: _closeDragUpdate,
                onHorizontalDragEnd: _closeDragEnd,
                child: ColoredBox(
                  color: paper.dim.withValues(alpha: paper.dim.a * t),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: metrics.width,
            child: Opacity(
              opacity: still ? t : 1,
              child: Transform.translate(
                offset: Offset(still ? 0 : -(1 - t) * (metrics.width + 20), 0),
                child: BlockSemantics(
                  child: Semantics(
                    scopesRoute: true,
                    namesRoute: true,
                    explicitChildNodes: true,
                    label: 'Notebooks',
                    onDismiss: () => _settle(false),
                    child: GestureDetector(
                      key: const ValueKey('sidebar-panel'),
                      behavior: HitTestBehavior.translucent,
                      onHorizontalDragStart: _closeDragStart,
                      onHorizontalDragUpdate: _closeDragUpdate,
                      onHorizontalDragEnd: _closeDragEnd,
                      child: SidebarSheet(
                        full: metrics.full,
                        child: Builder(builder: widget.panel),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// The panel's paper: #FFFCF7, dark #1F1C18, its right corners rounded 30
/// with a soft shadow, square and flat at full width.
class SidebarSheet extends StatelessWidget {
  const SidebarSheet({super.key, required this.full, required this.child});

  final bool full;
  final Widget child;

  static const double radius = 30;

  @override
  Widget build(BuildContext context) {
    final paper = SidebarPaper.of(context);
    final corners = full
        ? BorderRadius.zero
        : const BorderRadius.horizontal(right: Radius.circular(radius));
    return DecoratedBox(
      decoration: BoxDecoration(
        color: paper.paper,
        borderRadius: corners,
        boxShadow: full
            ? null
            : [
                BoxShadow(
                  color: paper.shadow,
                  offset: const Offset(10, 0),
                  blurRadius: 40,
                ),
                BoxShadow(color: paper.edge, offset: const Offset(1, 0)),
              ],
      ),
      child: ClipRRect(
        borderRadius: corners,
        child: Material(type: MaterialType.transparency, child: child),
      ),
    );
  }
}

/// The wire spiral down the panel's left edge: a hole 11 in from the edge
/// every 22, each with a half loop that comes round the screen's edge, in
/// wire with a highlight and one quiet shadow. Decoration only: it takes no
/// touch and says nothing to a screen reader.
class SidebarSpiral extends StatelessWidget {
  const SidebarSpiral({super.key});

  static const double width = 24;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: CustomPaint(
        key: const ValueKey('sidebar-spiral'),
        painter: SpiralPainter(SidebarPaper.of(context)),
        size: Size.infinite,
      ),
    ),
  );
}

class SpiralPainter extends CustomPainter {
  const SpiralPainter(this.paper);

  final SidebarPaper paper;

  static const double pitch = 22;
  static const double holeInset = 11;
  static const double holeRadius = 2.6;

  /// How many loops fit in [height].
  static int loopsIn(double height) => math.max(0, (height / pitch).floor());

  Path _loop(double y) => Path()
    ..moveTo(holeInset, y)
    ..cubicTo(7, y - 6, 1, y - 6, -1, y - 2);

  @override
  void paint(Canvas canvas, Size size) {
    final hole = Paint()..color = paper.hole;
    final shadow = Paint()
      ..color = const Color(0x26000000)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    final wire = Paint()
      ..color = paper.wire
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final highlight = Paint()
      ..color = paper.highlight
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < loopsIn(size.height); i++) {
      final y = i * pitch + pitch / 2;
      canvas.drawCircle(Offset(holeInset, y), holeRadius, hole);
      final loop = _loop(y);
      canvas.drawPath(loop.shift(const Offset(0.6, 1.6)), shadow);
      canvas.drawPath(loop, wire);
      canvas.drawPath(loop.shift(const Offset(-0.3, -0.5)), highlight);
    }
  }

  @override
  bool shouldRepaint(SpiralPainter old) => old.paper != paper;
}

/// ☰, left of a phone page's title: opens the sidebar. It carries the dot
/// for something waiting in Shared. A note carried over it springs the
/// sidebar open after [spring].
class SidebarMenuButton extends StatefulWidget {
  const SidebarMenuButton({
    super.key,
    required this.onPressed,
    this.dot = false,
  });

  final VoidCallback onPressed;
  final bool dot;

  static const spring = Duration(milliseconds: 550);

  @override
  State<SidebarMenuButton> createState() => _SidebarMenuButtonState();
}

class _SidebarMenuButtonState extends State<SidebarMenuButton> {
  Timer? _spring;

  @override
  void initState() {
    super.initState();
    NoteLift.carrying.addListener(_carried);
  }

  @override
  void dispose() {
    NoteLift.carrying.removeListener(_carried);
    _spring?.cancel();
    super.dispose();
  }

  void _carried() {
    final at = NoteLift.carrying.value?.at;
    final box = context.findRenderObject();
    final over =
        at != null &&
        box is RenderBox &&
        box.hasSize &&
        (box.localToGlobal(Offset.zero) & box.size).contains(at);
    if (over == (_spring != null)) return;
    setState(() {
      _spring?.cancel();
      _spring = over
          ? Timer(SidebarMenuButton.spring, () {
              if (!mounted) return;
              setState(() => _spring = null);
              widget.onPressed();
            })
          : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final springing = _spring != null;
    return Semantics(
      container: true,
      button: true,
      label: widget.dot ? 'Notebooks, new in Shared' : 'Notebooks',
      excludeSemantics: true,
      onTap: widget.onPressed,
      child: GestureDetector(
        key: const ValueKey('sidebar-menu'),
        behavior: HitTestBehavior.opaque,
        onTap: widget.onPressed,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: Container(
              key: springing ? const ValueKey('sidebar-menu-springing') : null,
              width: 34,
              height: 34,
              decoration: springing
                  ? BoxDecoration(
                      color: const Color(0xFFFBEDE4),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: const Color(0xFFBD5A22),
                        width: 1.5,
                      ),
                    )
                  : null,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  KapyIcon(
                    KapyIcons.menuRounded,
                    size: 24,
                    color: palette.textHeading,
                  ),
                  if (widget.dot)
                    Positioned(
                      top: 4,
                      right: 2,
                      child: Container(
                        key: const ValueKey('sidebar-menu-dot'),
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          color: waitingMarker,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: palette.sidebarColor,
                            width: 1.5,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A place the sidebar opens: All notes, Shared or Drawings.
enum SidebarPlace { allNotes, shared, drawings }

/// What the sidebar shows as "where you are": a place, or a notebook.
typedef SidebarHere = ({SidebarPlace? place, String? notebookId});

/// What a hold on a notebook in the sidebar does, with where it was held.
typedef NotebookHold = void Function(Folder folder, Rect from);

/// The sidebar's contents (KAP-1004): Kapy Notes' lockup, the places, then
/// the notebooks as a list with fold arrows and counts or a grid of covers,
/// the choice remembered, and New notebook with the switch at the foot.
class NotebooksSidebar extends StatefulWidget {
  const NotebooksSidebar({
    super.key,
    required this.store,
    required this.notes,
    required this.here,
    required this.grid,
    required this.onGrid,
    required this.open,
    required this.onFold,
    required this.onPlace,
    required this.onNotebook,
    required this.onClose,
    this.shared = false,
    this.sharedDot = false,
    this.onHold,
    this.naming,
    this.onNamed,
    this.onFileNote,
  });

  /// The notebooks, or null for a build without them.
  final FolderStore? store;

  /// The notes notebooks hold, which their counts count.
  final List<Note> notes;
  final SidebarHere here;

  /// Whether the notebooks show as a grid of covers rather than a list.
  final bool grid;
  final ValueChanged<bool> onGrid;

  /// The notebooks shown unfolded in the list.
  final Set<String> open;
  final void Function(String folderId, bool open) onFold;
  final ValueChanged<SidebarPlace> onPlace;
  final ValueChanged<String> onNotebook;
  final VoidCallback onClose;

  /// Whether Shared is there, with an account to share from, and whether
  /// something waits in it.
  final bool shared;
  final bool sharedDot;

  /// A hold on a notebook, for its menu; null for none.
  final NotebookHold? onHold;

  /// A notebook being named where it sits, from its menu: a new one inside
  /// [SidebarNaming.parentId], or [SidebarNaming.folderId] renamed.
  final SidebarNaming? naming;

  /// The naming is done, saved or not.
  final VoidCallback? onNamed;

  /// A note carried here let go over a notebook, to go in it; null when the
  /// sidebar takes no notes.
  final void Function(String noteId, String folderId)? onFileNote;

  static const double placeRow = 44;
  static const double notebookRow = 52;
  static const double contentLeft = 30;
  static const double contentRight = 12;
  static const double footRow = 56;
  static const double findPast = 10;

  /// How far a held notebook moves before it leaves its menu and follows
  /// the finger.
  static const double liftAfter = 10;

  /// Free room above the foot that sleeping Kapy needs.
  static const double kapyRoom = 110;

  @override
  State<NotebooksSidebar> createState() => NotebooksSidebarState();
}

/// Where a carried notebook goes on the one under the finger.
enum DropBand { before, inside, after }

/// The notebook a carried one would go to, and how.
typedef NotebookDrop = ({String id, DropBand band});

/// A notebook named where it sits.
@immutable
class SidebarNaming {
  const SidebarNaming.create({required this.parentId}) : folderId = null;
  const SidebarNaming.rename({required String this.folderId}) : parentId = null;

  final String? parentId;
  final String? folderId;
  bool get creating => folderId == null;
}

class NotebooksSidebarState extends State<NotebooksSidebar> {
  final _find = TextEditingController();
  final _scroll = ScrollController();
  final _name = TextEditingController();
  final _nameFocus = FocusNode();
  SidebarNaming? _localNaming;
  NotebookLook? _newLook;
  final _stackKey = GlobalKey();
  final _scrollKey = GlobalKey();
  final _rowKeys = <String, GlobalKey>{};
  ({String id, Offset at})? _held;
  String? _dragging;
  Offset? _dragAt;
  NotebookDrop? _drop;
  String? _noteOver;
  Timer? _edge;

  SidebarNaming? get _naming => widget.naming ?? _localNaming;

  @override
  void initState() {
    super.initState();
    _nameFocus.addListener(_nameFocusChanged);
    NoteLift.carrying.addListener(_noteCarried);
    NoteLift.addDrop(_takeNote);
    _startNaming();
  }

  @override
  void didUpdateWidget(NotebooksSidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.naming != oldWidget.naming) _startNaming();
  }

  @override
  void dispose() {
    NoteLift.carrying.removeListener(_noteCarried);
    NoteLift.removeDrop(_takeNote);
    _edge?.cancel();
    _find.dispose();
    _scroll.dispose();
    _name.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  void _startNaming() {
    final naming = _naming;
    if (naming == null) return;
    final store = widget.store;
    if (store == null) return;
    if (naming.creating) {
      _name.text = '';
      _newLook = nextLook(store.tree);
    } else {
      final folder = store.tree.byId(naming.folderId!);
      _name.text = folder?.name ?? '';
      _name.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _name.text.length,
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _nameFocus.requestFocus();
      if (naming.creating && naming.parentId == null && _scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  /// New notebook at the foot: a row at the end, named where it sits.
  void newNotebook() {
    setState(() => _localNaming = const SidebarNaming.create(parentId: null));
    _startNaming();
  }

  void _nameFocusChanged() {
    if (!_nameFocus.hasFocus && _naming != null) _commitName();
  }

  /// Return or a tap elsewhere saves the name; an empty one makes nothing
  /// and keeps an old name, and one already used beside it says so.
  void _commitName() {
    final naming = _naming;
    final store = widget.store;
    if (naming == null || store == null) return;
    final name = _name.text.trim();
    setState(() => _localNaming = null);
    widget.onNamed?.call();
    saveNotebookName(context, store, naming, name, look: _newLook);
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    if (store == null) return _body(null);
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => _body(store.tree),
    );
  }

  Widget _body(FolderTree? tree) {
    final paper = SidebarPaper.of(context);
    final metrics = SidebarMetrics.of(context);
    final media = MediaQuery.of(context);
    final top = media.padding.top + 2;
    final bottom = math.max(media.padding.bottom, 12.0);
    final foot = NotebooksSidebar.footRow + bottom;
    final count = tree?.folders.length ?? 0;
    final finding = _find.text.trim().isNotEmpty;
    final none = tree != null && count == 0 && _naming == null;
    final switchUp = metrics.largeText && !none;
    // The first loop sits level with All notes.
    final firstLoop = top + 2 + 44 + 22 + NotebooksSidebar.placeRow / 2;
    final slivers = <Widget>[
      SliverToBoxAdapter(child: _logoRow(metrics, paper)),
      if (!finding) SliverToBoxAdapter(child: _places(paper)),
      if (tree != null) ...[
        SliverToBoxAdapter(child: _label(paper, switchUp: switchUp)),
        if (count > NotebooksSidebar.findPast)
          SliverToBoxAdapter(child: _findField(paper)),
        if (none)
          SliverToBoxAdapter(child: _none(paper))
        else if (finding)
          ..._found(tree, paper)
        else if (widget.grid)
          _gridOf(tree, paper)
        else
          SliverList.list(children: _rows(tree, paper)),
      ],
    ];
    return Stack(
      key: _stackKey,
      children: [
        Positioned.fill(
          key: _scrollKey,
          bottom: foot,
          child: CustomScrollView(
            key: const ValueKey('sidebar-scroll'),
            controller: _scroll,
            slivers: [
              SliverPadding(
                padding: EdgeInsets.only(
                  left: NotebooksSidebar.contentLeft,
                  right: NotebooksSidebar.contentRight,
                  top: top,
                ),
                sliver: SliverMainAxisGroup(slivers: slivers),
              ),
              // Sleeping Kapy, where the list leaves him room above the foot.
              SliverLayoutBuilder(
                builder: (context, constraints) =>
                    !widget.grid &&
                        constraints.remainingPaintExtent >=
                            NotebooksSidebar.kapyRoom
                    ? const SliverFillRemaining(
                        hasScrollBody: false,
                        child: _SleepingKapy(),
                      )
                    : const SliverToBoxAdapter(),
              ),
            ],
          ),
        ),
        Positioned(
          left: 0,
          top: firstLoop - SpiralPainter.pitch / 2,
          bottom: 44,
          width: SidebarSpiral.width,
          child: const SidebarSpiral(),
        ),
        // The status bar's band: the list scrolls under it.
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: media.padding.top + 4,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [0.62, 1],
                  colors: [paper.paper, paper.paper.withValues(alpha: 0)],
                ),
              ),
            ),
          ),
        ),
        if (widget.grid && !none)
          Positioned(
            left: 0,
            right: 0,
            bottom: foot,
            height: 60,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [paper.paper.withValues(alpha: 0), paper.paper],
                  ),
                ),
              ),
            ),
          ),
        Positioned(
          left: NotebooksSidebar.contentLeft,
          right: NotebooksSidebar.contentRight,
          bottom: 0,
          height: foot,
          // While it is open, toasts sit on it, above its foot.
          child: ToastClearance.over(
            child: _foot(paper, bottom: bottom, hideSwitch: none || switchUp),
          ),
        ),
        ..._dragMarks(),
      ],
    );
  }

  Widget _logoRow(SidebarMetrics metrics, SidebarPaper paper) => Padding(
    padding: const EdgeInsets.only(top: 2, bottom: 22),
    child: SizedBox(
      height: 44,
      child: Row(
        children: [
          // The lockup is the app's name, drawn at one size whatever the
          // text size.
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(left: 14),
              child: Align(
                alignment: Alignment.centerLeft,
                child: MediaQuery.withNoTextScaling(
                  child: const AppWordmark(
                    key: ValueKey('sidebar-lockup'),
                    markSize: AppLogo.sidebarSize,
                    fontSize: 18,
                  ),
                ),
              ),
            ),
          ),
          if (metrics.full)
            Semantics(
              button: true,
              label: 'Close sidebar',
              excludeSemantics: true,
              onTap: widget.onClose,
              child: Padding(
                padding: const EdgeInsets.only(right: 4),
                child: GestureDetector(
                  key: const ValueKey('sidebar-close'),
                  onTap: widget.onClose,
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: paper.well,
                      shape: BoxShape.circle,
                    ),
                    child: Center(
                      child: KapyIcon(
                        KapyIcons.closeRounded,
                        size: 20,
                        color: paper.icon,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );

  Widget _places(SidebarPaper paper) {
    final here = widget.here.place;
    Widget row(
      SidebarPlace place,
      KapyIconData icon,
      String label, {
      bool dot = false,
    }) {
      final on = here == place;
      return Semantics(
        button: true,
        selected: on,
        label: dot ? '$label, something new' : label,
        excludeSemantics: true,
        onTap: () => widget.onPlace(place),
        child: GestureDetector(
          key: ValueKey('sidebar-place-${place.name}'),
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onPlace(place),
          child: Container(
            constraints: const BoxConstraints(
              minHeight: NotebooksSidebar.placeRow,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: on ? paper.here : null,
              borderRadius: BorderRadius.circular(13),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 28,
                  child: Center(
                    child: KapyIcon(
                      icon,
                      size: 21,
                      color: on ? SidebarPaper.accent : paper.icon,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(label, style: _rowStyle(paper, on ? 600 : 400)),
                ),
                if (dot)
                  Container(
                    key: const ValueKey('sidebar-shared-dot'),
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                      color: waitingMarker,
                      shape: BoxShape.circle,
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 2,
      children: [
        row(SidebarPlace.allNotes, KapyIcons.noteOutlined, 'All notes'),
        if (widget.shared)
          row(
            SidebarPlace.shared,
            KapyIcons.groupOutlined,
            'Shared',
            dot: widget.sharedDot,
          ),
        row(SidebarPlace.drawings, KapyIcons.drawingsOutlined, 'Drawings'),
      ],
    );
  }

  static TextStyle _rowStyle(SidebarPaper paper, double weight) =>
      chromeStyle(size: 16, line: 21, weight: weight, color: paper.ink);

  Widget _label(SidebarPaper paper, {required bool switchUp}) {
    final label = Text(
      'Notebooks',
      key: const ValueKey('sidebar-notebooks-label'),
      style: chromeStyle(
        size: 13,
        line: 16,
        weight: AppWeight.medium,
        color: paper.quiet,
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 22, 0, 6),
      child: switchUp
          ? Row(
              children: [
                Expanded(child: Semantics(header: true, child: label)),
                _ViewSwitch(grid: widget.grid, onGrid: widget.onGrid),
              ],
            )
          : Semantics(header: true, child: label),
    );
  }

  Widget _findField(SidebarPaper paper) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: paper.well,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          KapyIcon(KapyIcons.searchRounded, size: 16, color: paper.quiet),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              key: const ValueKey('sidebar-find'),
              contextMenuBuilder: kapyTextFieldMenu,
              controller: _find,
              onChanged: (_) => setState(() {}),
              textInputAction: TextInputAction.search,
              style: _rowStyle(paper, 400).copyWith(fontSize: 15),
              decoration: InputDecoration.collapsed(
                hintText: 'Find a notebook',
                hintStyle: _rowStyle(
                  paper,
                  400,
                ).copyWith(fontSize: 15, color: paper.quiet),
              ),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _none(SidebarPaper paper) => Padding(
    key: const ValueKey('sidebar-none'),
    padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        Text(
          'No notebooks yet',
          style: chromeStyle(
            size: 15,
            line: 20,
            weight: AppWeight.semibold,
            color: paper.ink,
          ),
        ),
        Text(
          'A notebook keeps notes together: one for work, a trip, or '
          'anything you like.',
          style: chromeStyle(
            size: 13,
            line: 18,
            weight: AppWeight.regular,
            color: paper.quiet,
          ),
        ),
      ],
    ),
  );

  /// The notebooks whose names hold what's typed, at any depth, each with
  /// where it lives; none, an offer to make one by that name.
  List<Widget> _found(FolderTree tree, SidebarPaper paper) {
    final typed = _find.text.trim();
    final query = typed.toLowerCase();
    final found = [
      for (final folder in tree.ordered)
        if (folder.name.toLowerCase().contains(query)) folder,
    ];
    if (found.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: _NewNamedRow(
            name: typed,
            paper: paper,
            onPressed: () {
              final store = widget.store!;
              final refusal = store.checkCreate(typed);
              if (refusal == FolderRefusal.nameTaken) {
                return Toast.show(context, 'There’s already a $typed here');
              }
              if (refusal != null) {
                return Toast.show(
                  context,
                  folderRefusalText(refusal),
                  isError: true,
                );
              }
              final made = store.create(typed);
              if (made == null) return;
              store.setLook(made.id, nextLook(store.tree));
              setState(_find.clear);
              widget.onNotebook(made.id);
            },
          ),
        ),
      ];
    }
    return [
      SliverList.list(
        children: [
          for (final folder in found)
            _row(
              tree,
              folder,
              paper,
              depth: 0,
              where: switch (folder.parentId) {
                final parentId? => 'In ${tree.byId(parentId)?.name}',
                null => null,
              },
              folds: false,
            ),
        ],
      ),
    ];
  }

  List<Widget> _rows(FolderTree tree, SidebarPaper paper) {
    final rows = <Widget>[];
    final naming = _naming;
    void add(String? parentId, int depth) {
      for (final folder in tree.childrenOf(parentId)) {
        rows.add(_row(tree, folder, paper, depth: depth));
        if (widget.open.contains(folder.id)) add(folder.id, depth + 1);
      }
      if (naming != null && naming.creating && naming.parentId == parentId) {
        rows.add(_namingRow(paper, depth));
      }
    }

    add(null, 0);
    return rows;
  }

  Widget _row(
    FolderTree tree,
    Folder folder,
    SidebarPaper paper, {
    required int depth,
    String? where,
    bool folds = true,
  }) {
    final inside = tree.childrenOf(folder.id).isNotEmpty;
    final unfolded = widget.open.contains(folder.id);
    final count = tree.countIn(widget.notes, folder.id);
    final here = widget.here.notebookId == folder.id;
    final naming = _naming;
    final renaming = naming != null && naming.folderId == folder.id;
    final name = renaming
        ? _nameField(paper)
        : Text(
            folder.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: _rowStyle(paper, here ? 600 : 400),
          );
    final spoken = [
      folder.name,
      notesCount(count),
      if (inside && folds)
        unfolded
            ? 'has notebooks inside, unfolded'
            : 'has notebooks inside, folded',
      ?where,
    ].join(', ');
    final row = Builder(
      builder: (rowContext) => Semantics(
        button: true,
        selected: here,
        label: renaming ? null : spoken,
        onTap: renaming ? null : () => widget.onNotebook(folder.id),
        onLongPress: widget.onHold == null || renaming
            ? null
            : () => _hold(folder, rowContext),
        child: GestureDetector(
          key: ValueKey('sidebar-notebook-${folder.id}'),
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: renaming ? null : () => widget.onNotebook(folder.id),
          onLongPressStart: widget.onHold == null || renaming
              ? null
              : (details) => _holdStart(folder, details),
          onLongPressMoveUpdate: widget.onHold == null || renaming
              ? null
              : _heldMoved,
          onLongPressEnd: widget.onHold == null || renaming
              ? null
              : (_) => _letGo(folder, rowContext),
          child: Container(
            constraints: const BoxConstraints(
              minHeight: NotebooksSidebar.notebookRow,
            ),
            padding: EdgeInsets.only(
              left: 14.0 + depth * 20,
              right: 14,
              top: 6,
              bottom: 6,
            ),
            decoration: BoxDecoration(
              color: here || _held?.id == folder.id ? paper.here : null,
              borderRadius: BorderRadius.circular(13),
            ),
            foregroundDecoration: _takes(folder.id) ? _dropMark : null,
            child: Row(
              children: [
                SizedBox(
                  width: 28,
                  child: Center(
                    child: NotebookCover(
                      look: lookOf(folder),
                      width: depth > 0 ? 22 : 24,
                      small: true,
                      stacked: inside,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: ExcludeSemantics(
                          excluding: !renaming,
                          child: where == null
                              ? name
                              : Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    name,
                                    Text(
                                      where,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: chromeStyle(
                                        size: 12,
                                        line: 15,
                                        weight: AppWeight.regular,
                                        color: paper.quiet,
                                      ),
                                    ),
                                  ],
                                ),
                        ),
                      ),
                      if (inside && folds && !renaming)
                        _FoldArrow(
                          id: folder.id,
                          name: folder.name,
                          open: unfolded,
                          onPressed: () => widget.onFold(folder.id, !unfolded),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                ExcludeSemantics(
                  child: Text(
                    '$count',
                    key: ValueKey('sidebar-count-${folder.id}'),
                    style: chromeStyle(
                      size: 13,
                      line: 16,
                      weight: AppWeight.regular,
                      color: paper.quiet,
                      tabular: true,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return _carried(folder, row);
  }

  /// [folder]'s menu, under its row or cover.
  void _hold(Folder folder, BuildContext row) {
    final box = row.findRenderObject();
    final from = box is RenderBox && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : Rect.zero;
    widget.onHold?.call(folder, from);
  }

  /// A hold lifts the notebook, marked: let go where it is, its menu opens;
  /// moved, it follows the finger. The menu waits for the finger, as a
  /// menu opened under it would take the finger away from the drag.
  void _holdStart(Folder folder, LongPressStartDetails details) {
    setState(() => _held = (id: folder.id, at: details.globalPosition));
  }

  /// A held notebook moved: past [NotebooksSidebar.liftAfter] it follows
  /// the finger, to go before, after or inside the notebook under it.
  void _heldMoved(LongPressMoveUpdateDetails details) {
    final held = _held;
    if (held == null) return;
    final at = details.globalPosition;
    if (_dragging == null) {
      if ((at - held.at).distance <= NotebooksSidebar.liftAfter) return;
      _dragging = held.id;
    }
    setState(() {
      _dragAt = at;
      _drop = _dropAt(at);
    });
    _edgeScroll();
  }

  void _letGo(Folder folder, BuildContext row) {
    final id = _dragging;
    final drop = _drop;
    _edge?.cancel();
    _edge = null;
    setState(() {
      _held = null;
      _dragging = null;
      _dragAt = null;
      _drop = null;
    });
    if (id == null) return _hold(folder, row);
    if (drop != null) _place(id, drop);
  }

  /// Puts [id] where [drop] says: at the end inside a notebook, or beside
  /// one, and says where it went if that is a new place.
  void _place(String id, NotebookDrop drop) {
    final store = widget.store;
    if (store == null) return;
    final tree = store.tree;
    final folder = tree.byId(id);
    final target = tree.byId(drop.id);
    if (folder == null || target == null) return;
    final from = folder.parentId;
    final fromIndex = tree.childrenOf(from).indexWhere((f) => f.id == id);
    final FolderRefusal? refusal;
    String? movedTo;
    if (drop.band == DropBand.inside) {
      refusal = store.place(
        id,
        parentId: target.id,
        index: tree.childrenOf(target.id).length,
      );
      if (refusal == null) {
        widget.onFold(target.id, true);
        movedTo = 'into “${target.name}”';
      }
    } else {
      final parentId = target.parentId;
      final siblings = [
        for (final each in tree.childrenOf(parentId))
          if (each.id != id) each.id,
      ];
      refusal = store.place(
        id,
        parentId: parentId,
        index:
            siblings.indexOf(target.id) + (drop.band == DropBand.after ? 1 : 0),
      );
      if (refusal == null && parentId != folder.parentId) {
        movedTo = switch (parentId == null ? null : tree.byId(parentId)) {
          final parent? => 'into “${parent.name}”',
          null => 'to Notebooks',
        };
      }
    }
    if (refusal != null) {
      Toast.show(context, folderRefusalText(refusal), isError: true);
    } else if (movedTo != null) {
      Toast.show(
        context,
        'Moved “${folder.name}” $movedTo',
        action: 'Undo',
        onAction: () => store.place(id, parentId: from, index: fromIndex),
      );
    }
  }

  /// The notebook under [at], with its rect, its own and its notebooks
  /// left out while one of them is carried.
  (Folder, Rect)? _under(Offset at) {
    final tree = widget.store?.tree;
    if (tree == null) return null;
    for (final MapEntry(key: id, value: key) in _rowKeys.entries) {
      final box = key.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (!rect.contains(at)) continue;
      final folder = tree.byId(id);
      if (folder == null) return null;
      if (_dragging case final dragging? when tree.isWithin(id, dragging)) {
        return null;
      }
      return (folder, rect);
    }
    return null;
  }

  NotebookDrop? _dropAt(Offset at) {
    final (folder, rect) = _under(at) ?? (null, Rect.zero);
    if (folder == null) return null;
    final grid = widget.grid;
    final share = grid
        ? (at.dx - rect.left) / rect.width
        : (at.dy - rect.top) / rect.height;
    final band = share < (grid ? 0.22 : 0.28)
        ? DropBand.before
        : share > (grid ? 0.78 : 0.72)
        ? DropBand.after
        : DropBand.inside;
    return (id: folder.id, band: band);
  }

  /// Near the list's top or foot, a carried notebook scrolls it.
  void _edgeScroll() {
    final at = _dragAt;
    final box = _scrollKey.currentContext?.findRenderObject();
    if (at == null || box is! RenderBox || !_scroll.hasClients) return;
    final top = box.localToGlobal(Offset.zero).dy;
    final bottom = top + box.size.height;
    final step = at.dy < top + 100
        ? -((top + 100 - at.dy) / 7).ceilToDouble()
        : at.dy > bottom - 60
        ? ((at.dy - (bottom - 60)) / 7).ceilToDouble()
        : 0.0;
    if (step == 0) {
      _edge?.cancel();
      _edge = null;
      return;
    }
    _edge ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!mounted || _dragAt == null || !_scroll.hasClients) return;
      final position = _scroll.position;
      final at = _dragAt!;
      final step = at.dy < top + 100
          ? -((top + 100 - at.dy) / 7).ceilToDouble()
          : at.dy > bottom - 60
          ? ((at.dy - (bottom - 60)) / 7).ceilToDouble()
          : 0.0;
      final to = (position.pixels + step).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if (to == position.pixels) return;
      _scroll.jumpTo(to);
      setState(() => _drop = _dropAt(at));
    });
  }

  /// A note carried over the sidebar: the notebook under it is marked.
  void _noteCarried() {
    final at = NoteLift.carrying.value?.at;
    final over = at == null || widget.onFileNote == null
        ? null
        : _under(at)?.$1.id;
    if (over != _noteOver) setState(() => _noteOver = over);
  }

  /// A note let go over a notebook goes in it.
  bool _takeNote(NoteLiftState lift) {
    final onFileNote = widget.onFileNote;
    final over = _under(lift.at)?.$1;
    if (mounted) setState(() => _noteOver = null);
    if (onFileNote == null || over == null) return false;
    onFileNote(lift.noteId, over.id);
    return true;
  }

  /// Whether a note, or a notebook, would go inside [id] if let go now.
  bool _takes(String id) =>
      _noteOver == id || _drop == (id: id, band: DropBand.inside);

  static final _dropMark = BoxDecoration(
    borderRadius: BorderRadius.circular(13),
    border: Border.all(color: SidebarPaper.accent, width: 2),
  );

  /// [row], findable under the finger, and faded while it is carried.
  Widget _carried(Folder folder, Widget row) => KeyedSubtree(
    key: _rowKeys.putIfAbsent(folder.id, GlobalKey.new),
    child: Opacity(opacity: _dragging == folder.id ? 0.4 : 1, child: row),
  );

  /// The line where a carried notebook would go, before or after another,
  /// and the notebook itself under the finger.
  List<Widget> _dragMarks() {
    final at = _dragAt;
    final id = _dragging;
    final box = _stackKey.currentContext?.findRenderObject();
    final folder = id == null ? null : widget.store?.tree.byId(id);
    if (at == null || folder == null || box is! RenderBox || !box.hasSize) {
      return const [];
    }
    final origin = box.localToGlobal(Offset.zero);
    final paper = SidebarPaper.of(context);
    final marks = <Widget>[];
    if (_drop case (
      id: final target,
      band: final band,
    ) when band != DropBand.inside) {
      final rowBox = _rowKeys[target]?.currentContext?.findRenderObject();
      if (rowBox is RenderBox && rowBox.hasSize) {
        final rect = (rowBox.localToGlobal(Offset.zero) & rowBox.size).shift(
          -origin,
        );
        final before = band == DropBand.before;
        marks.add(
          widget.grid
              ? Positioned(
                  key: const ValueKey('sidebar-drop-line'),
                  left: before ? rect.left - 9 : rect.right + 7,
                  top: rect.top,
                  width: 2,
                  height: rect.height,
                  child: const ColoredBox(color: SidebarPaper.accent),
                )
              : Positioned(
                  key: const ValueKey('sidebar-drop-line'),
                  left: rect.left + 30,
                  width: rect.width - 36,
                  top: (before ? rect.top : rect.bottom) - 1,
                  height: 2,
                  child: const ColoredBox(color: SidebarPaper.accent),
                ),
        );
      }
    }
    final local = at - origin;
    marks.add(
      Positioned(
        key: const ValueKey('sidebar-drag-card'),
        left: local.dx - 20,
        top: local.dy - 58,
        child: IgnorePointer(
          child: Transform.rotate(
            angle: -0.035,
            child: Container(
              padding: const EdgeInsets.fromLTRB(10, 8, 14, 8),
              decoration: BoxDecoration(
                color: paper.paper,
                borderRadius: BorderRadius.circular(12),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x33000000),
                    blurRadius: 14,
                    offset: Offset(0, 6),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  NotebookCover(look: lookOf(folder), width: 18, small: true),
                  const SizedBox(width: 10),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 180),
                    child: Text(
                      folder.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _rowStyle(paper, 500),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return marks;
  }

  Widget _nameField(SidebarPaper paper, {TextStyle? style}) => TextField(
    key: const ValueKey('sidebar-name-field'),
    contextMenuBuilder: kapyTextFieldMenu,
    controller: _name,
    focusNode: _nameFocus,
    maxLength: folderNameMax,
    maxLines: 1,
    textInputAction: TextInputAction.done,
    onSubmitted: (_) => _nameFocus.unfocus(),
    onTapOutside: (_) => _nameFocus.unfocus(),
    style: style ?? _rowStyle(paper, 400),
    cursorColor: const Color(0xFFBD5A22),
    decoration: InputDecoration.collapsed(
      hintText: 'Name',
      hintStyle: (style ?? _rowStyle(paper, 400)).copyWith(color: paper.quiet),
    ).copyWith(counterText: ''),
  );

  Widget _namingRow(SidebarPaper paper, int depth) => Container(
    key: const ValueKey('sidebar-naming'),
    constraints: const BoxConstraints(minHeight: NotebooksSidebar.notebookRow),
    padding: EdgeInsets.only(left: 14.0 + depth * 20, right: 14),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(13),
      border: Border.all(color: paper.ink, width: 1.5),
    ),
    child: Row(
      children: [
        SizedBox(
          width: 28,
          child: Center(
            child: NotebookCover(
              look: _newLook ?? const NotebookLook('slate'),
              width: depth > 0 ? 22 : 24,
              small: true,
            ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(child: _nameField(paper)),
      ],
    ),
  );

  Widget _gridOf(FolderTree tree, SidebarPaper paper) {
    final naming = _naming;
    final covers = <Widget>[
      for (final folder in tree.top) _cover(tree, folder, paper),
      if (naming != null && naming.creating && naming.parentId == null)
        _namingCover(paper),
    ];
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
      sliver: SliverGrid.count(
        crossAxisCount: 2,
        mainAxisSpacing: 16,
        crossAxisSpacing: 16,
        childAspectRatio: 1 / 1.2,
        children: covers,
      ),
    );
  }

  Widget _cover(FolderTree tree, Folder folder, SidebarPaper paper) {
    final here = widget.here.notebookId == folder.id;
    final inside = tree.childrenOf(folder.id).isNotEmpty;
    final count = tree.countIn(widget.notes, folder.id);
    final naming = _naming;
    final renaming = naming != null && naming.folderId == folder.id;
    final look = lookOf(folder);
    final cover = LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth - (inside ? 4 : 0);
        return Container(
          decoration: here
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(13),
                  boxShadow: [
                    BoxShadow(color: paper.paper, spreadRadius: 2),
                    const BoxShadow(
                      color: SidebarPaper.accent,
                      spreadRadius: 4,
                    ),
                  ],
                )
              : null,
          child: NotebookCover(
            look: look,
            width: w,
            height: constraints.maxHeight,
            name: renaming ? null : folder.name,
            nameField: renaming
                ? _nameField(paper, style: NotebookCover.nameStyle(look))
                : null,
            stacked: inside,
          ),
        );
      },
    );
    final tile = Builder(
      builder: (tileContext) => Semantics(
        button: true,
        selected: here,
        label: renaming
            ? null
            : [
                folder.name,
                notesCount(count),
                if (inside) 'has notebooks inside',
              ].join(', '),
        onTap: renaming ? null : () => widget.onNotebook(folder.id),
        onLongPress: widget.onHold == null || renaming
            ? null
            : () => _hold(folder, tileContext),
        child: GestureDetector(
          key: ValueKey('sidebar-cover-${folder.id}'),
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: renaming ? null : () => widget.onNotebook(folder.id),
          onLongPressStart: widget.onHold == null || renaming
              ? null
              : (details) => _holdStart(folder, details),
          onLongPressMoveUpdate: widget.onHold == null || renaming
              ? null
              : _heldMoved,
          onLongPressEnd: widget.onHold == null || renaming
              ? null
              : (_) => _letGo(folder, tileContext),
          child: ExcludeSemantics(
            excluding: !renaming,
            child: Container(
              foregroundDecoration: _takes(folder.id) ? _dropMark : null,
              child: cover,
            ),
          ),
        ),
      ),
    );
    return _carried(folder, tile);
  }

  Widget _namingCover(SidebarPaper paper) {
    final look = _newLook ?? const NotebookLook('slate');
    return LayoutBuilder(
      key: const ValueKey('sidebar-naming'),
      builder: (context, constraints) => NotebookCover(
        look: look,
        width: constraints.maxWidth,
        height: constraints.maxHeight,
        nameField: _nameField(paper, style: NotebookCover.nameStyle(look)),
      ),
    );
  }

  Widget _foot(
    SidebarPaper paper, {
    required double bottom,
    required bool hideSwitch,
  }) => Stack(
    clipBehavior: Clip.none,
    children: [
      // A short fade above the foot's solid paper.
      Positioned(
        left: 0,
        right: 0,
        top: -22,
        height: 22,
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [paper.paper.withValues(alpha: 0), paper.paper],
              ),
            ),
          ),
        ),
      ),
      Positioned.fill(
        child: ColoredBox(
          color: paper.paper,
          child: Padding(
            padding: EdgeInsets.only(left: 14, bottom: bottom),
            child: Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Semantics(
                      button: true,
                      label: 'New notebook',
                      excludeSemantics: true,
                      onTap: widget.store == null ? null : newNotebook,
                      child: GestureDetector(
                        key: const ValueKey('sidebar-new-notebook'),
                        behavior: HitTestBehavior.opaque,
                        onTap: widget.store == null ? null : newNotebook,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 44),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Padding(
                                padding: EdgeInsets.symmetric(horizontal: 3),
                                child: KapyIcon(
                                  KapyIcons.addRounded,
                                  size: 21,
                                  color: SidebarPaper.accent,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  'New notebook',
                                  maxLines: 2,
                                  style: _rowStyle(paper, AppWeight.medium),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (!hideSwitch)
                  _ViewSwitch(grid: widget.grid, onGrid: widget.onGrid),
              ],
            ),
          ),
        ),
      ),
    ],
  );
}

/// Kapy asleep at the foot of the list, where there is room for him.
class _SleepingKapy extends StatelessWidget {
  const _SleepingKapy();

  static const double _width = 84;

  /// His drawing's own shape, 384 by 216.
  static const double _height = _width * 216 / 384;

  // Sized outright: an image sized by its width alone measures, as the
  // room below the list asks it, as tall as the whole width would make it,
  // which pushed him under the foot and made a short list scroll.
  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.bottomRight,
    child: Padding(
      padding: const EdgeInsets.only(right: NotebooksSidebar.contentRight + 18),
      child: Transform.translate(
        offset: const Offset(0, 46 - _height),
        child: Image.asset(
          NotebookCover.kapyAssets['sleeping']!,
          key: const ValueKey('sidebar-sleeping-kapy'),
          width: _width,
          height: _height,
          excludeFromSemantics: true,
        ),
      ),
    ),
  );
}

/// The arrow after a notebook's name that folds its notebooks away or
/// shows them, a 44 pt target round a 14 pt mark.
class _FoldArrow extends StatelessWidget {
  const _FoldArrow({
    required this.id,
    required this.name,
    required this.open,
    required this.onPressed,
  });

  final String id;
  final String name;
  final bool open;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: open ? 'Fold $name' : 'Unfold $name',
    excludeSemantics: true,
    onTap: onPressed,
    child: GestureDetector(
      key: ValueKey('sidebar-fold-$id'),
      behavior: HitTestBehavior.opaque,
      onTap: onPressed,
      child: SizedBox(
        width: 44,
        height: 44,
        child: Center(
          child: AnimatedRotation(
            turns: open ? 0.5 : 0,
            duration: const Duration(milliseconds: 200),
            child: const KapyIcon(
              KapyIcons.chevronDownRounded,
              size: 14,
              color: Color(0xFF8C8C8C),
            ),
          ),
        ),
      ),
    ),
  );
}

/// List or grid, at the foot, or beside "Notebooks" at the largest text.
class _ViewSwitch extends StatelessWidget {
  const _ViewSwitch({required this.grid, required this.onGrid});

  final bool grid;
  final ValueChanged<bool> onGrid;

  @override
  Widget build(BuildContext context) {
    final paper = SidebarPaper.of(context);
    Widget half(bool forGrid, KapyIconData icon, String label) {
      final on = grid == forGrid;
      return Semantics(
        button: true,
        selected: on,
        label: label,
        excludeSemantics: true,
        onTap: () => onGrid(forGrid),
        child: GestureDetector(
          key: ValueKey('sidebar-view-${forGrid ? 'grid' : 'list'}'),
          behavior: HitTestBehavior.opaque,
          onTap: () => onGrid(forGrid),
          child: Container(
            width: 34,
            height: 32,
            decoration: on
                ? BoxDecoration(
                    color: paper.wellOn,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: paper == SidebarPaper.light
                        ? const [
                            BoxShadow(
                              color: Color(0x242A211A),
                              offset: Offset(0, 1),
                              blurRadius: 3,
                            ),
                          ]
                        : null,
                  )
                : null,
            child: Center(
              child: KapyIcon(
                icon,
                size: 18,
                color: on ? paper.switchOn : paper.switchOff,
              ),
            ),
          ),
        ),
      );
    }

    return MediaQuery.withNoTextScaling(
      child: Container(
        key: const ValueKey('sidebar-view-switch'),
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: paper.well,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            half(false, KapyIcons.listViewRounded, 'List'),
            half(true, KapyIcons.gridViewRounded, 'Grid'),
          ],
        ),
      ),
    );
  }
}

/// "New notebook “…”", where finding found none.
class _NewNamedRow extends StatelessWidget {
  const _NewNamedRow({
    required this.name,
    required this.paper,
    required this.onPressed,
  });

  final String name;
  final SidebarPaper paper;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: 'New notebook “$name”',
    excludeSemantics: true,
    onTap: onPressed,
    child: GestureDetector(
      key: const ValueKey('sidebar-find-new'),
      behavior: HitTestBehavior.opaque,
      onTap: onPressed,
      child: Container(
        constraints: const BoxConstraints(
          minHeight: NotebooksSidebar.notebookRow,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          children: [
            const SizedBox(
              width: 28,
              child: Center(
                child: KapyIcon(
                  KapyIcons.addRounded,
                  size: 20,
                  color: SidebarPaper.accent,
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                'New notebook “$name”',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: chromeStyle(
                  size: 16,
                  line: 21,
                  weight: AppWeight.regular,
                  color: paper.ink,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
