import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/mobile_data.dart';
import '../data/voice_prefs.dart';
import '../speech/local_model_store.dart';
import '../speech/local_models.dart';
import 'mobile_data_sheet.dart';
import 'model_terms_sheet.dart';

/// Starts a model's one-time download the way Settings always has: its
/// licence first where it asks for agreement, then, for a large one on
/// mobile data, whether to wait for Wi-Fi. Settings › Voice notes and the
/// composer's mic both come through here.
Future<void> startModelDownload(
  BuildContext context, {
  required LocalModelStore store,
  required DownloadableModel model,
  VoicePrefs? prefs,
}) async {
  final terms = model.terms;
  if (terms != null &&
      prefs != null &&
      !prefs.hasAcceptedTerms(model.id, terms.version)) {
    final accepted = await showModelTermsSheet(context, model: model);
    if (accepted != true || !context.mounted) return;
    prefs.acceptTerms(model.id, terms.version);
  }
  if (model.bytes > MobileData.askAboveBytes &&
      await store.mobileData.inUse()) {
    if (!context.mounted) return;
    final choice = await showMobileDataSheet(
      context,
      name: model.name,
      bytes: model.bytes,
    );
    if (choice == MobileDataChoice.onWifi) {
      unawaited(store.downloadOnWifi(model));
    }
    if (choice != MobileDataChoice.now) return;
  }
  unawaited(store.download(model));
}
