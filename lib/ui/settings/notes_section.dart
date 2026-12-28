part of '../settings_dialog.dart';

extension _NotesSection on _SettingsDialogState {
  Future<void> _chooseCheckInTime() async {
    final checkIn = widget.layoutPrefs.checkIn;
    final chosen = await pickCheckInTime(context, selected: checkIn.minute);
    if (chosen != null) checkIn.minute = chosen;
  }

  List<_Group> _notesGroups() {
    final prefs = widget.layoutPrefs;
    final touch = !AppPlatform.hasPointer;
    final scale = prefs.editorTextScale;
    final percent = '${(scale * 100).round()}%';
    final namer = widget.namer;
    final device = AppPlatform.isWindows ? 'PC' : thisDeviceWord;
    final tags = (widget.tags, widget.listedTags);
    final typing = [
      if (!touch)
        'Format as you type turns # into a heading, - into a list and [] '
            'into a checkbox.',
      if (namer != null) 'Names are made on this $device from what you write.',
    ];
    final resetPaper = _resetTo(
      prefs.paperStyle,
      PaperStyle.plain,
      (style) => prefs.paperStyle = style,
    );
    final resetFont = _resetTo(
      prefs.writingFont,
      WritingFont.clean,
      (font) => prefs.writingFont = font,
    );
    final resetWidth = _resetTo(
      prefs.pageWidth,
      PageWidth.standard,
      (width) => prefs.pageWidth = width,
    );
    final checkIn = prefs.checkIn;
    final reminders = ReminderScope.maybeOf(context);
    final askNotice = checkIn.isOn
        ? reminders?.notice(
            leave: () {},
            keepRunning: () {
              _showSection(SettingsSection.general);
              WidgetsBinding.instance.addPostFrameCallback(
                (_) => unawaited(
                  _reveal(const ValueKey<String>('keep-running-toggle')),
                ),
              );
            },
            question: true,
          )
        : null;
    return [
      _Group(
        'Each day',
        [
          _toggle(
            'check-in-setting',
            'Ask “How was your day?”',
            'A question once a day, at a time you choose',
            value: checkIn.isOn,
            onChanged: (on) {
              checkIn.isOn = on;
              if (on) reminders?.askPermission();
            },
            byDefault: false,
            keywords: const [
              'how was your day',
              'daily question',
              'notification',
              'evening',
              'journal',
              'diary',
              'my day',
            ],
          ),
          if (checkIn.isOn)
            _picker(
              'check-in-time-setting',
              'Ask at',
              value: checkInClock(checkIn.minute),
              reset: _resetTo(
                checkIn.minute,
                CheckInPrefs.defaultMinute,
                (minute) => checkIn.minute = minute,
              ),
              buttonKey: const ValueKey('check-in-time-button'),
              keywords: const ['how was your day', 'evening', 'notification'],
              onPressed: () => unawaited(_chooseCheckInTime()),
            ),
        ],
        note: 'It stays quiet on days you’ve already written.',
        after: [if (askNotice != null) SettingsNotice(askNotice)],
      ),
      _Group(
        null,
        [
          _Setting(
            'paper-setting',
            'Paper',
            about: 'The background behind your writing',
            keywords: ['ruled', 'lined', 'notepad', 'plain', 'texture'],
            value: prefs.paperStyle.label,
            reset: resetPaper,
            row: _PictureRow(
              title: 'Paper',
              onReset: resetPaper,
              choices: _PictureChoices<PaperStyle>(
                options: PaperStyle.values,
                selected: prefs.paperStyle,
                onSelected: (paper) => prefs.paperStyle = paper,
                labelFor: (paper) => paper.label,
                keyFor: (paper) => ValueKey('paper-style-${paper.name}'),
                size: touch ? const Size(96, 56) : const Size(64, 42),
                picture: (paper) => _PaperPicture(paper),
              ),
            ),
          ),
          _Setting(
            'writing-font-setting',
            'Writing font',
            about: prefs.writingFont.description,
            keywords: [
              'font',
              'typeface',
              'handwritten',
              'hand',
              'mono',
              'monospace',
              'clean',
              'pixel',
              'retro',
            ],
            value: prefs.writingFont.label,
            reset: resetFont,
            row: _PictureRow(
              title: 'Writing font',
              onReset: resetFont,
              choices: _PictureChoices<WritingFont>(
                options: WritingFont.values,
                selected: prefs.writingFont,
                onSelected: (font) => prefs.writingFont = font,
                labelFor: (font) => switch (font) {
                  WritingFont.handwritten when touch => 'Hand',
                  _ => font.label,
                },
                keyFor: (font) => ValueKey('writing-font-${font.name}'),
                size: const Size(64, 42),
                gap: touch ? 6 : 10,
                tooltipFor: (font) => font.description,
                picture: (font) => _FontPicture(font),
              ),
            ),
          ),
          _Setting(
            'note-text-size-setting',
            'Text size',
            about: 'How big the writing in notes is',
            keywords: [
              'note text size',
              'bigger text',
              'larger',
              'smaller',
              'font size',
            ],
            value: percent,
            reset: scale != LayoutPrefs.defaultEditorTextScale
                ? prefs.resetEditorTextSize
                : null,
            control: SettingsStepper(
              label: percent,
              onDecrease: scale > LayoutPrefs.minEditorTextScale
                  ? prefs.decreaseEditorTextSize
                  : null,
              onIncrease: scale < LayoutPrefs.maxEditorTextScale
                  ? prefs.increaseEditorTextSize
                  : null,
            ),
          ),
          if (EditorMetrics.page)
            _Setting(
              'page-width-setting',
              'Page width',
              about: 'How wide notes are in the window',
              keywords: ['wider', 'narrow', 'margins', 'column', 'full width'],
              value: prefs.pageWidth.label,
              reset: resetWidth,
              row: _PictureRow(
                title: 'Page width',
                onReset: resetWidth,
                choices: _PictureChoices<PageWidth>(
                  options: PageWidth.values,
                  selected: prefs.pageWidth,
                  onSelected: (width) => prefs.pageWidth = width,
                  labelFor: (width) => width.label,
                  keyFor: (width) => ValueKey('page-width-${width.name}'),
                  size: const Size(64, 42),
                  picture: (width) => _PageWidthPicture(width),
                ),
              ),
            ),
        ],
        lead: _NotesPreview(prefs: prefs),
        note: touch
            ? 'The preview shows your choices. This text size is for notes.'
            : 'The preview above shows your choices. This text size is for '
                  'notes; menus and lists have their own in Appearance.',
      ),
      _Group('Typing', [
        _toggle(
          'markdown-toggle',
          'Format as you type',
          '# for a heading, - for a list, [] for a checkbox',
          value: prefs.markdownEnabled,
          onChanged: (value) => prefs.markdownEnabled = value,
          byDefault: true,
          keywords: [
            'markdown',
            'md',
            'syntax',
            'headings',
            'bold',
            'lists',
            'checkbox',
          ],
        ),
        if (LayoutPrefs.supportsSpellCheck)
          _toggle(
            'spell-check-toggle',
            'Check spelling',
            'Underline words that may be misspelled',
            value: prefs.spellCheckEnabled,
            onChanged: (value) => prefs.spellCheckEnabled = value,
            byDefault: true,
            keywords: ['spellcheck', 'spell check', 'typos', 'dictionary'],
          ),
        _toggle(
          'daily-separators-toggle',
          'A date line each day',
          'Adds a dated line when a new day begins',
          value: prefs.dailySeparatorsEnabled,
          onChanged: (value) => prefs.dailySeparatorsEnabled = value,
          byDefault: false,
          keywords: [
            'daily separators',
            'date',
            'day',
            'dated line',
            'divider',
          ],
        ),
        if (namer != null)
          _toggle(
            'auto-titles-toggle',
            'Name new notes automatically',
            'Replaces “New Note” with a title, made on this $device',
            subtitle: namer.available
                ? null
                : namer.unavailableReason ??
                      'Looking for a model on this $device',
            value: namer.isOn,
            onChanged: namer.available
                ? (value) => prefs.autoTitlesEnabled = value
                : null,
            byDefault: namer.available ? LayoutPrefs.autoTitlesByDefault : null,
            keywords: [
              'title',
              'name',
              'rename',
              'apple intelligence',
              'on-device',
              'ai',
            ],
          ),
      ], note: typing.isEmpty ? null : typing.join(' ')),
      if (tags case (final store?, final listed?))
        _Group(
          'Tags',
          [
            _Setting(
              'tags-setting',
              'Your tags',
              keywords: ['tag', 'label', 'colour', 'color', 'order'],
              row: TagSettings(
                store: store,
                listed: listed,
                creating: _creatingTag,
                onCreatingChanged: (on) => _update(() => _creatingTag = on),
              ),
            ),
          ],
          action: touch
              ? SettingsLabelAction(
                  key: const ValueKey('settings-new-tag'),
                  label: 'New tag',
                  onPressed: () => _update(() => _creatingTag = true),
                )
              : SettingsRowButton(
                  key: const ValueKey('settings-new-tag'),
                  label: 'New tag',
                  onPressed: () => _update(() => _creatingTag = true),
                ),
          note: touch
              ? 'A note takes its first tag’s colour. Touch and hold to '
                    'reorder.'
              : 'A note takes its first tag’s colour. Drag to reorder. '
                    'Only you see your tags.',
        ),
      _Group(
        'Deleting',
        [
          _toggle(
            'ask-before-deleting-toggle',
            'Ask before deleting a note',
            'Deleted notes wait in Recently deleted for 30 days',
            value: prefs.askBeforeDeleting,
            onChanged: (value) => prefs.askBeforeDeleting = value,
            byDefault: !AppPlatform.isDesktop,
            keywords: [
              'ask before deleting notes',
              'delete',
              'confirm',
              'confirmation',
              'warning',
              'don’t ask again',
              'remove',
            ],
          ),
        ],
        note: AppPlatform.isDesktop
            ? 'Deleted notes wait in Recently deleted for 30 days. A note '
                  'shared with others always asks.'
            : touch
            ? 'Deleted notes wait in Recently deleted for 30 days.'
            : 'Deleted notes wait in Recently deleted for 30 days. Deleting '
                  'several at once always asks.',
      ),
    ];
  }
}

/// A note as it would look with what is chosen: the theme, the paper, the
/// writing font, the text size and the number format, changing as each is
/// chosen.
class _NotesPreview extends StatelessWidget {
  const _NotesPreview({required this.prefs});

  final LayoutPrefs prefs;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final font = prefs.writingFont;
    final scale = prefs.editorTextScale;
    final body = TextStyle(
      fontFamily: font.fontFamily,
      fontFamilyFallback: font.fontFamilyFallback,
      fontVariations: font.fontVariations,
      fontSize: 14 * scale,
      height: 21 / 14,
      color: palette.textPrimary,
    );
    final heading = font == WritingFont.mixed ? WritingFont.handwritten : font;
    return Container(
      key: const ValueKey('appearance-preview'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: palette.cardBackground,
        borderRadius: BorderRadius.circular(AppRadii.group),
        boxShadow: [BoxShadow(color: palette.paneEdge, spreadRadius: 0.5)],
      ),
      child: NotebookPaper(
        style: prefs.paperStyle,
        lineHeight: body.fontSize! * body.height!,
        topInset: 18 + 32 * scale,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 18, 24, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Expanded(
                    child: Text(
                      'Trip budget',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ladder(
                        body.copyWith(
                          fontFamily: heading.fontFamily,
                          fontFamilyFallback: heading.fontFamilyFallback,
                          fontVariations: heading.fontVariations,
                          fontSize: 20 * scale,
                          height: 26 / 20,
                        ),
                        AppWeight.semibold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'Preview',
                    style: TextRole.meta.inColor(
                      palette.textTertiary,
                      touch: false,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Flights are booked. The hotel is still open.',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: body,
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Flexible(
                    child: Text(
                      'saved = 12345678',
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: body,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7),
                      decoration: BoxDecoration(
                        color: palette.resultPillBackground,
                        borderRadius: BorderRadius.circular(AppRadii.pill),
                      ),
                      child: Text(
                        ResultFormatter.sample(prefs.digitGrouping),
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: TextRole.secondary.inColor(
                          palette.resultPillText,
                          line: 18,
                          tabular: true,
                          touch: false,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A paper as a scrap of it under three lines of writing.
class _PaperPicture extends StatelessWidget {
  const _PaperPicture(this.paper);

  final PaperStyle paper;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final line = palette.textPrimary.withValues(alpha: 0.32);
    final touch = !AppPlatform.hasPointer;
    final rows = touch ? 14.0 : 11.0;
    return ColoredBox(
      color: palette.cardBackground,
      child: NotebookPaper(
        style: paper,
        lineHeight: rows,
        topInset: touch ? 7 : 4,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: touch ? 12 : 8,
            vertical: touch ? 12 : 8.5,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final width in const [0.7, 0.88, 0.52]) ...[
                if (width != 0.7) SizedBox(height: rows - 3),
                FractionallySizedBox(
                  widthFactor: width,
                  child: Container(
                    height: 3,
                    decoration: BoxDecoration(
                      color: line,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A writing font as "Aa" written in it. Mixed is shown in the hand its
/// titles are written in.
class _FontPicture extends StatelessWidget {
  const _FontPicture(this.font);

  final WritingFont font;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final shown = font == WritingFont.mixed ? WritingFont.handwritten : font;
    return ColoredBox(
      color: palette.controlBackground,
      child: Center(
        child: Text(
          'Aa',
          style: TextStyle(
            fontFamily: shown.fontFamily,
            fontFamilyFallback: shown.fontFamilyFallback,
            fontVariations: shown.fontVariations,
            fontSize: 20,
            height: 24 / 20,
            fontWeight: AppWeight.font(AppWeight.medium),
            color: palette.textPrimary,
          ),
        ),
      ),
    );
  }
}

/// A page width as a page in a window: narrow in the middle, or wide.
class _PageWidthPicture extends StatelessWidget {
  const _PageWidthPicture(this.width);

  final PageWidth width;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final line = palette.textPrimary.withValues(alpha: 0.28);
    return ColoredBox(
      color: palette.sidebarBackground,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: width == PageWidth.standard ? 20 : 6,
          vertical: 6,
        ),
        child: Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: palette.controlBackground,
            borderRadius: BorderRadius.circular(3),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final part in const [0.8, 0.6, 0.7]) ...[
                if (part != 0.8) const SizedBox(height: 4),
                FractionallySizedBox(
                  widthFactor: part,
                  child: Container(
                    height: 3,
                    decoration: BoxDecoration(
                      color: line,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
