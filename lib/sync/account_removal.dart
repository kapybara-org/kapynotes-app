import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../calendar/calendar_tokens.dart';
import '../data/local_store.dart';
import 'key_store.dart';

/// Removes what this device keeps for the account, for a device signed out
/// from another one with "remove my notes from it".
///
/// It deletes and never syncs: the notes stay in the account and on the
/// other devices, and signing in again brings them back. What goes:
///
/// - every record in the app's store except this device's own settings
///   ([keptKeys]): notes, Hidden Notes, tags, folders, days, tasks, Kapy AI's
///   chats and memories, drafts and open tabs, sync's place in the account,
///   space keys and trust, recent assistant changes and queued transcriptions;
/// - the folders and files that hold the notes' pictures, recordings and
///   files, their documents, the words read out of them for search and
///   Kapy AI, cleaned-up recordings, the meetings recorded here, and the
///   app's own temporary files;
/// - the session, its key, the Hidden Notes PIN, the person's own OpenRouter
///   key, the local assistants' credentials and the Google and Outlook
///   accounts connected for the calendar, with this device's calendar
///   choices, so a lost device shows nobody's events and reminds of no
///   meeting.
///
/// Downloaded speech and AI models stay, being the device's rather than the
/// account's, and so do files a person saved elsewhere through an export.
///
/// A marker file is written first and deleted last, so a removal cut short
/// by the app stopping finishes the next time the store loads, before
/// anything reads it ([finishIfOwed]).
class AccountRemoval {
  AccountRemoval({
    required LocalStore store,
    required Map<SecureStore, List<String>> secrets,
    Future<Directory> Function()? support,
    Future<Directory> Function()? temporary,
  }) : _store = store,
       _secrets = secrets,
       _support = support ?? getApplicationSupportDirectory,
       _temporary = temporary ?? getTemporaryDirectory;

  /// The removal the app makes, with the platform's folders and keychain.
  factory AccountRemoval.forApp(LocalStore store) => AccountRemoval(
    store: store,
    secrets: {
      defaultSecureStore(): defaultEntries,
      hiddenNotesSecureStore(): hiddenNotesEntries,
    },
  );

  final LocalStore _store;
  final Map<SecureStore, List<String>> _secrets;

  /// Each keychain and the entries removed from it.
  @visibleForTesting
  Map<SecureStore, List<String>> get secrets => Map.unmodifiable(_secrets);
  final Future<Directory> Function() _support;
  final Future<Directory> Function() _temporary;

  /// The marker beside the store while a removal is under way.
  static const String marker = 'removing-account-data';

  /// Keychain entries that go: the session and its key (see [KeyStore]),
  /// the person's OpenRouter key, the local assistants' credentials and the
  /// calendar accounts' tokens.
  static const List<String> defaultEntries = [
    ...KeyStore.entries,
    'kapynotes.pendingMasterKey',
    'kapynotes.openRouterKey',
    'mcp.clients.v1',
    CalendarTokenStore.entry,
  ];

  /// The Hidden Notes PIN and its count of wrong tries, in the store
  /// [hiddenNotesSecureStore] names, which on an iPhone is not the default.
  static const List<String> hiddenNotesEntries = [
    'kapynotes.hiddenNotesCredential',
    'kapynotes.hiddenNotesAttempts',
  ];

  /// What stays in the store: how this device looks and behaves, none of it
  /// about the notes. Anything not named here goes, so a record added later
  /// is removed until somebody decides it is only a setting.
  static const Set<String> keptKeys = {
    // LayoutPrefs, less the notes and folders that were open.
    'addNotesShown.v1', 'alwaysOnTop.v1', 'appTextSize.v1', 'appearance.v1',
    'askBeforeDeleting.v1', 'autoTitles.v1', 'cameraDevice.v1', 'checkIn.v1',
    'cameraVideo.v1', 'caret.v1', 'currency.v1', 'dailySeparators.v1',
    'defaultNote.v1', 'editorTextScale.v1', 'foldersShown.v1',
    'hiddenFolderVisible.v1', 'increaseContrast.v1',
    'keepRunningInBackground.v1', 'keyboardRoom.v1', 'lastSlashCommand.v1',
    'loginItemDefaulted.v1', 'markdownInNotes.v1', 'menuBarOpensTasks.v1',
    'nightTheme.v1', 'notebooksGrid.v1', 'notesGrouping.v1',
    'numberSystem.v1',
    'pageWidth.v1',
    'paper.v1',
    'phoneFoldersHeading.v1',
    'phoneNoteOpen.v1', 'phoneWeekShown.v1',
    'readyToTypeOnOpen.v1', 'resultsVisible.v2',
    'shareUsageCounts.v1', 'sidebar.v1', 'sidebarVisible.v2',
    'signedOutHintShown.v1', 'spellCheck.v1', 'taskNoteShown.v1',
    'taskNoteWidth.v1', 'theme.v1', 'timeZone.v1', 'transparencyAmount.v1',
    'transparencyEnabled.v1', 'wasSignedIn.v1', 'whatsNewDismissed.v1',
    'windowHeight.v1', 'windowWidth.v1', 'windowX.v1', 'windowY.v1',
    'writingFont.v1', 'zoom.v1',
    // Shortcuts, rates, updates, what's new, the plans on offer, onboarding.
    'shortcuts.v1', 'rates.v1', 'updates.v1', 'updates.autoDownload.v1',
    'storeUpdate.v1', 'storeUpdate.seen.v1', 'storeUpdate.closed.v1',
    'changelog.v1', 'plans.v1', 'onboarding.v1', 'setup.v1',
    'usageCounts.v1', 'billing.device.v1',
    // Voice, translation, Kapy AI and assistants' settings.
    'voice.language.v1', 'voice.liveOnLockScreen.v1',
    'voice.liveTextFolded.v1', 'voice.liveTranslateTo.v1',
    'voice.liveTranslation.v1', 'voice.modelTerms.v1', 'voice.noiseOff.v1',
    'voice.noisePending.v1', 'voice.removeNoise.v1', 'voice.summarize.v1',
    'voice.summaryEngine.v1', 'voice.summaryInstruction.v1',
    'voice.transcriptEngine.v1', 'translate.recentLanguages.v1',
    'kapyAi.v1', 'mcp.v1',
    // The install's own: its id, which sync's place in the account sits
    // beside and [Account] resets before this runs, and the keys that make
    // task and import ids, so a note made again gets the id it had.
    'sync.v1', 'tasks.local.v1', 'importKey.v1',
    // Why this device is signed out, which this removal writes.
    signedOutRemovedKey,
  };

  /// Set when the notes were removed, so the signed-out screen can still say
  /// so after a relaunch. Holds only `true`.
  static const String signedOutRemovedKey = 'signedOut.removed.v1';

  /// In the support folder: the pictures, recordings and files notes hold
  /// (still called `images`), each note's document, the words read out of
  /// media, the files attached to Kapy AI questions, cleaned-up recordings,
  /// the queue of attachments to send, and the meetings recorded here with
  /// the queue of those still to be written up.
  static const List<String> supportPaths = [
    'images',
    'kapy-docs',
    'ai-media',
    'ai-attachments',
    'voice-clean',
    'attachments-queue.json',
    'meetings',
    'meeting-notes.json',
  ];

  /// In the temporary folder, the app's own files only: on a desktop it is
  /// shared with every other app.
  static const List<String> temporaryPaths = [
    'kapy-voice',
    'kapy-files',
    'kapy-mcpb',
    'export',
    'camera',
    'clipboard',
    'sound.m4a',
  ];
  static const String _temporaryPrefix = 'kapy-decode-';

  /// Whether a removal was cut short and still has to finish.
  Future<bool> get owed async =>
      File('${(await _support()).path}/$marker').exists();

  /// Writes the marker, so that the removal finishes on the next load even
  /// if the app stops before [run] does. The server says to remove once.
  Future<void> begin() async {
    final support = await _support();
    await File('${support.path}/$marker').writeAsString('1', flush: true);
  }

  /// Writes the marker, then removes everything, then deletes the marker.
  Future<void> run() async {
    await begin();
    final support = await _support();
    final mark = File('${support.path}/$marker');
    for (final key in _store.data.keys.toList()) {
      if (!keptKeys.contains(key)) _store.put(key, null);
    }
    for (final key in _store.data.keys.toList()) {
      if (_store.data[key] == null) _store.data.remove(key);
    }
    _store.put(signedOutRemovedKey, true);
    await _store.flush();
    for (final path in supportPaths) {
      await _delete('${support.path}/$path');
    }
    try {
      final temporary = await _temporary();
      for (final path in temporaryPaths) {
        await _delete('${temporary.path}/$path');
      }
      await for (final entry in temporary.list(followLinks: false)) {
        final name = entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
        if (name.startsWith(_temporaryPrefix)) await _delete(entry.path);
      }
    } catch (error) {
      debugPrint('KapyNotes: temporary files not all removed: $error');
    }
    for (final MapEntry(key: secrets, value: entries) in _secrets.entries) {
      for (final entry in entries) {
        try {
          await secrets.delete(entry);
        } catch (error) {
          debugPrint('KapyNotes: a keychain entry was not removed: $error');
        }
      }
    }
    await mark.delete();
  }

  /// Deletes a file, or what a folder holds: the folder stays, since the
  /// stores that write there keep hold of it for the rest of the run.
  static Future<void> _delete(String path) async {
    try {
      final type = await FileSystemEntity.type(path, followLinks: false);
      if (type == FileSystemEntityType.notFound) return;
      if (type != FileSystemEntityType.directory) {
        await File(path).delete();
        return;
      }
      await for (final entry in Directory(path).list(followLinks: false)) {
        await entry.delete(recursive: true);
      }
    } catch (error) {
      debugPrint('KapyNotes: could not remove ${path.split('/').last}: $error');
    }
  }

  /// For [LocalStore]'s load: finishes a removal the app stopped in the
  /// middle of, before anything reads the store.
  static Future<void> finishIfOwed(LocalStore store) async {
    final removal = AccountRemoval.forApp(store);
    if (await removal.owed) await removal.run();
  }
}
