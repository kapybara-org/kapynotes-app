part of '../settings_dialog.dart';

class _DefaultNotePickerDialog extends StatelessWidget {
  const _DefaultNotePickerDialog({
    required this.notes,
    required this.selectedId,
  });

  final List<Note> notes;
  final String? selectedId;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.sizeOf(context);
    return AlertDialog(
      title: const Text('Note opened at launch'),
      contentPadding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
      actionsPadding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
      content: SizedBox(
        width: math.min(410, media.width - 80),
        height: math.min(380, 54.0 * (notes.length + 1)),
        child: ListView.separated(
          itemCount: notes.length + 1,
          separatorBuilder: (_, _) => Divider(
            height: AppHairline.of(context),
            thickness: AppHairline.of(context),
            color: context.palette.separator,
          ),
          itemBuilder: (context, index) {
            final note = index == 0 ? null : notes[index - 1];
            final selected =
                note?.id == selectedId || (note == null && selectedId == null);
            return Semantics(
              selected: selected,
              button: true,
              child: ListTile(
                key: ValueKey(
                  note == null
                      ? 'default-note-option-last-opened'
                      : 'default-note-option-${note.id}',
                ),
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                title: Text(note?.title ?? 'Last opened note'),
                subtitle: note == null
                    ? const Text('Continue where you left off')
                    : null,
                trailing: KapyIcon(
                  selected
                      ? KapyIcons.checkCircleRounded
                      : KapyIcons.circleOutlined,
                  size: 18,
                  color: selected
                      ? Theme.of(context).colorScheme.primary
                      : context.palette.textTertiary,
                ),
                onTap: () => Navigator.of(context).pop(note?.id ?? ''),
              ),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

/// The currency plain numbers count in: the region's, or one of those the
/// rates are known for, found by its code or the words a note writes it with,
/// and shown with its symbol.
class _CurrencyPickerDialog extends StatefulWidget {
  const _CurrencyPickerDialog({
    required this.codes,
    required this.selected,
    required this.label,
    required this.words,
  });

  final List<String> codes;
  final String? selected;
  final String Function(String? code) label;
  final List<String> Function(String code) words;

  @override
  State<_CurrencyPickerDialog> createState() => _CurrencyPickerDialogState();
}

class _CurrencyPickerDialogState extends State<_CurrencyPickerDialog> {
  String _query = '';

  /// A code with its symbol, where it has one: INR ₹.
  String _shown(String? code) {
    if (code == null) return widget.label(code);
    final symbol = widget.words(code).firstOrNull;
    return symbol == null || RegExp(r'\p{L}', unicode: true).hasMatch(symbol)
        ? code
        : '$code $symbol';
  }

  bool _matches(String? code, String query) =>
      _shown(code).toLowerCase().contains(query) ||
      (code != null &&
          widget.words(code).any((word) => word.toLowerCase().contains(query)));

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.sizeOf(context);
    final palette = context.palette;
    final accent = Theme.of(context).colorScheme.primary;
    final query = _query.trim().toLowerCase();
    final options = <String?>[
      for (final code in <String?>[null, ...widget.codes])
        if (_matches(code, query)) code,
    ];
    return AlertDialog(
      title: const Text('Currency'),
      contentPadding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
      actionsPadding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
      content: SizedBox(
        width: math.min(360, media.width - 80),
        height: (media.height - 220).clamp(240.0, 440.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('currency-search'),
              contextMenuBuilder: kapyTextFieldMenu,
              style: TextStyle(
                fontSize: AppPlatform.isWindows ? AppTypeScale.control : 13,
              ),
              decoration: InputDecoration(
                hintText: 'Search currencies',
                prefixIcon: const KapyIcon(KapyIcons.searchRounded, size: 16),
                prefixIconConstraints: const BoxConstraints(
                  minWidth: 34,
                  minHeight: 32,
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 9,
                ),
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppRadii.control),
                ),
              ),
              onChanged: (value) => setState(() => _query = value),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: options.isEmpty
                  ? Center(
                      child: Text(
                        'No matching currencies',
                        style: TextStyle(color: palette.textSecondary),
                      ),
                    )
                  : ListView.builder(
                      itemExtent: 44,
                      itemCount: options.length,
                      itemBuilder: (context, index) {
                        final code = options[index];
                        final selected = code == widget.selected;
                        return Semantics(
                          selected: selected,
                          button: true,
                          child: ListTile(
                            key: ValueKey(
                              'currency-option-${code ?? 'region'}',
                            ),
                            dense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 10,
                            ),
                            title: Text(_shown(code)),
                            trailing: KapyIcon(
                              selected
                                  ? KapyIcons.checkCircleRounded
                                  : KapyIcons.circleOutlined,
                              size: 18,
                              color: selected ? accent : palette.textTertiary,
                            ),
                            onTap: () => Navigator.of(context).pop(code ?? ''),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

class _TimeZonePickerDialog extends StatefulWidget {
  const _TimeZonePickerDialog({required this.selectedId});

  final String? selectedId;

  @override
  State<_TimeZonePickerDialog> createState() => _TimeZonePickerDialogState();
}

class _TimeZonePickerDialogState extends State<_TimeZonePickerDialog> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.sizeOf(context);
    final matches = AppTimeZones.locationIds
        .where((id) => AppTimeZones.matches(id, _query))
        .toList(growable: false);
    final systemMatches =
        AppTimeZones.matches(null, _query) ||
        'follow this device'.contains(_query.trim().toLowerCase());
    final options = <String?>[if (systemMatches) null, ...matches];

    return AlertDialog(
      title: const Text('Time zone'),
      contentPadding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
      actionsPadding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
      content: SizedBox(
        width: math.min(410, media.width - 80),
        height: (media.height - 220).clamp(240.0, 520.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('time-zone-search'),
              contextMenuBuilder: kapyTextFieldMenu,
              style: TextStyle(
                fontSize: AppPlatform.isWindows ? AppTypeScale.control : 13,
              ),
              decoration: InputDecoration(
                hintText: 'Search cities or regions',
                prefixIcon: const KapyIcon(KapyIcons.searchRounded, size: 16),
                prefixIconConstraints: const BoxConstraints(
                  minWidth: 34,
                  minHeight: 32,
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 9,
                ),
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppRadii.control),
                ),
              ),
              onChanged: (value) => setState(() => _query = value),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: options.isEmpty
                  ? Center(
                      child: Text(
                        'No matching time zones',
                        style: TextStyle(color: context.palette.textSecondary),
                      ),
                    )
                  : ListView.separated(
                      itemCount: options.length,
                      separatorBuilder: (_, _) => Divider(
                        height: AppHairline.of(context),
                        thickness: AppHairline.of(context),
                        color: context.palette.separator,
                      ),
                      itemBuilder: (context, index) {
                        final id = options[index];
                        return _TimeZoneOption(
                          key: ValueKey(
                            id == null
                                ? 'time-zone-option-system'
                                : 'time-zone-option-$id',
                          ),
                          locationId: id,
                          selected: widget.selectedId == id,
                          onTap: () => Navigator.of(context).pop(id ?? ''),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

class _TimeZoneOption extends StatelessWidget {
  const _TimeZoneOption({
    super.key,
    required this.locationId,
    required this.selected,
    required this.onTap,
  });

  final String? locationId;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final accent = Theme.of(context).colorScheme.primary;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              Expanded(
                child: SettingsRowCopy(
                  title: AppTimeZones.displayName(locationId),
                  subtitle: locationId == null
                      ? 'Follow this device · ${AppTimeZones.offsetLabel(null)}'
                      : AppTimeZones.offsetLabel(locationId),
                ),
              ),
              const SizedBox(width: 10),
              KapyIcon(
                selected
                    ? KapyIcons.checkCircleRounded
                    : KapyIcons.circleOutlined,
                size: 17,
                color: selected ? accent : palette.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A setting whose choices are pictures: its name, then the pictures beside
/// it, or under it, wrapping, where they don't all fit beside it. On a phone
/// they sit under the name and scroll sideways, the last one peeking past
/// the card's edge.
class _PictureRow extends StatelessWidget {
  const _PictureRow({required this.title, required this.choices, this.onReset});

  final String title;
  final _PictureChoices<Object?> choices;

  /// See [SettingsRow.onReset].
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final inset = SettingsMetrics.inset;
    const ring = _PictureChoices.ring;
    final onReset = this.onReset;
    final name = Text(
      title,
      style: chromeStyle(
        size: SettingsMetrics.titleSize,
        line: SettingsMetrics.titleLine,
        weight: AppWeight.regular,
        color: palette.textPrimary,
      ),
    );
    if (!AppPlatform.hasPointer) {
      return Padding(
        padding: EdgeInsets.fromLTRB(inset - ring, 12, 0, 14 - ring),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.only(left: ring, right: inset - ring),
              child: Row(
                children: [
                  Expanded(child: name),
                  if (onReset != null) SettingsResetButton(onPressed: onReset),
                ],
              ),
            ),
            const SizedBox(height: 10 - ring),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.only(right: inset - ring),
              child: choices,
            ),
          ],
        ),
      );
    }
    // Beside the name while they all fit there, as the boards set them.
    // Where they don't, as in a narrow window or at larger text, they go
    // under it and wrap, so every one shows and none is cut at the card's
    // edge (KAP-1077); at the accessibility text sizes they always do, as a
    // row's control does.
    return LayoutBuilder(
      builder: (context, constraints) {
        final room =
            (constraints.maxWidth -
                    inset -
                    (inset - ring) -
                    SettingsMetrics.gap) *
                3 /
                4 -
            (onReset == null ? 0 : 28);
        final beside =
            !accessibilityTextSize(context) &&
            choices.naturalWidth(context) <= room;
        if (!beside) {
          return Padding(
            padding: EdgeInsets.fromLTRB(
              inset - ring,
              10,
              inset - ring,
              10 - ring,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: ring),
                  child: Row(
                    children: [
                      Expanded(child: name),
                      if (onReset != null)
                        SettingsResetButton(onPressed: onReset),
                    ],
                  ),
                ),
                const SizedBox(height: 10 - ring),
                choices,
              ],
            ),
          );
        }
        return Padding(
          padding: EdgeInsets.fromLTRB(
            inset,
            10 - ring,
            inset - ring,
            10 - ring,
          ),
          child: Row(
            children: [
              Expanded(child: name),
              SizedBox(width: SettingsMetrics.gap),
              Flexible(
                flex: 3,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (onReset != null) ...[
                        SettingsResetButton(onPressed: onReset),
                        const SizedBox(width: 4),
                      ],
                      Flexible(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: choices,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// A choice drawn as pictures, each named under it and ringed in the accent
/// once chosen: light or dark, the themes, paper, writing font, page width.
class _PictureChoices<T> extends StatelessWidget {
  const _PictureChoices({
    required this.options,
    required this.selected,
    required this.onSelected,
    required this.labelFor,
    required this.keyFor,
    required this.picture,
    required this.size,
    this.gap = 10,
    this.tooltipFor,
  });

  final List<T> options;
  final T selected;
  final ValueChanged<T> onSelected;
  final String Function(T option) labelFor;
  final Key Function(T option) keyFor;
  final Widget Function(T option) picture;
  final Size size;
  final double gap;
  final String Function(T option)? tooltipFor;

  /// The chosen ring is drawn outside the picture, so each carries this
  /// much room all round for the ring to sit inside its own bounds.
  static const double ring = 2;

  /// How wide they are on one line, beside a pointer: each as wide as its
  /// picture or its name, whichever is wider, with its ring's room.
  double naturalWidth(BuildContext context) =>
      _lineWidth(_widths(context, size.width));

  /// How wide each is beside a pointer, its picture [pictureWidth] across.
  List<double> _widths(BuildContext context, double pictureWidth) {
    final scaler = MediaQuery.textScalerOf(context);
    final palette = context.palette;
    return [
      for (final option in options)
        () {
          final painter = TextPainter(
            text: TextSpan(
              text: labelFor(option),
              style: _labelStyle(
                palette.textPrimary,
                chosen: option == selected,
              ),
            ),
            textDirection: TextDirection.ltr,
            textScaler: scaler,
            maxLines: 1,
          )..layout();
          final width = math.max(pictureWidth, painter.width) + 2 * ring;
          painter.dispose();
          return width;
        }(),
    ];
  }

  double _lineWidth(Iterable<double> widths) =>
      widths.fold(0.0, (sum, width) => sum + width) +
      (widths.length - 1) * (gap - 2 * ring);

  /// How many go on each line where they wrap under their name in [room]:
  /// as many lines as they need, each as full as the others, so none is
  /// left alone on the last (KAP-1049). Zero where they can't be even, as
  /// three on two lines; null where an even line is too wide, as with the
  /// longer names on one, and they wrap as they come.
  int? _evenLine(List<double> widths, double room) {
    var lines = 1;
    var line = <double>[];
    for (final width in widths) {
      if (line.isNotEmpty && _lineWidth([...line, width]) > room) {
        lines++;
        line = [];
      }
      line.add(width);
    }
    final each = (widths.length / lines).ceil();
    if (each > 1 && widths.length - (lines - 1) * each == 1) return 0;
    for (var start = 0; start < widths.length; start += each) {
      final end = math.min(start + each, widths.length);
      if (_lineWidth(widths.sublist(start, end)) > room) return null;
    }
    return each;
  }

  /// The least a picture shrinks to so that all of them keep to one line,
  /// rather than one going alone onto the next: a theme's size beside a
  /// mode's.
  static const double _leastScale = 0.7;

  TextStyle _labelStyle(Color color, {required bool chosen}) => chromeStyle(
    size: 12,
    line: 16,
    weight: chosen ? AppWeight.medium : AppWeight.regular,
    color: color,
  );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final scaler = MediaQuery.textScalerOf(context);
    // On a phone, where they scroll sideways under their name, every choice
    // is as wide as the widest name, set as if chosen, so they share the row
    // equally and none moves when another is picked. Beside a pointer each
    // is as wide as its own name, as the boards set them.
    double? width;
    for (final option in AppPlatform.hasPointer ? <T>[] : options) {
      final painter = TextPainter(
        text: TextSpan(
          text: labelFor(option),
          style: _labelStyle(palette.textPrimary, chosen: true),
        ),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      width = math.max(width ?? size.width, painter.width.ceilToDouble());
      painter.dispose();
    }
    Widget choice(T option, {Size? pictureSize}) {
      final picture = pictureSize ?? size;
      final chosen = option == selected;
      final label = labelFor(option);
      final button = Semantics(
        button: true,
        selected: chosen,
        inMutuallyExclusiveGroup: true,
        label: label,
        child: InkWell(
          key: keyFor(option),
          onTap: () {
            if (!chosen) onSelected(option);
          },
          borderRadius: BorderRadius.circular(9),
          child: Padding(
            padding: const EdgeInsets.all(ring),
            child: SizedBox(
              width: width,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: picture.width,
                    height: picture.height,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(7),
                    ),
                    foregroundDecoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(
                        color: chosen ? palette.accent : palette.separator,
                        width: chosen ? ring : 1,
                        strokeAlign: BorderSide.strokeAlignOutside,
                      ),
                    ),
                    child: this.picture(option),
                  ),
                  const SizedBox(height: 6),
                  ExcludeSemantics(
                    child: Text(
                      label,
                      maxLines: 1,
                      style: _labelStyle(
                        chosen ? palette.textPrimary : palette.textSecondary,
                        chosen: chosen,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      final tooltip = tooltipFor?.call(option);
      return tooltip == null || !AppPlatform.hasPointer
          ? button
          : Tooltip(message: tooltip, child: button);
    }

    // On one line wherever they have the room or scroll; under a name with
    // too little, they wrap.
    Widget wrap() => Wrap(
      spacing: gap - 2 * ring,
      runSpacing: 8,
      children: [for (final option in options) choice(option)],
    );
    if (!AppPlatform.hasPointer) return wrap();
    return LayoutBuilder(
      builder: (context, constraints) {
        final room = constraints.maxWidth;
        final widths = _widths(context, size.width);
        if (!room.isFinite || _lineWidth(widths) <= room) return wrap();
        // Wrapped, the lines are even: six as three and three, not five
        // and one.
        final each = _evenLine(widths, room);
        if (each == null) return wrap();
        if (each > 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              for (var start = 0; start < options.length; start += each)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: gap - 2 * ring,
                  children: [
                    for (final option in options.skip(start).take(each))
                      choice(option),
                  ],
                ),
            ],
          );
        }
        // Where they can't be, as Auto, Light and Dark would be two and
        // one, the pictures shrink a little to keep all of them on one
        // line, and past that each goes on its own.
        for (var scale = 0.98; scale >= _leastScale - 0.001; scale -= 0.02) {
          if (_lineWidth(_widths(context, size.width * scale)) > room) {
            continue;
          }
          return Row(
            mainAxisSize: MainAxisSize.min,
            spacing: gap - 2 * ring,
            children: [
              for (final option in options)
                choice(option, pictureSize: size * scale),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [for (final option in options) choice(option)],
        );
      },
    );
  }
}
