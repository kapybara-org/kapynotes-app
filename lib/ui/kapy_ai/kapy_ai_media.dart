import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../ai/answer_handles.dart';
import '../../ai/kapy_ai.dart';
import '../../audio/voice_player.dart';
import '../../core/theme.dart';
import '../../data/blob_store.dart';
import '../../data/note_attachment.dart';
import '../../images/note_image_provider.dart';
import '../editor/file_chip.dart';
import '../editor/note_image_layout.dart';
import '../editor/note_video_view.dart';
import '../editor/voice_chip.dart';
import 'kapy_ai_attach.dart';

/// What an answer needs to show the person's own videos, recordings and
/// files as their notes show them: the notes' store, the account's fetch for
/// bytes still on the server, the app's one recording player, and where a
/// recording opens. Set by the page Kapy AI sits on.
class KapyAnswerMediaScope extends InheritedWidget {
  const KapyAnswerMediaScope({
    super.key,
    required this.kapyAi,
    required this.store,
    this.fetch,
    this.player,
    this.voiceStateFor,
    this.onOpenVoice,
    required super.child,
  });

  final KapyAi kapyAi;
  final BlobStore store;
  final NoteImageFetcher? fetch;
  final VoicePlayer? player;
  final VoiceChipState Function(NoteVoiceRef ref)? voiceStateFor;

  /// Opens a recording's summary and transcript, as a note's does.
  final Future<void> Function(String noteId, NoteVoiceRef ref)? onOpenVoice;

  static KapyAnswerMediaScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<KapyAnswerMediaScope>();

  @override
  bool updateShouldNotify(KapyAnswerMediaScope oldWidget) =>
      kapyAi != oldWidget.kapyAi ||
      store != oldWidget.store ||
      fetch != oldWidget.fetch ||
      player != oldWidget.player ||
      voiceStateFor != oldWidget.voiceStateFor ||
      onOpenVoice != oldWidget.onOpenVoice;
}

/// A video, recording or file an answer shows, drawn as the note it is in
/// draws it, with the note's name under it: a video's first frame, its
/// length and play; a recording that plays; a file's name, which opens it.
/// A file attached to a question shows as it does under the question.
class KapyAnswerMedia extends StatelessWidget {
  const KapyAnswerMedia({super.key, required this.shown, required this.scope});

  final AnswerMediaShown shown;
  final KapyAnswerMediaScope scope;

  /// The tallest a video in an answer is drawn, as a picture is.
  static const double maxHeight = 320;

  /// The widest a recording or a file is drawn.
  static const double maxCardWidth = 420;

  @override
  Widget build(BuildContext context) => switch (shown) {
    AnswerAttachedMedia(:final file) => Align(
      alignment: AlignmentDirectional.centerStart,
      child: KapyAttachedChip(kapyAi: scope.kapyAi, file: file),
    ),
    AnswerNoteMedia(:final noteId, :final noteTitle, :final ref) =>
      LayoutBuilder(
        builder: (context, constraints) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _media(context, noteId, ref, constraints.maxWidth),
            if (noteTitle.trim().isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                'In $noteTitle',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextRole.secondary.inColor(
                  context.palette.textSecondary,
                ),
              ),
            ],
          ],
        ),
      ),
  };

  Widget _media(
    BuildContext context,
    String noteId,
    NoteAttachmentRef ref,
    double width,
  ) {
    final cardWidth = math.min(width, maxCardWidth);
    return switch (ref) {
      NoteVideoRef() => () {
        final box = imageBoxFor(
          countOnLine: 1,
          columnWidth: width,
          aspectRatio: ref.aspectRatio,
          maxHeight: maxHeight,
        );
        return SizedBox(
          width: box.width,
          height: box.height,
          child: NoteVideoView(
            key: ValueKey('kapy-ai-video-${ref.hash}'),
            ref: ref,
            box: box,
            store: scope.store,
            fetch: scope.fetch,
          ),
        );
      }(),
      NoteVoiceRef() => SizedBox(
        width: cardWidth,
        child: _AnswerRecording(
          key: ValueKey('kapy-ai-recording-${ref.hash}'),
          noteId: noteId,
          ref: ref,
          scope: scope,
        ),
      ),
      NoteFileRef() => SizedBox(
        width: cardWidth,
        height: noteFileChipHeight,
        child: NoteFileChip(
          key: ValueKey('kapy-ai-file-${ref.hash}'),
          ref: ref,
          store: scope.store,
          fetch: scope.fetch,
        ),
      ),
      _ => const SizedBox.shrink(),
    };
  }
}

/// A recording in an answer, playing in the app's one player as it would in
/// its note, and opening its summary and transcript.
class _AnswerRecording extends StatefulWidget {
  const _AnswerRecording({
    super.key,
    required this.noteId,
    required this.ref,
    required this.scope,
  });

  final String noteId;
  final NoteVoiceRef ref;
  final KapyAnswerMediaScope scope;

  @override
  State<_AnswerRecording> createState() => _AnswerRecordingState();
}

class _AnswerRecordingState extends State<_AnswerRecording> {
  VoicePlayer? _listening;

  @override
  void initState() {
    super.initState();
    _listen(widget.scope.player);
  }

  @override
  void didUpdateWidget(_AnswerRecording oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope.player != widget.scope.player) {
      _listen(widget.scope.player);
    }
  }

  @override
  void dispose() {
    _listening?.removeListener(_changed);
    super.dispose();
  }

  void _listen(VoicePlayer? player) {
    _listening?.removeListener(_changed);
    _listening = player?..addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _playPause() async {
    final player = widget.scope.player;
    if (player == null) return;
    final hash = widget.ref.hash;
    if (player.isPlaying(hash) || player.isOpening(hash)) {
      await player.pause();
      return;
    }
    await player.play(hash);
  }

  Future<void> _seek(double fraction) async {
    final player = widget.scope.player;
    if (player == null) return;
    final ref = widget.ref;
    if (player.activeHash == ref.hash) {
      await player.seek((player.duration ?? ref.duration) * fraction);
      return;
    }
    await player.play(ref.hash, from: ref.duration * fraction);
  }

  @override
  Widget build(BuildContext context) {
    final player = widget.scope.player;
    final ref = widget.ref;
    final open = widget.scope.onOpenVoice;
    return NoteVoiceChip(
      ref: ref,
      state: widget.scope.voiceStateFor?.call(ref) ?? VoiceChipState.idle,
      progress:
          player?.progressFor(ref.hash) ??
          const AlwaysStoppedAnimation<double?>(null),
      playing: player?.isPlaying(ref.hash) ?? false,
      opening: player?.isOpening(ref.hash) ?? false,
      failure: player?.failureFor(ref.hash),
      onPlayPause: player == null ? null : () => unawaited(_playPause()),
      onOpen: open == null ? null : () => unawaited(open(widget.noteId, ref)),
      onSeekFraction: player == null ? null : (f) => unawaited(_seek(f)),
    );
  }
}
