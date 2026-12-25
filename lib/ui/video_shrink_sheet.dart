import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../files/file_ingest.dart' show formatFileSize;
import '../speech/moments.dart' show formatVoiceDuration;
import '../sync/device_name.dart' show thisPhoneWord;
import '../video/video_shrink.dart';
import 'sharing_sheet.dart';

/// Asks before a long video is made smaller (KAP-473): each video with its
/// length, its size and the size of the copy, then Cancel and Add. True when
/// the person chose to add the copies.
Future<bool> showVideoShrinkSheet(
  BuildContext context,
  List<ShrinkJob> jobs,
) async {
  final one = jobs.length == 1;
  final title = one
      ? 'Add a smaller copy?'
      : 'Add smaller copies of ${jobs.length} videos?';
  final body = one
      ? 'Videos can be up to 100 MB. Kapy Notes can add a smaller copy '
            'instead. It looks a little less sharp and takes a few minutes. '
            'Your original stays on your $thisPhoneWord.'
      : 'Videos can be up to 100 MB. Kapy Notes can add smaller copies '
            'instead, one after the other. They look a little less sharp and '
            'take a few minutes. Your originals stay on your $thisPhoneWord.';
  final add = await showSharingSheet<bool>(context, (asSheet) {
    final content = _VideoShrinkQuestion(
      title: title,
      body: body,
      jobs: jobs,
      action: one ? 'Add smaller copy' : 'Add smaller copies',
    );
    return asSheet
        ? SharingSheetFrame(child: content)
        : Dialog(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: content,
            ),
          );
  });
  return add ?? false;
}

class _VideoShrinkQuestion extends StatelessWidget {
  const _VideoShrinkQuestion({
    required this.title,
    required this.body,
    required this.jobs,
    required this.action,
  });

  final String title;
  final String body;
  final List<ShrinkJob> jobs;
  final String action;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadii.control),
    );
    TextStyle label(Color color) => chromeStyle(
      size: 15,
      line: 20,
      weight: AppWeight.regular,
      color: color,
    );
    return SingleChildScrollView(
      key: const ValueKey('video-shrink-question'),
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 17,
              height: 22 / 17,
              fontWeight: AppWeight.font(AppWeight.semibold),
              fontVariations: AppWeight.wght(AppWeight.semibold),
              color: palette.textPrimary,
            ),
          ),
          for (final job in jobs) ...[
            const SizedBox(height: 12),
            _VideoRow(job: job),
          ],
          const SizedBox(height: 12),
          Text(
            body,
            style: TextStyle(
              fontSize: 15,
              height: 22 / 15,
              color: palette.textSecondary,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: TextButton(
                  key: const ValueKey('video-shrink-no'),
                  onPressed: () => Navigator.of(context).pop(false),
                  style: TextButton.styleFrom(
                    minimumSize: const Size.fromHeight(44),
                    foregroundColor: palette.textPrimary,
                    textStyle: label(palette.textPrimary),
                    shape: shape.copyWith(
                      side: BorderSide(
                        color: palette.separator,
                        width: AppHairline.of(context),
                      ),
                    ),
                  ),
                  child: const Text('Cancel'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextButton(
                  key: const ValueKey('video-shrink-add'),
                  onPressed: () => Navigator.of(context).pop(true),
                  style: TextButton.styleFrom(
                    minimumSize: const Size.fromHeight(44),
                    backgroundColor: palette.tonalBackground,
                    foregroundColor: palette.tonalForeground,
                    textStyle: label(palette.tonalForeground),
                    shape: shape,
                  ),
                  child: Text(action),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A video's first frame beside its name, then "5:12 · 312 MB → about
/// 80 MB". An arrow, not a chevron, so it does not read as something to tap.
class _VideoRow extends StatelessWidget {
  const _VideoRow({required this.job});

  final ShrinkJob job;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final video = job.video;
    final thumbnail = job.thumbnail;
    final meta = TextStyle(
      fontSize: 14,
      height: 19 / 14,
      color: palette.textSecondary,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: palette.controlBackground,
        borderRadius: BorderRadius.circular(AppRadii.surface),
        border: Border.all(
          color: palette.separator,
          width: AppHairline.of(context),
        ),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadii.control),
            child: SizedBox.square(
              dimension: 48,
              child: thumbnail == null
                  ? const ColoredBox(color: Colors.black)
                  : Image.memory(thumbnail, fit: BoxFit.cover),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  video.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    height: 20 / 15,
                    fontWeight: AppWeight.font(AppWeight.semibold),
                    fontVariations: AppWeight.wght(AppWeight.semibold),
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text.rich(
                  TextSpan(
                    style: meta,
                    children: [
                      TextSpan(
                        text:
                            '${formatVoiceDuration(Duration(milliseconds: video.metadata.durationMs))}'
                            ' · ${formatFileSize(video.bytes)}  →  ',
                      ),
                      TextSpan(
                        text: describeShrinkEstimate(
                          job.video.plan!.estimatedBytes,
                        ),
                        style: TextStyle(
                          color: palette.accentText,
                          fontWeight: AppWeight.font(AppWeight.semibold),
                          fontVariations: AppWeight.wght(AppWeight.semibold),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
