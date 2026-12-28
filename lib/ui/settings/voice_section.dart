part of '../settings_dialog.dart';

extension _VoiceSection on _SettingsDialogState {
  /// Asks the server what this account agreed to.
  ///
  /// Consent lives on the server rather than in a local flag so that a second
  /// device shows the same answer, and so withdrawing it actually stops jobs
  /// rather than merely hiding a choice.
  void _loadSpeechState() {
    final speech = widget.account?.speech;
    if (speech == null) return;
    speech
        .consent()
        .then((value) {
          if (mounted) _update(() => _speechConsent = value);
        })
        .catchError((Object _) {});
  }

  Future<bool> _setTranscription(bool on) async {
    final speech = widget.account?.speech;
    if (speech == null || _speechBusy) return false;

    _update(() {
      _speechBusy = true;
      _speechError = null;
    });
    final status = await setCloudTranscription(
      context,
      speech: speech,
      prefs: widget.voicePrefs,
      on: on,
      onError: (message) => _update(() => _speechError = message),
    );
    if (mounted) {
      _update(() {
        _speechBusy = false;
        if (status != null) _speechConsent = status;
      });
    }
    return status != null && status.isAccepted == on;
  }

  Future<void> _selectCloudTranscription(VoicePrefs prefs) async {
    if (_speechBusy || widget.account?.speech == null) return;
    if (!(_speechConsent?.isAccepted ?? false) &&
        !await _setTranscription(true)) {
      return;
    }
    if (!mounted) return;
    prefs.transcriptEngine = TranscriptEngine.cloud;
    widget.onTranscriptionReady?.call();
  }

  /// Online chosen without Pro, for speech to text or for summaries: the page
  /// that sells Pro, with them first, and back here. If the account has Pro
  /// once it closes, [choose] makes Online the choice, unless [unchanged]
  /// says another was made meanwhile.
  Future<void> _onlineWithPro({
    required bool Function() allowed,
    required bool Function() unchanged,
    required VoidCallback choose,
  }) async {
    final billing = widget.account?.billing;
    final access = widget.cloudAccess;
    if (billing == null || access == null) return;
    await afterProPage(
      () => showProSheet(context, billing: billing, focus: ProFocus.voice),
      plan: access,
      hasPro: allowed,
      still: () => mounted && unchanged(),
      then: choose,
    );
  }

  static String _languageName(String? code) =>
      speechLanguages[code] ?? 'Detect automatically';

  Future<void> _pickSpeechLanguage(VoicePrefs prefs) async {
    final chosen = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Language you speak'),
        children: [
          for (final code in [null, ...speechLanguages.keys])
            SimpleDialogOption(
              key: ValueKey('voice-language-${code ?? 'auto'}'),
              onPressed: () => Navigator.of(context).pop(code ?? ''),
              child: Text(_languageName(code)),
            ),
        ],
      ),
    );
    if (chosen == null || !mounted) return;
    prefs.language = chosen.isEmpty ? null : chosen;
  }

  /// Asks the device whether it can translate live, each time Settings
  /// opens: nothing about live translation is asked anywhere else until it's
  /// turned on.
  void _loadLiveTranslation() {
    final live = widget.liveTranslation;
    if (live == null) return;
    unawaited(() async {
      try {
        if (!await live.engine.isAvailable()) return;
        final languages = await live.languages();
        if (!mounted || languages.targets.isEmpty) return;
        _update(() => _liveLanguages = languages);
        await _loadLivePair(live);
      } catch (error) {
        debugPrint('KapyNotes: live translation unavailable: $error');
      }
    }());
  }

  Future<void> _loadLivePair(LiveTranslationLauncher live) async {
    final to = live.prefs.liveTranslateTo;
    if (to == null) return;
    final pair = await live.engine.pairStatus(live.from, to);
    if (mounted) _update(() => _livePair = pair);
  }

  Future<void> _setLive(LiveTranslationLauncher live, bool on) async {
    if (!on) {
      live.prefs.liveTranslation = false;
      return;
    }
    final to = live.prefs.liveTranslateTo ?? await _pickLiveTarget(live);
    if (to == null || !mounted) return;
    if (await _prepareLive(live, to)) {
      live.prefs.liveTranslateTo = to;
      live.prefs.liveTranslation = true;
    }
  }

  /// Gets the pair ready: Speech Recognition on the iPhone and the Mac, which
  /// show the system's own prompt and download, and on Android the languages'
  /// one-time download, after saying its size.
  Future<bool> _prepareLive(LiveTranslationLauncher live, String to) async {
    final from = live.from;
    _update(() {
      _liveBusy = true;
      _liveDenied = false;
      _liveNote = null;
    });
    try {
      final pair = await live.engine.pairStatus(from, to);
      if (!mounted) return false;
      if (pair.status == LivePairStatus.unsupported) {
        _update(
          () => _liveNote =
              '${_liveName(from)} to ${_liveName(to)} isn’t on this '
              '$thisDeviceWord. Translate to after recording still works.',
        );
        return false;
      }
      var wifiOnly = true;
      if (pair.status == LivePairStatus.downloadable && AppPlatform.isAndroid) {
        final asked = await _confirmLiveDownload(from, to, pair.bytes);
        if (asked == null || !mounted) return false;
        wifiOnly = asked;
      }
      final result = await live.engine.prepare(from, to, wifiOnly: wifiOnly);
      final now = await live.engine.pairStatus(from, to);
      if (!mounted) return false;
      _update(() {
        _livePair = now;
        _liveDenied = result == LivePrepareResult.denied;
      });
      return result == LivePrepareResult.ready &&
          now.status == LivePairStatus.installed;
    } catch (error) {
      debugPrint('KapyNotes: live translation could not get ready: $error');
      return false;
    } finally {
      if (mounted) _update(() => _liveBusy = false);
    }
  }

  String _liveName(String code) =>
      _liveLanguages?.nameOf(code) ?? speechLanguages[code] ?? code;

  /// Android's one-time download, said before it starts. Null for Not now,
  /// else whether to wait for Wi-Fi.
  Future<bool?> _confirmLiveDownload(String from, String to, int? bytes) {
    var wifiOnly = true;
    final size = bytes == null ? '' : ' of about ${fileSize(bytes)}';
    return showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('Download ${_liveName(from)} and ${_liveName(to)}?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Live translation needs them on this $thisPhoneWord. It’s a '
                'one-time download$size. After that it translates with no '
                'internet, and nothing you say leaves your $thisPhoneWord.',
              ),
              const SizedBox(height: 12),
              InkWell(
                key: const ValueKey('voice-live-wifi-only'),
                onTap: () => setDialogState(() => wifiOnly = !wifiOnly),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      const Expanded(child: Text('Download on Wi-Fi only')),
                      SettingsSwitch(value: wifiOnly),
                    ],
                  ),
                ),
              ),
            ],
          ),
          actions: [
            QuietTextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Not now'),
            ),
            FilledButton(
              key: const ValueKey('voice-live-download'),
              onPressed: () => Navigator.of(context).pop(wifiOnly),
              child: const Text('Download'),
            ),
          ],
        ),
      ),
    );
  }

  /// The languages this device translates into, the person's own first.
  Future<String?> _pickLiveTarget(LiveTranslationLauncher live) async {
    final languages = _liveLanguages;
    if (languages == null) return null;
    final from = live.from;
    final own = {
      for (final locale in PlatformDispatcher.instance.locales)
        locale.languageCode.toLowerCase(),
    };
    final codes = languages.targets.where((code) => code != from).toList();
    final statuses = await Future.wait([
      for (final code in codes)
        live.engine
            .pairStatus(from, code)
            .then<LivePairStatus?>((pair) => pair.status, onError: (_) => null),
    ]);
    if (!mounted) return null;
    final downloaded = {
      for (final (index, code) in codes.indexed)
        if (statuses[index] == LivePairStatus.installed) code,
    };
    int first(Set<String> set, String a, String b) =>
        (set.contains(b) ? 1 : 0) - (set.contains(a) ? 1 : 0);
    codes.sort((a, b) {
      final ready = first(downloaded, a, b);
      if (ready != 0) return ready;
      final mine = first(own, a, b);
      return mine != 0 ? mine : _liveName(a).compareTo(_liveName(b));
    });
    final current = live.prefs.liveTranslateTo;
    return showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Translate to'),
        children: [
          for (final code in codes)
            SimpleDialogOption(
              key: ValueKey('voice-live-to-$code'),
              onPressed: () => Navigator.of(context).pop(code),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_liveName(code)),
                        if ([
                              if (languages.names[code]?.own case final name?
                                  when name != _liveName(code))
                                name,
                              if (downloaded.contains(code)) 'Downloaded',
                            ]
                            case final line when line.isNotEmpty)
                          Text(
                            line.join(' · '),
                            style: TextStyle(
                              fontSize: AppTypeScale.small,
                              color: context.palette.textSecondary,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (code == current)
                    KapyIcon(
                      KapyIcons.checkRounded,
                      size: 16,
                      color: context.palette.accent,
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _changeLiveTarget(LiveTranslationLauncher live) async {
    final to = await _pickLiveTarget(live);
    if (to == null || !mounted || to == live.prefs.liveTranslateTo) return;
    if (await _prepareLive(live, to)) live.prefs.liveTranslateTo = to;
  }

  /// Deletes the pair's languages this app downloaded, which turns live
  /// translation off until they're downloaded again.
  Future<void> _removeLiveLanguages(LiveTranslationLauncher live) async {
    final to = live.prefs.liveTranslateTo;
    if (to == null) return;
    live.prefs.liveTranslation = false;
    for (final language in {live.from, to}) {
      await live.engine.remove(language);
    }
    await _loadLivePair(live);
  }

  /// Settings › Voice notes › Live translation, shown only where this device
  /// can hear and translate on its own.
  /// A row that opens a choice. Android says the choice under the title
  /// rather than beside it, as its own Settings do.
  _Setting _choiceRow(
    String id,
    String title, {
    required String value,
    required VoidCallback onPressed,
    String? about,
    VoidCallback? reset,
    Key? buttonKey,
    List<String> keywords = const [],
  }) => AppPlatform.isAndroid
      ? _Setting(
          id,
          title,
          subtitle: value,
          about: about,
          keywords: keywords,
          value: value,
          reset: reset,
          onTap: onPressed,
        )
      : _picker(
          id,
          title,
          value: value,
          about: about,
          reset: reset,
          buttonKey: buttonKey,
          keywords: keywords,
          onPressed: onPressed,
        );

  List<_Group> _liveGroups(VoicePrefs prefs) {
    final live = widget.liveTranslation;
    if (live == null || _liveLanguages == null) return const [];
    final on = prefs.liveTranslation;
    final to = prefs.liveTranslateTo;
    final denied = _liveDenied && !on && !AppPlatform.isAndroid;
    final pair = _livePair;
    final keywords = ['translate', 'translation', 'live text', 'language'];
    void changeTarget() {
      if (!_liveBusy) unawaited(_changeLiveTarget(live));
    }

    return [
      _Group(
        'Live translation',
        [
          _toggle(
            'voice-live-toggle',
            'Live translation',
            'See what’s said, and its translation, while you record.',
            subtitle: denied
                ? 'The microphone is off for Kapy Notes, so live '
                      'translation can’t start.'
                : null,
            value: on,
            onChanged: _liveBusy
                ? null
                : (value) => unawaited(_setLive(live, value)),
            byDefault: false,
            keywords: keywords,
          ),
          if (denied)
            _Setting(
              'voice-live-allow',
              AppPlatform.isIOS
                  ? 'Allow in $thisDeviceWord Settings'
                  : 'Open System Settings',
              keywords: keywords,
              onTap: () => unawaited(live.engine.openSettings()),
              control: KapyIcon(
                KapyIcons.chevronRightRounded,
                size: 14,
                color: context.palette.textTertiary,
              ),
            ),
          if (on) ...[
            _choiceRow(
              'voice-live-to',
              'Translate to',
              value: to == null ? 'Choose' : _liveName(to),
              onPressed: changeTarget,
              buttonKey: const ValueKey('voice-live-to-menu'),
              keywords: keywords,
            ),
            if (AppPlatform.isMobile)
              _toggle(
                'voice-live-lock-screen',
                AppPlatform.isAndroid
                    ? 'Show on the lock screen'
                    : 'Show on the Lock Screen',
                AppPlatform.isAndroid
                    ? 'See what’s said, and its translation, on the lock screen.'
                    : 'See what’s said, and its translation, on the Lock Screen.',
                value: prefs.liveOnLockScreen,
                onChanged: (value) => prefs.liveOnLockScreen = value,
                byDefault: false,
                keywords: [...keywords, 'lock screen', 'privacy'],
              ),
          ],
        ],
        note:
            _liveNote ??
            (on
                ? 'Translated on $kapyThisDevice. It’s free, and nothing you '
                      'say leaves it.'
                : AppPlatform.isMobile
                ? 'See what’s said in another language as it’s spoken, and on '
                      'the ${AppPlatform.isAndroid ? 'lock screen' : 'Lock Screen'} if you like.'
                : 'Shows what’s said in another language as it’s spoken.'),
      ),
      if (on &&
          AppPlatform.isAndroid &&
          to != null &&
          pair?.status == LivePairStatus.installed)
        _Group(onThisDevice, [
          _Setting(
            'voice-live-downloaded',
            '${_liveName(live.from)} and ${_liveName(to)}',
            subtitle: pair?.bytes == null ? null : fileSize(pair!.bytes!),
            keywords: [...keywords, 'download', 'storage', 'remove'],
            control: SettingsRowButton(
              key: const ValueKey('voice-live-remove'),
              label: 'Remove',
              onPressed: () => unawaited(_removeLiveLanguages(live)),
            ),
          ),
        ]),
    ];
  }

  Future<void> _editSummaryInstruction(VoicePrefs prefs) async {
    final asked = await showInstructionSheet(
      context,
      title: 'Summary instructions',
      help:
          'These instructions apply to every recording. Summaries only use '
          'the transcript.',
      hint: defaultSummaryInstruction,
      initial: prefs.effectiveSummaryInstruction,
      confirmLabel: 'Save',
      resetLabel: 'Restore default',
      resetTo: defaultSummaryInstruction,
    );
    if (asked == null || !mounted) return;
    prefs.summaryInstruction = asked;
  }

  /// Asks the device summariser whether it could work here.
  ///
  /// Every time this opens rather than once at launch: Apple Intelligence can
  /// be switched on, and a model can be downloaded, while the app is running.
  void _loadDeviceSummaryState() {
    final summarizer = widget.deviceSummarizer;
    if (summarizer == null) return;
    unawaited(
      summarizer.readiness().then((state) {
        if (mounted) _update(() => _deviceSummaryState = state);
      }),
    );
  }

  /// Asks the device recogniser whether it could work here, for the same
  /// reason: a model can be downloaded, and a locale fetched, while the app
  /// is running.
  void _loadDeviceTranscriptState() {
    final transcriber = widget.deviceTranscriber;
    if (transcriber == null) return;
    unawaited(
      transcriber.readiness().then((state) {
        if (mounted) _update(() => _deviceTranscriptState = state);
      }),
    );
  }

  /// Why this model cannot be downloaded onto this device, or null.
  ///
  /// Only ever about memory today: a model that will be killed on load is one
  /// nobody should be invited to spend a download on.
  String? _downloadBlockedReason(DownloadableModel model) {
    if (model is! LocalSummaryModel) return null;
    final total = _deviceMemoryBytes;
    if (total == null || total >= model.minimumMemoryBytes) return null;
    return 'Needs ${fileSize(model.minimumMemoryBytes)} memory · '
        '${'${kapyThisDevice[0].toUpperCase()}${kapyThisDevice.substring(1)}'} has ${fileSize(total)}';
  }

  /// Whether a device engine can run now: the platform's own, or a model
  /// that has finished downloading.
  bool _deviceReady(DownloadableModel? model, {required bool builtIn}) =>
      builtIn ||
      (model != null &&
          widget.localModels?.stateOf(model).status == LocalModelStatus.ready);

  List<DownloadableModel> get _localModelCredits {
    final catalogue = widget.localModels?.catalogue;
    if (catalogue == null) return const [];
    return <DownloadableModel>[
      ?catalogue.whereType<LocalSpeechModel>().firstOrNull,
      ?catalogue.whereType<LocalSummaryModel>().firstOrNull,
    ];
  }

  /// Where the noise setting's download shows: nobody pressed a button on a
  /// recording to start it. Null while there is nothing to say.
  String? _removeNoiseState(NoiseRemovals noise, VoicePrefs prefs) {
    if (!prefs.removeNoise) return null;
    final model = noise.models.stateOf(noise.model);
    if (model.isBusy) return 'Downloading… ${(model.progress * 100).floor()}%';
    if (model.status == LocalModelStatus.failed) {
      return "Couldn't download noise removal. It tries again with your next recording";
    }
    return null;
  }

  /// Whether recordings are written down online: the plan's answer where
  /// there is one, and the device wherever the cloud cannot run yet, signed
  /// out or before consent.
  bool _transcribesOnline(VoicePrefs prefs) =>
      widget.account?.speech != null &&
      (_speechConsent?.isAccepted ?? false) &&
      (widget.cloudAccess?.transcription.engine ?? prefs.transcriptEngine) ==
          TranscriptEngine.cloud;

  List<_Group> _voiceGroups() {
    final prefs = widget.voicePrefs;
    if (prefs == null) return const [];
    final noise = NoiseRemovalScope.maybeOf(context);
    final signedIn = widget.account?.speech != null;
    final access = widget.cloudAccess;
    final store = widget.localModels;
    final speechModel = store?.catalogue
        .whereType<LocalSpeechModel>()
        .firstOrNull;
    final summaryModel = store?.catalogue
        .whereType<LocalSummaryModel>()
        .firstOrNull;
    final builtInSpeech = _deviceTranscriptState == TranscriberReadiness.ready;
    final builtInSummary = _deviceSummaryState == SummarizerReadiness.ready;
    final transcription = access?.transcription;
    final summaries = access?.summaries;
    // Online without Pro still reads as a choice where the page that sells
    // Pro can open: choosing it opens that page.
    final sellsPro = widget.account?.billing != null && access != null;
    final cloudTranscribes = _transcribesOnline(prefs);
    final cloudSummarises =
        signedIn &&
        (summaries?.engine ?? prefs.summaryEngine) == SummaryEngine.cloud;
    final device = kapyThisDevice;
    String engineLabel(Enum engine) =>
        engine.name == 'cloud' ? 'Online' : 'On $device';
    final language = _languageName(prefs.language);
    final noiseState = noise == null ? null : _removeNoiseState(noise, prefs);
    return [
      _Group(
        'Recording',
        [
          _choiceRow(
            'voice-language-row',
            'Language you speak',
            about: 'The language you speak in recordings and live translation',
            value: AppPlatform.isIOS && prefs.language == null
                ? 'Detect'
                : language,
            reset: _resetTo<String?>(
              prefs.language,
              null,
              (language) => prefs.language = language,
            ),
            onPressed: () => unawaited(_pickSpeechLanguage(prefs)),
            buttonKey: const ValueKey('voice-language-menu'),
            keywords: [
              'Language',
              'Spoken language',
              'speech',
              'transcription language',
              'detect',
            ],
          ),
          if (noise != null)
            _toggle(
              'voice-remove-noise-toggle',
              'Remove background noise',
              'From each new recording. Your original is kept',
              subtitle: noiseState,
              value: prefs.removeNoise,
              onChanged: (value) {
                prefs.removeNoise = value;
                if (value) unawaited(noise.prepare());
              },
              byDefault: false,
              keywords: [
                'Always remove noise from recordings',
                'noise',
                'background',
                'clean',
                'recording',
              ],
            ),
          _Setting(
            'transcribe-with',
            'Speech to text',
            about:
                transcription?.note ??
                'Online is quicker. On $device works offline',
            keywords: [
              'Turn speech into text',
              'Transcribe with',
              'transcribe',
              'transcript',
              'dictation',
              'cloud',
              'online',
              'offline',
              'local',
            ],
            value: cloudTranscribes ? 'Online' : 'On $device',
            wide: true,
            control: SettingsSegmented<TranscriptEngine>(
              options: TranscriptEngine.values,
              selected: cloudTranscribes
                  ? TranscriptEngine.cloud
                  : TranscriptEngine.device,
              labelFor: engineLabel,
              keyFor: (engine) => ValueKey('transcribe-with-${engine.name}'),
              enabledFor: (engine) => engine == TranscriptEngine.cloud
                  ? signedIn &&
                        !_speechBusy &&
                        ((transcription?.cloudSelectable ?? true) || sellsPro)
                  : _deviceReady(speechModel, builtIn: builtInSpeech),
              onSelected: (engine) {
                if (engine == TranscriptEngine.cloud &&
                    transcription?.cloudSelectable == false) {
                  final before = prefs.transcriptEngine;
                  unawaited(
                    _onlineWithPro(
                      allowed: () =>
                          access?.transcription.cloudSelectable ?? false,
                      unchanged: () => prefs.transcriptEngine == before,
                      choose: () => unawaited(_selectCloudTranscription(prefs)),
                    ),
                  );
                  return;
                }
                if (engine == TranscriptEngine.cloud) {
                  unawaited(_selectCloudTranscription(prefs));
                  return;
                }
                prefs.transcriptEngine = TranscriptEngine.device;
                widget.onTranscriptionReady?.call();
              },
            ),
          ),
          if (!builtInSpeech)
            _Setting(
              'offline-speech',
              'Offline speech',
              keywords: ['speech model', 'download', 'offline', 'local'],
              row: _OfflineModelRow(
                key: const ValueKey('local-transcription-line'),
                title: 'Offline speech',
                store: store,
                model: speechModel,
                unavailableNote: switch (_deviceTranscriptState) {
                  TranscriberReadiness.preparing =>
                    'Preparing language support',
                  TranscriberReadiness.needsSystemFeature =>
                    'Allow Speech Recognition in system settings',
                  _ => null,
                },
                onDownload: speechModel == null || store == null
                    ? null
                    : () => unawaited(
                        startModelDownload(
                          context,
                          store: store,
                          model: speechModel,
                          prefs: widget.voicePrefs,
                        ),
                      ),
              ),
            ),
        ],
        note:
            transcription?.note ??
            'Online is quicker and needs you signed in. On $device works '
                'offline, and nothing leaves it.',
        after: [
          if (_speechError case final error?)
            Padding(
              padding: EdgeInsets.fromLTRB(
                SettingsMetrics.inset,
                8,
                SettingsMetrics.inset,
                0,
              ),
              child: Text(
                error,
                style: TextStyle(
                  fontSize: AppTypeScale.small,
                  color: context.palette.dangerText,
                ),
              ),
            ),
        ],
      ),
      _Group(
        'Summaries',
        [
          _toggle(
            'voice-summary-toggle',
            'Make a summary',
            'A title and key points after each recording',
            subtitle: AppPlatform.isAndroid
                ? 'Adds a title and key points'
                : null,
            value: prefs.summarize,
            onChanged: (value) => prefs.summarize = value,
            keywords: ['summarise', 'summarize', 'recording', 'voice note'],
          ),
          if (deviceSummariesPossible)
            _Setting(
              'summarise-with',
              'Summaries made',
              about:
                  summaries?.note ??
                  'Online is quicker. On $device works offline',
              keywords: [
                'Summarise with',
                'summary',
                'apple intelligence',
                'online',
                'cloud',
                'offline',
                'local',
              ],
              value: cloudSummarises ? 'Online' : 'On $device',
              wide: true,
              control: SettingsSegmented<SummaryEngine>(
                options: SummaryEngine.values,
                selected: cloudSummarises
                    ? SummaryEngine.cloud
                    : SummaryEngine.device,
                labelFor: engineLabel,
                keyFor: (engine) => ValueKey('summarise-with-${engine.name}'),
                enabledFor: (engine) =>
                    prefs.summarize &&
                    (engine == SummaryEngine.cloud
                        ? signedIn &&
                              ((summaries?.cloudSelectable ?? true) || sellsPro)
                        : _deviceReady(summaryModel, builtIn: builtInSummary)),
                onSelected: (engine) {
                  if (engine == SummaryEngine.cloud &&
                      summaries?.cloudSelectable == false) {
                    final before = prefs.summaryEngine;
                    unawaited(
                      _onlineWithPro(
                        allowed: () =>
                            access?.summaries.cloudSelectable ?? false,
                        unchanged: () => prefs.summaryEngine == before,
                        choose: () => prefs.summaryEngine = SummaryEngine.cloud,
                      ),
                    );
                    return;
                  }
                  prefs.summaryEngine = engine;
                },
              ),
            )
          else
            _Setting(
              'summarise-with',
              'Summaries made',
              about:
                  summaries?.note ??
                  (signedIn
                      ? '$device has no model of its own for summaries'
                      : 'Made online once you sign in'),
              keywords: ['Summarise with', 'summary', 'online', 'cloud'],
              value: 'Online',
              control: const SettingsValue('Online', chevron: false),
            ),
          if (deviceSummariesPossible && !builtInSummary)
            _Setting(
              'offline-summaries',
              'Offline summaries',
              keywords: ['apple intelligence', 'download', 'offline', 'local'],
              row: _OfflineModelRow(
                key: const ValueKey('local-summary-line'),
                title:
                    summaryModel == null &&
                        (AppPlatform.isMacOS || AppPlatform.isIOS)
                    ? 'Apple Intelligence'
                    : 'Offline summaries',
                store: store,
                model: summaryModel,
                blockedReason: summaryModel == null
                    ? null
                    : _downloadBlockedReason(summaryModel),
                unavailableNote: switch (_deviceSummaryState) {
                  SummarizerReadiness.needsSystemFeature =>
                    'Turn on Apple Intelligence in System Settings',
                  SummarizerReadiness.preparing =>
                    'Apple Intelligence is still preparing',
                  _ => null,
                },
                onDownload: summaryModel == null || store == null
                    ? null
                    : () => unawaited(
                        startModelDownload(
                          context,
                          store: store,
                          model: summaryModel,
                          prefs: widget.voicePrefs,
                        ),
                      ),
              ),
            ),
          _Setting(
            'summary-instructions',
            'Summary instructions',
            subtitle: AppPlatform.isAndroid
                ? (prefs.summaryInstruction == null ? 'Default' : 'Your own')
                : null,
            about: 'What a summary should focus on',
            keywords: ['prompt', 'instructions', 'focus', 'summary style'],
            value: prefs.summaryInstruction == null ? 'Default' : 'Your own',
            reset: _resetTo<String?>(
              prefs.summaryInstruction,
              null,
              (instruction) => prefs.summaryInstruction = instruction,
            ),
            control: AppPlatform.isAndroid
                ? null
                : SettingsValue(
                    prefs.summaryInstruction == null ? 'Default' : 'Your own',
                  ),
            onTap: () => unawaited(_editSummaryInstruction(prefs)),
          ),
        ],
        note:
            summaries?.note ??
            'A summary adds a title and key points, and your recording is '
                'always kept.',
        after: [
          if (_localModelCredits.isNotEmpty)
            _ModelCredits(models: _localModelCredits),
        ],
      ),
      ..._liveGroups(prefs),
    ];
  }
}

/// What the device half of an engine needs before it can be chosen — a
/// download, a permission, more memory — as a row of its own, with the button
/// that gets it. Not drawn once the device is ready and there is nothing to
/// manage.
class _OfflineModelRow extends StatelessWidget {
  const _OfflineModelRow({
    super.key,
    required this.title,
    required this.store,
    required this.model,
    required this.unavailableNote,
    required this.onDownload,
    this.blockedReason,
  });

  final String title;
  final LocalModelStore? store;
  final DownloadableModel? model;

  /// What is in the way of the platform's own engine, if anything is.
  final String? unavailableNote;
  final VoidCallback? onDownload;

  /// Why this machine cannot take the download, if it cannot.
  final String? blockedReason;

  @override
  Widget build(BuildContext context) {
    final store = this.store;
    final model = this.model;
    if (store == null || model == null) {
      return SettingsRow(
        title: title,
        subtitle: unavailableNote ?? 'Not available on $kapyThisDevice',
      );
    }
    final state = store.stateOf(model);
    final here = state.status == LocalModelStatus.ready;
    final blocked = blockedReason;
    final Widget? action = here
        ? SettingsRowButton(
            key: ValueKey('local-remove-${model.id}'),
            label: 'Remove',
            onPressed: () => unawaited(store.remove(model)),
          )
        : blocked != null
        ? null
        : switch (state.status) {
            LocalModelStatus.fetchingRuntime ||
            LocalModelStatus.downloading ||
            LocalModelStatus.waitingForWifi => SettingsRowButton(
              key: ValueKey('local-cancel-${model.id}'),
              label: 'Cancel',
              onPressed: () => store.cancel(model),
            ),
            // Nothing to press while the hashes are checked: it takes
            // seconds, and stopping halfway would leave files nothing has
            // vouched for.
            LocalModelStatus.verifying => null,
            LocalModelStatus.failed => SettingsRowButton(
              key: ValueKey('local-download-${model.id}'),
              label: 'Try again',
              onPressed: onDownload,
            ),
            _ => SettingsRowButton(
              key: ValueKey('local-download-${model.id}'),
              label: state.receivedBytes > 0 ? 'Resume' : 'Download',
              onPressed: onDownload,
            ),
          };
    // A copy downloaded under an older, lower gate stays removable, but the
    // line says why nothing uses it.
    final line =
        blocked ??
        (here
            ? '${fileSize(model.bytes)} on $kapyThisDevice'
            : state.status == LocalModelStatus.waitingForWifi
            ? 'Waiting for Wi-Fi'
            : '${fileSize(model.bytes)} download');
    return SettingsRow(
      title: title,
      subtitle: line,
      trailing: action,
      below: state.isBusy || state.error != null
          ? _ModelProgress(state: state)
          : null,
    );
  }
}

/// Who made the models on offer, and under what licence.
///
/// Kept when the cards went, because it is the one part of them that was not
/// only informative: CC-BY wants the creator named and the licence reachable,
/// and a row with a switch on it is no place for either.
class _ModelCredits extends StatelessWidget {
  const _ModelCredits({required this.models});

  final List<DownloadableModel> models;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final style = TextStyle(
      fontSize: AppTypeScale.micro,
      height: 1.35,
      color: palette.textSecondary,
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        SettingsMetrics.inset,
        8,
        SettingsMetrics.inset,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final model in models)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(model.credit, style: style),
                  InkWell(
                    key: ValueKey('voice-local-model-licence-${model.id}'),
                    onTap: () => unawaited(_openLicence(context, model)),
                    // Colour says it opens something, the way a link in a
                    // note does. Nothing in this app is underlined.
                    child: Text(
                      model.license,
                      style: style.copyWith(
                        color: palette.accentText,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _openLicence(
    BuildContext context,
    DownloadableModel model,
  ) async {
    final url = Uri.tryParse(model.licenseUrl);
    if (url == null) return;
    var opened = false;
    try {
      opened = await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    }
    if (opened || !context.mounted) return;
    Toast.show(
      context,
      'Could not open ${url.host}',
      icon: KapyIcons.errorOutlined,
      isError: true,
    );
  }
}

/// How far along a download is, or why it stopped.
class _ModelProgress extends StatelessWidget {
  const _ModelProgress({required this.state});

  final LocalModelState state;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final scheme = Theme.of(context).colorScheme;
    final error = state.error;
    if (error != null) {
      return Text(
        error,
        key: const ValueKey('voice-local-model-error'),
        style: TextStyle(
          fontSize: AppPlatform.isWindows ? AppTypeScale.caption : 11,
          color: palette.dangerText,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadii.pill),
          child: SizedBox(
            height: 4,
            child: Stack(
              children: [
                ColoredBox(
                  color: palette.separator,
                  child: const SizedBox.expand(),
                ),
                // Checking has no percentage of its own — the bytes are all
                // here — so the bar stays full rather than pretending.
                FractionallySizedBox(
                  widthFactor: state.status == LocalModelStatus.verifying
                      ? 1
                      : state.progress,
                  child: ColoredBox(
                    color: scheme.primary,
                    child: const SizedBox.expand(),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 5),
        Text(
          switch (state.status) {
            LocalModelStatus.verifying => 'Checking the download',
            // The engine comes from Google Play, ahead of the model, and its
            // size is Play's to announce; until it has, there is no number
            // worth showing.
            LocalModelStatus.fetchingRuntime when state.totalBytes <= 0 =>
              'Getting this $thisPhoneWord ready',
            LocalModelStatus.fetchingRuntime =>
              'Getting this $thisPhoneWord ready: '
                  '${fileSize(state.receivedBytes)} of '
                  '${fileSize(state.totalBytes)}',
            _ =>
              '${fileSize(state.receivedBytes)} of '
                  '${fileSize(state.totalBytes)}',
          },
          key: const ValueKey('voice-local-model-progress-line'),
          style: TextStyle(
            fontSize: AppPlatform.isWindows ? AppTypeScale.caption : 10.5,
            color: palette.textSecondary,
          ),
        ),
      ],
    );
  }
}
