part of '../settings_dialog.dart';

extension _NotesSection on _SettingsDialogState {
  List<_Group> _notesGroups() {
    final prefs = widget.layoutPrefs;
    final rates = widget.rates;
    final hiddenKeys = _keys(ShortcutAction.toggleHiddenFolder);
    final zone =
        '${AppTimeZones.displayName(prefs.timeZoneId)} · '
        '${AppTimeZones.offsetLabel(prefs.timeZoneId)}';
    return [
      _Group('Opening', [
        _Setting(
          'default-note-setting',
          'Note opened at launch',
          subtitle: 'Which note is open when Kapy Notes starts',
          keywords: ['default note', 'startup', 'start'],
          value: _defaultNoteLabel,
          changed: prefs.defaultNoteId != null,
          control: SettingsMenuButton(
            label: _defaultNoteLabel,
            onPressed: _chooseDefaultNote,
          ),
          onTap: _chooseDefaultNote,
        ),
        _toggle(
          'ready-to-type-on-open-toggle',
          'Ready to type on open',
          'Put the cursor back where you left it',
          value: prefs.readyToTypeOnOpen,
          onChanged: (value) => prefs.readyToTypeOnOpen = value,
          byDefault: true,
          keywords: ['cursor', 'caret', 'focus', 'keyboard', 'resume'],
        ),
      ]),
      _Group(
        'Typing and calculations',
        [
          _toggle(
            'markdown-toggle',
            'Markdown',
            '# for a heading, - for a list, [] for a checkbox',
            value: prefs.markdownEnabled,
            onChanged: (value) => prefs.markdownEnabled = value,
            byDefault: true,
            keywords: ['md', 'syntax', 'headings', 'bold', 'lists', 'checkbox'],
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
            'Daily separators',
            'Add a dated line when a new day begins',
            value: prefs.dailySeparatorsEnabled,
            onChanged: (value) => prefs.dailySeparatorsEnabled = value,
            byDefault: true,
            keywords: ['date', 'day', 'dated line', 'divider'],
          ),
          if (widget.namer case final namer?)
            _toggle(
              'auto-titles-toggle',
              'Name new notes automatically',
              namer.available
                  ? 'Replaces “New Note” with a title, made on this device'
                  : namer.unavailableReason ??
                        'Looking for a model on this device',
              value: namer.isOn,
              onChanged: namer.available
                  ? (value) => prefs.autoTitlesEnabled = value
                  : null,
              byDefault: namer.available
                  ? LayoutPrefs.autoTitlesByDefault
                  : null,
              keywords: [
                'title',
                'name',
                'rename',
                'apple intelligence',
                'gemini',
                'on-device',
                'ai',
              ],
            ),
          _Setting(
            'time-zone-setting',
            'Time zone for dates',
            subtitle: 'Used by separators and “Edited” times',
            keywords: ['timezone', 'clock', 'utc', 'gmt', 'offset'],
            value: AppTimeZones.displayName(prefs.timeZoneId),
            changed: prefs.timeZoneId != null,
            wide: true,
            control: SettingsMenuButton(
              label: zone,
              onPressed: _chooseTimeZone,
            ),
            onTap: _chooseTimeZone,
          ),
          _choice<NumberSystem>(
            'number-format-setting',
            'Number format',
            rates.refreshedDate.isEmpty
                ? 'Exchange rates refresh on their own'
                : 'Exchange rates updated ${rates.refreshedDate}',
            options: NumberSystem.values,
            selected: prefs.numberSystem,
            label: (system) => system.label,
            onSelected: (system) => prefs.numberSystem = system,
            byDefault: NumberSystem.auto,
            keyPrefix: 'number-system',
            keywords: [
              'digits',
              'grouping',
              'commas',
              'lakh',
              'exchange rates',
              'currency',
            ],
          ),
        ],
        after: [
          _LinkNote(
            linkKey: const ValueKey('rate-attribution'),
            label: rates.attributionLabel,
            onTap: _openRates,
          ),
        ],
      ),
      _Group('Backup', [
        _Setting(
          'export-notes',
          'Export all notes',
          subtitle: 'One Markdown .zip. It isn’t encrypted once saved',
          keywords: ['backup', 'download', 'save', 'zip', 'markdown'],
          control: SettingsRowButton(
            key: const ValueKey('export-notes-button'),
            label: 'Export…',
            onPressed: () => unawaited(_exportNotes()),
          ),
        ),
        if (widget.onImportNotes case final importNotes?)
          _Setting(
            'import-notes',
            'Import notes',
            subtitle: AppPlatform.isMacOS || AppPlatform.isIOS
                ? 'From Evernote, Apple Notes, Google Keep and more'
                : 'From Evernote, Google Keep and more',
            keywords: [
              'restore',
              'zip',
              'markdown',
              'evernote',
              'google keep',
              'todoist',
              'ticktick',
              'apple notes',
              'obsidian',
              'bear',
              'notion',
            ],
            control: SettingsRowButton(
              key: const ValueKey('import-notes-button'),
              label: 'Import…',
              onPressed: importNotes,
            ),
          ),
      ]),
      if (AppPlatform.isDesktop || _usesPin)
        _Group('Hidden Notes', [
          if (AppPlatform.isDesktop)
            _toggle(
              'hidden-notes-sidebar-toggle',
              'Show Hidden in the notes filter',
              hiddenKeys.isEmpty
                  ? 'Hidden stays out of the notes filter while this is off'
                  : '$hiddenKeys opens Hidden either way',
              value: widget.layoutPrefs.hiddenFolderVisible,
              onChanged: (value) =>
                  widget.layoutPrefs.hiddenFolderVisible = value,
              byDefault: true,
              keywords: ['hidden', 'private', 'protected', 'folder', 'filter'],
            ),
          if (_usesPin)
            _Setting(
              'change-pin',
              'Change PIN',
              subtitle: 'The PIN that unlocks Hidden Notes on this computer',
              keywords: ['hidden', 'private', 'lock', 'password', 'passcode'],
              control: SettingsRowButton(
                key: const ValueKey('change-pin-button'),
                label: 'Change PIN…',
                onPressed: () => unawaited(_changePin()),
              ),
            ),
        ]),
      if ((widget.tags, widget.listedTags) case (final store?, final listed?))
        _Group('Tags', [
          _Setting(
            'tags-setting',
            'Your tags',
            keywords: ['tag', 'label', 'colour', 'color', 'order'],
            row: TagSettings(store: store, listed: listed),
          ),
        ]),
      _Group('Deleting', [
        _toggle(
          'ask-before-deleting-toggle',
          'Ask before deleting notes',
          'Deleted notes stay in Recently deleted for 30 days. Deleting several '
              'at once always asks.',
          value: prefs.askBeforeDeleting,
          onChanged: (value) => prefs.askBeforeDeleting = value,
          byDefault: true,
          keywords: [
            'delete',
            'confirm',
            'confirmation',
            'warning',
            'don’t ask again',
            'remove',
          ],
        ),
      ]),
    ];
  }
}

/// A note as it would look with what is chosen: the theme, the paper, the
/// writing font, the note text size and the number format, changing as each
/// is chosen. A phone's Appearance page draws none, as the board does.
class _AppearancePreview extends StatelessWidget {
  const _AppearancePreview({required this.prefs});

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
      height: 18 / 14,
      color: palette.textPrimary,
    );
    final heading = font == WritingFont.mixed ? WritingFont.handwritten : font;
    final caption = chromeStyle(
      size: 12,
      line: 14,
      weight: AppWeight.regular,
      color: palette.textTertiary,
    );
    return Container(
      key: const ValueKey('appearance-preview'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: palette.cardBackground,
        borderRadius: BorderRadius.circular(AppRadii.group),
      ),
      child: NotebookPaper(
        style: prefs.paperStyle,
        lineHeight: body.fontSize! * body.height!,
        topInset: 18,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
          child: LayoutBuilder(
            builder: (context, box) => Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Trip budget',
                        style: ladder(
                          body.copyWith(
                            fontFamily: heading.fontFamily,
                            fontFamilyFallback: heading.fontFamilyFallback,
                            fontVariations: heading.fontVariations,
                            fontSize: 20 * scale,
                            height: 24 / 20,
                          ),
                          AppWeight.semibold,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Flights are booked. The hotel is still open.',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: body,
                      ),
                      const SizedBox(height: 4),
                      LayoutBuilder(
                        builder: (context, line) => Row(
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
                            const SizedBox(width: 10),
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: math.max(0, line.maxWidth - 10),
                              ),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: palette.tonalBackground,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  ResultFormatter.sample(prefs.digitGrouping),
                                  maxLines: 1,
                                  softWrap: false,
                                  overflow: TextOverflow.ellipsis,
                                  style: chromeStyle(
                                    size: 12,
                                    line: 16,
                                    weight: AppWeight.regular,
                                    color: palette.tonalForeground,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (box.maxWidth >= 360) ...[
                  const SizedBox(width: 24),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text('Preview', style: caption),
                      const SizedBox(height: 2),
                      Text(
                        'Changes as you choose',
                        style: chromeStyle(
                          size: 11.5,
                          line: 13,
                          weight: AppWeight.regular,
                          color: palette.textDescription,
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
