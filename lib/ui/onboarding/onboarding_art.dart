import 'package:material_ui/material_ui.dart';

import '../../import/import_model.dart';
import '../../core/theme.dart';
import '../app_logo.dart';
import '../import/import_notes.dart' show importAppsHere;
import '../import/import_parts.dart' show ImportAppMark, ImportAppWords;

/// What the visual side of each onboarding step shows.
enum OnboardingArt {
  welcome,
  everywhere,
  appearance,
  import,
  kapyAi,
  checkIn,
  pro,
  done,
  welcomeBack,
}

/// The visual side of an onboarding step: the desktop window's left panel and
/// the phone's top panel.
///
/// Everything here is a real Kapy Notes thing (the welcome note, the window,
/// the import list, the mark), drawn from the live palette so a theme picked
/// in the step beside it shows here at once. Each piece of motion plays once,
/// when the step appears, on one clock; handoffs/onboarding/MOTION.md times
/// every move. Under Reduce Motion the clock is a 150 ms fade of the finished
/// picture, with nothing sliding, scaling or counting.
class OnboardingVisual extends StatefulWidget {
  const OnboardingVisual({super.key, required this.art, this.phone = false});

  final OnboardingArt art;

  /// Whether the steps are on a phone, where Make it yours shows the look
  /// on a phone rather than on a computer's window.
  final bool phone;

  /// How long each step's motion runs, in milliseconds.
  static double lengthOf(OnboardingArt art) => switch (art) {
    OnboardingArt.welcome => 1100,
    OnboardingArt.everywhere => 1300,
    OnboardingArt.appearance => 300,
    OnboardingArt.import => 1400,
    OnboardingArt.kapyAi => 1200,
    OnboardingArt.checkIn => 1100,
    OnboardingArt.pro || OnboardingArt.done || OnboardingArt.welcomeBack => 300,
  };

  @override
  State<OnboardingVisual> createState() => _OnboardingVisualState();
}

class _OnboardingVisualState extends State<OnboardingVisual>
    with SingleTickerProviderStateMixin {
  late final AnimationController _clock = AnimationController(vsync: this);
  bool? _reduce;

  double get _length => OnboardingVisual.lengthOf(widget.art);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.disableAnimationsOf(context);
    if (reduce == _reduce) return;
    _reduce = reduce;
    _clock
      ..duration = Duration(milliseconds: reduce ? 150 : _length.round())
      ..forward(from: 0);
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  // A picture: its words are drawn at its own sizes, and the person's text
  // size, which would push them over each other, is left to the page's.
  Widget build(BuildContext context) => RepaintBoundary(
    child: MediaQuery.withNoTextScaling(
      child: AnimatedBuilder(
        animation: _clock,
        builder: (context, _) {
          final reduce = _reduce ?? false;
          final art = _draw(context, reduce ? _length : _clock.value * _length);
          return reduce ? Opacity(opacity: _clock.value, child: art) : art;
        },
      ),
    ),
  );

  Widget _draw(BuildContext context, double t) {
    final p = context.palette;
    return switch (widget.art) {
      OnboardingArt.welcome => _welcome(p, t),
      OnboardingArt.everywhere => _everywhere(p, t),
      OnboardingArt.appearance => _rise(
        _at(t, 0, 300),
        widget.phone
            ? _PhoneFrame(p, scale: 1.5, child: _NoteCard(p, width: 236))
            : _MiniWindow(p),
      ),
      OnboardingArt.import => _import(p, t),
      OnboardingArt.kapyAi => _kapyAi(p, t),
      OnboardingArt.checkIn => _checkIn(p, t),
      OnboardingArt.done => Opacity(
        opacity: _at(t, 0, 300),
        child: _NoteCard(p, width: 320, invitation: true),
      ),
      OnboardingArt.pro || OnboardingArt.welcomeBack => Opacity(
        opacity: _at(t, 0, 300),
        child: const AppLogo(size: 60, excludeFromSemantics: true),
      ),
    };
  }

  Widget _welcome(CalcPalette p, double t) {
    double line(int i) => _at(t, 240 + 70.0 * i, 240);
    double chip(int i) => _at(t, 360 + 70.0 * i, 160);
    final count = _at(t, 590, 500);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _rise(
          _at(t, 0, 320),
          const AppLogo(size: 60, excludeFromSemantics: true),
          by: 0,
          scale: 0.92,
        ),
        const SizedBox(height: 20),
        _rise(
          _at(t, 80, 320),
          _NoteCard(
            p,
            width: 300,
            line: line,
            chip: chip,
            total: (welcomeNoteTotal * count).toStringAsFixed(2),
          ),
        ),
      ],
    );
  }

  Widget _everywhere(CalcPalette p, double t) {
    final here = _at(t, 900, 200);
    final there = _at(t, 1100, 200);
    return SizedBox(
      width: 340,
      height: 270,
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: 20,
            child: _rise(_at(t, 0, 300), _NoteCard(p, width: 212, oats: here)),
          ),
          Positioned(
            right: 0,
            top: 24,
            child: _rise(
              _at(t, 150, 400),
              _PhoneFrame(p, child: _NoteCard(p, width: 236, oats: there)),
              by: 0,
              dx: 24,
            ),
          ),
        ],
      ),
    );
  }

  Widget _import(CalcPalette p, double t) {
    // The first four apps Import offers on this device, as it shows them.
    final apps = onboardingImportApps;
    const folderTop = _ImportRow.listHeight + 40.0;
    final folder = _at(t, 60, 280) * (0.85 + 0.15 * _at(t, 1190, 200));
    return SizedBox(
      width: 280,
      height: folderTop + _ImportRow.height + 8,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Opacity(
            opacity: _at(t, 0, 280),
            child: _Card(
              p,
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final app in apps)
                    _ImportRow(
                      p,
                      mark: ImportAppMark(app: app, size: 20),
                      name: app.label,
                      detail: ImportAppWords.of(app).subtitle,
                    ),
                ],
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: _ImportRow.listHeight + 10,
            child: RotatedBox(
              quarterTurns: 3,
              child: KapyIcon(
                KapyIcons.arrowBackRounded,
                size: 20,
                color: p.textTertiary,
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: folderTop,
            child: Opacity(
              opacity: folder,
              child: _Card(
                p,
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: _ImportRow(
                  p,
                  mark: KapyIcon(
                    KapyIcons.folderOutlined,
                    size: 20,
                    color: p.textSecondary,
                  ),
                  name: ImportApp.evernote.folderName,
                  detail: '212 notes, 31 pictures',
                ),
              ),
            ),
          ),
          for (final (i, app) in apps.indexed)
            if (_at(t, 500 + 90.0 * i, 420, Curves.easeInOutCubic)
                case final drift when drift > 0 && drift < 1)
              // Only the app's icon travels, from its row to the folder's.
              Positioned(
                left: 12,
                top: _lerp(
                  6 + _ImportRow.height * i + _ImportRow.iconInset,
                  folderTop + 4 + _ImportRow.iconInset,
                  drift,
                ),
                child: Opacity(
                  opacity: 1 - drift,
                  child: ImportAppMark(app: app, size: 20),
                ),
              ),
        ],
      ),
    );
  }

  Widget _kapyAi(CalcPalette p, double t) {
    const answer = '22.89 in all: coffee 12.40, oats 3.99 and pastries 6.50.';
    final words = answer.split(' ');
    final written = ((t - 450) / 40).floor().clamp(0, words.length);
    final answered = 450 + 40.0 * words.length;
    final shown = words.take(written).join(' ');
    final hidden = words.skip(written).join(' ');
    return _rise(
      _at(t, 0, 300),
      _Card(
        p,
        width: 310,
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Kapy AI',
              style: handTitle(size: 17, line: 22, color: p.textPrimary),
            ),
            const SizedBox(height: 14),
            Align(
              alignment: Alignment.centerRight,
              child: _rise(
                _at(t, 120, 240),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: p.controlBackground,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    'What did I spend on breakfast?',
                    style: _text(13, 18, p.textPrimary),
                  ),
                ),
                by: 0,
                dx: 12,
              ),
            ),
            const SizedBox(height: 14),
            // The whole answer lays out from the first frame, the unwritten
            // words clear, so writing it in never reflows the panel.
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: shown),
                  TextSpan(
                    text: shown.isEmpty ? hidden : ' $hidden',
                    style: const TextStyle(color: Colors.transparent),
                  ),
                ],
              ),
              style: _text(13, 19, p.textPrimary),
            ),
            const SizedBox(height: 14),
            _rise(
              _at(t, answered, 200),
              Container(
                padding: const EdgeInsets.fromLTRB(8, 3, 10, 3),
                decoration: BoxDecoration(
                  color: p.controlBackground,
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    KapyIcon(
                      KapyIcons.fileOutlined,
                      size: 12,
                      color: p.textSecondary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Welcome to Kapy Notes',
                      style: _text(11, 14, p.textSecondary),
                    ),
                  ],
                ),
              ),
              by: 0,
              scale: 0.96,
            ),
          ],
        ),
      ),
    );
  }

  /// The day's question as a notification says it, then the entry it opens
  /// being written in.
  Widget _checkIn(CalcPalette p, double t) {
    const written = 'Long walk after work. The deck went out, finally.';
    final words = written.split(' ');
    final typed = ((t - 640) / 45).floor().clamp(0, words.length);
    final shown = words.take(typed).join(' ');
    final hidden = words.skip(typed).join(' ');
    return SizedBox(
      width: 300,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _rise(
            _at(t, 0, 320),
            _Card(
              p,
              padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
              child: Row(
                children: [
                  const AppLogo(size: 32, excludeFromSemantics: true),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Kapy Notes',
                                style: _text(12, 16, p.textSecondary),
                              ),
                            ),
                            Text('now', style: _text(12, 16, p.textTertiary)),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'How was your day?',
                          style: _text(14, 19, p.textPrimary, weight: 500),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            by: -12,
          ),
          const SizedBox(height: 14),
          _rise(
            _at(t, 380, 300),
            _Card(
              p,
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'My day',
                    style: handTitle(size: 17, line: 22, color: p.textPrimary),
                  ),
                  const SizedBox(height: 10),
                  // Laid out whole from the first frame, the unwritten words
                  // clear, so the writing never reflows the card.
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: shown),
                        TextSpan(
                          text: shown.isEmpty ? hidden : ' $hidden',
                          style: const TextStyle(color: Colors.transparent),
                        ),
                      ],
                    ),
                    style: _text(13, 19, p.textPrimary),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The apps step 4 draws: the first four Import offers on this device.
/// The first four apps Import offers here that hold notes; Reminders and
/// Microsoft To Do hold to-dos, so the tour leaves them out, and Apple
/// Notes shows once where Import offers it two ways.
List<ImportApp> get onboardingImportApps {
  final labels = <String>{};
  return importAppsHere(const [])
      .where((app) => app != ImportApp.reminders && labels.add(app.label))
      .take(4)
      .toList();
}

/// The welcome note's total, which the first step counts up to.
const double welcomeNoteTotal = 22.89;

/// Progress of one move on a clock of [t] milliseconds: 0 before [delay],
/// 1 once [length] has passed, eased between.
double _at(
  double t,
  double delay,
  double length, [
  Curve curve = Curves.easeOutCubic,
]) => curve.transform(((t - delay) / length).clamp(0.0, 1.0));

double _lerp(double a, double b, double t) => a + (b - a) * t;

/// Fades [child] in as [p] goes from 0 to 1 while it moves [by] points up
/// and [dx] points left into place and grows from [scale]. At 1 every
/// transform is the identity.
Widget _rise(
  double p,
  Widget child, {
  double by = 12,
  double dx = 0,
  double scale = 1,
}) => Opacity(
  opacity: p,
  child: Transform.translate(
    offset: Offset(dx * (1 - p), by * (1 - p)),
    child: Transform.scale(scale: _lerp(scale, 1, p), child: child),
  ),
);

TextStyle _text(
  double size,
  double line,
  Color color, {
  double weight = 400,
  bool tabular = false,
}) => chromeStyle(
  size: size,
  line: line,
  weight: weight,
  color: color,
  tabular: tabular,
);

class _Card extends StatelessWidget {
  const _Card(this.p, {required this.child, this.width, this.padding});

  final CalcPalette p;
  final Widget child;
  final double? width;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    padding: padding,
    decoration: BoxDecoration(
      color: p.cardBackground,
      borderRadius: BorderRadius.circular(AppRadii.card),
      border: Border.all(color: p.pageBorder, width: 0.5),
    ),
    child: child,
  );
}

/// The welcome note as the app draws it: numbers in the body ink, each
/// result in a grey chip and only the total's chip in orange.
class _NoteCard extends StatelessWidget {
  const _NoteCard(
    this.p, {
    required this.width,
    this.line = _shown,
    this.chip = _shown,
    this.total = '22.89',
    this.oats,
    this.invitation = false,
  });

  final CalcPalette p;
  final double width;

  /// How far line i (the title, the subtitle, three sums, then the total)
  /// has come in, and how far its result chip has.
  final double Function(int i) line;
  final double Function(int i) chip;
  final String total;

  /// How far Oats has gone from 3.99 to 4.50, carrying the total with it;
  /// null when it never changes.
  final double? oats;

  /// Whether to go on to the note's last two lines.
  final bool invitation;

  static double _shown(int _) => 1;

  @override
  Widget build(BuildContext context) {
    final body = _text(13, 20, p.textPrimary);
    Widget swap(String from, String to, double progress, TextStyle style) =>
        Stack(
          alignment: Alignment.centerRight,
          children: [
            Opacity(
              opacity: 1 - progress,
              child: Text(from, style: style),
            ),
            Opacity(
              opacity: progress,
              child: Text(to, style: style),
            ),
          ],
        );
    Widget pill(Widget text, Color fill) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: text,
    );
    Widget sum(int i, String label, String value, {String? changedTo}) {
      final chipStyle = _text(12, 18, p.resultPillText, tabular: true);
      final figure = changedTo == null
          ? Text(value, style: chipStyle)
          : swap(value, changedTo, oats!, chipStyle);
      return _rise(
        line(i),
        Row(
          children: [
            Expanded(
              child: changedTo == null
                  ? Text('$label $value', style: body)
                  : Row(
                      children: [
                        Text('$label ', style: body),
                        swap(value, changedTo, oats!, body),
                      ],
                    ),
            ),
            Opacity(
              opacity: chip(i),
              child: pill(figure, p.resultPillBackground),
            ),
          ],
        ),
        by: 6,
      );
    }

    final totalStyle = _text(
      12,
      18,
      p.totalPillText,
      weight: 500,
      tabular: true,
    );
    return _Card(
      p,
      width: width,
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _rise(
            line(0),
            Text(
              'Welcome to Kapy Notes',
              style: _text(17, 22, p.textPrimary, weight: 600),
            ),
            by: 6,
          ),
          const SizedBox(height: 6),
          _rise(
            line(1),
            Text(
              'This note is also a calculator.',
              style: _text(13, 20, p.textSecondary),
            ),
            by: 6,
          ),
          const SizedBox(height: 10),
          sum(2, 'Coffee:', '12.40'),
          const SizedBox(height: 6),
          sum(3, 'Oats:', '3.99', changedTo: oats == null ? null : '4.50'),
          const SizedBox(height: 6),
          sum(4, 'Pastries:', '6.50'),
          const SizedBox(height: 12),
          _rise(
            line(5),
            Row(
              children: [
                Expanded(child: Text('total', style: body)),
                Opacity(
                  opacity: chip(5),
                  child: pill(
                    oats == null
                        ? Text(total, style: totalStyle)
                        : swap('22.89', '23.40', oats!, totalStyle),
                    p.totalPillBackground,
                  ),
                ),
              ],
            ),
            by: 6,
          ),
          if (invitation) ...[
            const SizedBox(height: 14),
            Text('Edit any number above and the results keep up.', style: body),
            const SizedBox(height: 6),
            Text('Now try 20% of 60, or 9 km in miles.', style: body),
          ],
        ],
      ),
    );
  }
}

/// A phone, its screen showing [child] scaled to fit, [scale] times the
/// size it is drawn at beside a computer.
class _PhoneFrame extends StatelessWidget {
  const _PhoneFrame(this.p, {required this.child, this.scale = 1});

  final CalcPalette p;
  final Widget child;
  final double scale;

  @override
  Widget build(BuildContext context) => Container(
    width: 118 * scale,
    height: 228 * scale,
    padding: EdgeInsets.fromLTRB(4 * scale, 20 * scale, 4 * scale, 4 * scale),
    decoration: BoxDecoration(
      color: p.cardBackground,
      borderRadius: BorderRadius.circular(24 * scale),
      border: Border.all(color: p.checkboxBorder, width: 3 * scale),
    ),
    child: Align(
      alignment: Alignment.topCenter,
      child: FittedBox(fit: BoxFit.fitWidth, child: child),
    ),
  );
}

/// A small Kapy Notes window: the list beside the welcome note, in whatever
/// theme and mode are on now.
class _MiniWindow extends StatelessWidget {
  const _MiniWindow(this.p);

  final CalcPalette p;

  @override
  Widget build(BuildContext context) {
    Widget row(String title, String detail, {bool selected = false}) =>
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? p.selectedBackground : null,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _text(10, 13, p.textPrimary, weight: 500),
              ),
              const SizedBox(height: 2),
              Text(
                detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _text(9, 12, p.textSecondary),
              ),
            ],
          ),
        );
    return Container(
      width: 360,
      height: 250,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: p.sidebarBackground,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.separator, width: 0.5),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 130,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 14, 6, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  row(
                    'Welcome to Kapy Notes',
                    'This note is also a calculator.',
                    selected: true,
                  ),
                  row('Trip budget', 'Flights 420, hotel 3 × 95'),
                  row('Reading list', 'Piranesi, The Overstory'),
                  row('Groceries', 'Oats, coffee, eggs'),
                ],
              ),
            ),
          ),
          Container(width: 0.5, color: p.separator),
          Expanded(
            child: ColoredBox(
              color: p.editorBackground,
              child: Align(
                alignment: Alignment.topLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: _NoteCard(p, width: 300),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ImportRow extends StatelessWidget {
  const _ImportRow(
    this.p, {
    required this.mark,
    required this.name,
    required this.detail,
  });

  final CalcPalette p;
  final Widget mark;
  final String name;
  final String detail;

  static const double height = 46;
  static const double iconInset = (height - 20) / 2;
  static const double listHeight = 12 + 4 * height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          mark,
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: _text(13, 16, p.textPrimary, weight: 500)),
                const SizedBox(height: 1),
                Text(detail, style: _text(11, 14, p.textSecondary)),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
