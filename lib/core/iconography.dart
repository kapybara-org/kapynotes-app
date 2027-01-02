import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

/// The one icon language used by Kapy Notes.
///
/// Hugeicons ships its free stroke-rounded set as vector path data rather
/// than as an icon font. Keeping those paths behind this small semantic layer
/// gives the app one 1.5 px stroke, which a call site cannot change (only
/// add-on tiles draw theirs heavier, through [KapyIcon.onTile]), and keeps
/// call sites independent from the package's generated names.
class KapyIconData {
  const KapyIconData(this.codePoint, this.paths);

  /// A stable identifier used by tests and diagnostics.
  final int codePoint;
  final List<List<dynamic>> paths;
}

/// The app-wide Hugeicons renderer.
class KapyIcon extends StatelessWidget {
  const KapyIcon(
    this.icon, {
    super.key,
    this.size,
    this.color,
    this.semanticLabel,
    this.textDirection,
  }) : _strokeWidth = 1.5;

  /// White on an add-on's coloured tile, where the mark is drawn a little
  /// heavier so it holds at that size, as System Settings draws it.
  const KapyIcon.onTile(this.icon, {super.key, required double this.size})
    : color = const Color(0xFFFFFFFF),
      semanticLabel = null,
      textDirection = null,
      _strokeWidth = 1.9;

  final KapyIconData icon;
  final double? size;
  final Color? color;
  final String? semanticLabel;
  final TextDirection? textDirection;
  final double _strokeWidth;

  @override
  Widget build(BuildContext context) {
    Widget glyph = HugeIcon(
      icon: icon.paths,
      size: size,
      color: color,
      strokeWidth: _strokeWidth,
    );

    final label = semanticLabel;
    if (label != null) {
      glyph = Semantics(
        label: label,
        child: ExcludeSemantics(child: glyph),
      );
    }
    return glyph;
  }
}

/// Semantic app icons in Hugeicons' stroke-rounded family.
class KapyIcons {
  const KapyIcons._();

  static const appStore = KapyIconData(0xE1D9, HugeIcons.strokeRoundedAppStore);
  static const playStore = KapyIconData(
    0xE1DA,
    HugeIcons.strokeRoundedPlayStore,
  );
  static const star = KapyIconData(0xE1D7, HugeIcons.strokeRoundedStar);
  static final starFilled = KapyIconData(0xE1D8, [
    for (final path in star.paths)
      [
        path.first,
        {...path.last as Map<String, dynamic>, 'fill': 'currentColor'},
      ],
  ]);

  static const accountCircleOutlined = KapyIconData(
    0xE001,
    HugeIcons.strokeRoundedUserCircle,
  );
  static const personOutlined = KapyIconData(
    0xE0FF,
    HugeIcons.strokeRoundedUser,
  );
  static const laptopOutlined = KapyIconData(
    0xE100,
    HugeIcons.strokeRoundedLaptop,
  );
  static const smartPhoneOutlined = KapyIconData(
    0xE101,
    HugeIcons.strokeRoundedSmartPhone01,
  );
  static const tabletOutlined = KapyIconData(
    0xE102,
    HugeIcons.strokeRoundedTablet01,
  );
  static const addAPhotoOutlined = KapyIconData(
    0xE002,
    HugeIcons.strokeRoundedCameraAdd01,
  );
  static const addRounded = KapyIconData(0xE003, HugeIcons.strokeRoundedAdd01);
  static const removeRounded = KapyIconData(
    0xE0DD,
    HugeIcons.strokeRoundedRemove01,
  );

  /// The boards' archive box with an arrow into it (Paper 1SUY-0, 1V10-0).
  static const archiveOutlined = KapyIconData(
    0xE090,
    HugeIcons.strokeRoundedArchive03,
  );
  static const arrowBackRounded = KapyIconData(
    0xE004,
    HugeIcons.strokeRoundedArrowLeft02,
  );
  static const brokenImageOutlined = KapyIconData(
    0xE00B,
    HugeIcons.strokeRoundedImageNotFound01,
  );
  static const calendarOutlined = KapyIconData(
    0xE00C,
    HugeIcons.strokeRoundedCalendar03,
  );

  /// The Calendar space: a page with its rings and a date, which reads as a
  /// calendar even at 16 px beside the calculator.
  static const calendarDateOutlined = KapyIconData(
    0xE109,
    HugeIcons.strokeRoundedCalendar01,
  );

  /// Add to calendar: a page with a plus, handing a time to the person's
  /// own calendar.
  static const calendarAddOutlined = KapyIconData(
    0xE10B,
    HugeIcons.strokeRoundedCalendarAdd02,
  );
  static const calendarRemoveOutlined = KapyIconData(
    0xE0EA,
    HugeIcons.strokeRoundedCalendarMinus02,
  );
  static const calendarOffOutlined = KapyIconData(
    0xE1D0,
    HugeIcons.strokeRoundedCalendarRemove02,
  );
  static const cameraOutlined = KapyIconData(
    0xE00D,
    HugeIcons.strokeRoundedCamera01,
  );
  static const cameraSwitchRounded = KapyIconData(
    0xE00E,
    HugeIcons.strokeRoundedCameraRotated01,
  );
  static const cancelRounded = KapyIconData(
    0xE00F,
    HugeIcons.strokeRoundedCancelCircle,
  );
  static const checkCircleRounded = KapyIconData(
    0xE010,
    HugeIcons.strokeRoundedCheckmarkCircle02,
  );
  static const checkRounded = KapyIconData(
    0xE011,
    HugeIcons.strokeRoundedTick02,
  );
  static const tasksOutlined = KapyIconData(
    0xE0DA,
    HugeIcons.strokeRoundedCheckmarkSquare02,
  );
  static const checklistRounded = KapyIconData(
    0xE012,
    HugeIcons.strokeRoundedCheckList,
  );
  static const chevronLeftRounded = KapyIconData(
    0xE013,
    HugeIcons.strokeRoundedArrowLeft01,
  );
  static const chevronRightRounded = KapyIconData(
    0xE014,
    HugeIcons.strokeRoundedArrowRight01,
  );
  static const chevronDownRounded = KapyIconData(
    0xE06A,
    HugeIcons.strokeRoundedArrowDown01,
  );
  static const chevronUpRounded = KapyIconData(
    0xE0E4,
    HugeIcons.strokeRoundedArrowUp01,
  );
  static const cutRounded = KapyIconData(
    0xE0E5,
    HugeIcons.strokeRoundedScissor01,
  );
  static const pasteRounded = KapyIconData(
    0xE0E6,
    HugeIcons.strokeRoundedClipboardPaste,
  );
  static const circleOutlined = KapyIconData(
    0xE015,
    HugeIcons.strokeRoundedCircle,
  );
  static const clipboardOutlined = KapyIconData(
    0xE0DC,
    HugeIcons.strokeRoundedClipboard,
  );
  static const closeRounded = KapyIconData(
    0xE016,
    HugeIcons.strokeRoundedCancel01,
  );
  static const cloudRounded = KapyIconData(
    0xE0D3,
    HugeIcons.strokeRoundedCloud,
  );
  static const cloudOffRounded = KapyIconData(
    0xE018,
    HugeIcons.strokeRoundedCloudOff,
  );
  static const copyRounded = KapyIconData(
    0xE019,
    HugeIcons.strokeRoundedCopy01,
  );
  static const copyAllOutlined = KapyIconData(
    0xE01A,
    HugeIcons.strokeRoundedCopy02,
  );
  static const deleteForeverOutlined = KapyIconData(
    0xE01C,
    HugeIcons.strokeRoundedDelete04,
  );
  static const deleteOutlined = KapyIconData(
    0xE01D,
    HugeIcons.strokeRoundedDelete02,
  );
  static const deleteSweepOutlined = KapyIconData(
    0xE01E,
    HugeIcons.strokeRoundedDeleteThrow,
  );
  static const descriptionOutlined = KapyIconData(
    0xE01F,
    HugeIcons.strokeRoundedFile02,
  );
  static const downloadRounded = KapyIconData(
    0xE020,
    HugeIcons.strokeRoundedDownload04,
  );
  static const dragRounded = KapyIconData(
    0xE021,
    HugeIcons.strokeRoundedDragDropVertical,
  );
  static const editNoteRounded = KapyIconData(
    0xE022,
    HugeIcons.strokeRoundedNoteEdit,
  );
  static const editOutlined = KapyIconData(
    0xE023,
    HugeIcons.strokeRoundedEdit02,
  );
  static const errorOutlined = KapyIconData(
    0xE024,
    HugeIcons.strokeRoundedAlertCircle,
  );
  static const fireOutlined = KapyIconData(0xE091, HugeIcons.strokeRoundedFire);

  /// The rail's Drawings: a circle and a square overlapping.
  static const drawingsOutlined = KapyIconData(
    0xE0F6,
    HugeIcons.strokeRoundedDrawingMode,
  );
  static const flagOutlined = KapyIconData(
    0xE025,
    HugeIcons.strokeRoundedFlag02,
  );

  /// A notebook, wherever one is shown, made or moved to: its row, New
  /// notebook and Move to notebook… all draw the same notebook.
  static const folderOutlined = KapyIconData(
    0xE0E7,
    HugeIcons.strokeRoundedNotebook01,
  );

  /// A folder of files on the computer's disk, such as the one an import
  /// from another app asks for. Not a notebook.
  static const diskFolderOutlined = KapyIconData(
    0xE10C,
    HugeIcons.strokeRoundedFolder01,
  );
  static const folderAddOutlined = KapyIconData(
    0xE0E8,
    HugeIcons.strokeRoundedNotebook01,
  );
  static const folderMoveOutlined = KapyIconData(
    0xE0E9,
    HugeIcons.strokeRoundedNotebook01,
  );

  /// Notebooks on a computer's or tablet's rail: a closed book.
  static const notebooksRail = KapyIconData(
    0xE110,
    HugeIcons.strokeRoundedBook02,
  );

  /// New notebook beside New note over the tree: a book with a plus, so the
  /// two never read the same.
  static const notebookAdd = KapyIconData(
    0xE111,
    HugeIcons.strokeRoundedBookPlus,
  );
  static const flashAutoRounded = KapyIconData(
    0xE026,
    HugeIcons.strokeRoundedFlash,
  );
  static const flashOffRounded = KapyIconData(
    0xE027,
    HugeIcons.strokeRoundedFlashOff,
  );
  static const flashlightRounded = KapyIconData(
    0xE0ED,
    HugeIcons.strokeRoundedFlashlight,
  );
  static const formatBoldRounded = KapyIconData(
    0xE028,
    HugeIcons.strokeRoundedTextBold,
  );
  static const indentDecreaseRounded = KapyIconData(
    0xE029,
    HugeIcons.strokeRoundedTextIndentLess,
  );
  static const indentIncreaseRounded = KapyIconData(
    0xE02A,
    HugeIcons.strokeRoundedTextIndentMore,
  );
  static const formatItalicRounded = KapyIconData(
    0xE02B,
    HugeIcons.strokeRoundedTextItalic,
  );
  static const bulletedListRounded = KapyIconData(
    0xE02C,
    HugeIcons.strokeRoundedLeftToRightListBullet,
  );
  static const hourglassRounded = KapyIconData(
    0xE030,
    HugeIcons.strokeRoundedHourglass,
  );
  static const imageOutlined = KapyIconData(
    0xE031,
    HugeIcons.strokeRoundedImage01,
  );
  static const mediaOutlined = KapyIconData(
    0xE0F5,
    HugeIcons.strokeRoundedImagePlay,
  );
  static const infoOutlined = KapyIconData(
    0xE032,
    HugeIcons.strokeRoundedInformationCircle,
  );
  static const printerOutlined = KapyIconData(
    0xE0F8,
    HugeIcons.strokeRoundedPrinter,
  );
  static const exportOutlined = KapyIconData(
    0xE0FB,
    HugeIcons.strokeRoundedFileExport,
  );
  static const shareRounded = KapyIconData(
    0xE033,
    HugeIcons.strokeRoundedShare08,
  );
  static const keyboardOutlined = KapyIconData(
    0xE034,
    HugeIcons.strokeRoundedKeyboard,
  );
  static const linkRounded = KapyIconData(
    0xE035,
    HugeIcons.strokeRoundedLink01,
  );
  static const unlockRounded = KapyIconData(
    0xE036,
    HugeIcons.strokeRoundedSquareUnlock02,
  );
  static const lockRounded = KapyIconData(
    0xE037,
    HugeIcons.strokeRoundedSquareLock02,
  );
  static const logoutRounded = KapyIconData(
    0xE039,
    HugeIcons.strokeRoundedLogout03,
  );
  static const mailOutlined = KapyIconData(
    0xE03A,
    HugeIcons.strokeRoundedMail01,
  );

  /// ☰, which opens a phone's sidebar of notebooks.
  static const menuRounded = KapyIconData(
    0xE10C,
    HugeIcons.strokeRoundedMenu01,
  );
  static const menuOpenRounded = KapyIconData(
    0xE03B,
    HugeIcons.strokeRoundedSidebarLeft,
  );
  static const micRounded = KapyIconData(0xE03D, HugeIcons.strokeRoundedMic01);
  static const voiceIdRounded = KapyIconData(
    0xE0F4,
    HugeIcons.strokeRoundedVoiceId,
  );
  static const micOffRounded = KapyIconData(
    0xE0EE,
    HugeIcons.strokeRoundedMicOff01,
  );
  static const moreVerticalRounded = KapyIconData(
    0xE069,
    HugeIcons.strokeRoundedMoreVertical,
  );
  static const cameraOffOutlined = KapyIconData(
    0xE03F,
    HugeIcons.strokeRoundedCameraOff01,
  );
  static const noteAddRounded = KapyIconData(
    0xE040,
    HugeIcons.strokeRoundedNoteAdd,
  );
  static const noteOutlined = KapyIconData(
    0xE041,
    HugeIcons.strokeRoundedNote01,
  );
  static const openInFullRounded = KapyIconData(
    0xE045,
    HugeIcons.strokeRoundedMaximize01,
  );
  static const openExternalRounded = KapyIconData(
    0xE046,
    HugeIcons.strokeRoundedArrowUpRight01,
  );
  static const pauseRounded = KapyIconData(
    0xE047,
    HugeIcons.strokeRoundedPause,
  );
  static const volumeHighRounded = KapyIconData(
    0xE0ED,
    HugeIcons.strokeRoundedVolumeHigh,
  );
  static const volumeOffRounded = KapyIconData(
    0xE0EE,
    HugeIcons.strokeRoundedVolumeOff,
  );
  static const fullScreenRounded = KapyIconData(
    0xE0EF,
    HugeIcons.strokeRoundedFullScreen,
  );
  static const groupOutlined = KapyIconData(
    0xE092,
    HugeIcons.strokeRoundedUserMultiple,
  );
  static const filterRounded = KapyIconData(
    0xE0D0,
    HugeIcons.strokeRoundedFilterHorizontal,
  );
  static const layersRounded = KapyIconData(
    0xE0D5,
    HugeIcons.strokeRoundedLayers01,
  );
  static const listViewRounded = KapyIconData(
    0xE0D1,
    HugeIcons.strokeRoundedListView,
  );
  static const gridViewRounded = KapyIconData(
    0xE0D2,
    HugeIcons.strokeRoundedGridView,
  );
  static const photoLibraryOutlined = KapyIconData(
    0xE049,
    HugeIcons.strokeRoundedImage02,
  );
  static const playRounded = KapyIconData(0xE04A, HugeIcons.strokeRoundedPlay);
  static const pinOutlined = KapyIconData(0xE04C, HugeIcons.strokeRoundedPin);
  static const pinOffOutlined = KapyIconData(
    0xE10D,
    HugeIcons.strokeRoundedPinOff,
  );
  static const radioCheckedRounded = KapyIconData(
    0xE04E,
    HugeIcons.strokeRoundedRadioButton,
  );
  static const radioUncheckedRounded = KapyIconData(
    0xE04F,
    HugeIcons.strokeRoundedCircle,
  );
  static const refreshRounded = KapyIconData(
    0xE050,
    HugeIcons.strokeRoundedReload,
  );
  static const restoreRounded = KapyIconData(
    0xE051,
    HugeIcons.strokeRoundedWasteRestore,
  );
  static const scheduleRounded = KapyIconData(
    0xE052,
    HugeIcons.strokeRoundedClock01,
  );
  static const searchOffRounded = KapyIconData(
    0xE053,
    HugeIcons.strokeRoundedSearchRemove,
  );
  static const searchRounded = KapyIconData(
    0xE054,
    HugeIcons.strokeRoundedSearch01,
  );
  static const selectAllRounded = KapyIconData(
    0xE055,
    HugeIcons.strokeRoundedSelect02,
  );
  static const settingsOutlined = KapyIconData(
    0xE057,
    HugeIcons.strokeRoundedSettings01,
  );
  static const settingsGearOutlined = KapyIconData(
    0xE093,
    HugeIcons.strokeRoundedSettings02,
  );
  static const stopRounded = KapyIconData(0xE059, HugeIcons.strokeRoundedStop);
  static const tagRounded = KapyIconData(0xE05D, HugeIcons.strokeRoundedTag01);
  static const textFormatRounded = KapyIconData(
    0xE05F,
    HugeIcons.strokeRoundedText,
  );
  static const viewColumnOutlined = KapyIconData(
    0xE064,
    HugeIcons.strokeRoundedLayout2Column,
  );
  static const visibilityOutlined = KapyIconData(
    0xE066,
    HugeIcons.strokeRoundedView,
  );
  static const warningRounded = KapyIconData(
    0xE067,
    HugeIcons.strokeRoundedAlert02,
  );
  static const attachFileRounded = KapyIconData(
    0xE071,
    HugeIcons.strokeRoundedAttachment01,
  );
  static const fileOutlined = KapyIconData(
    0xE072,
    HugeIcons.strokeRoundedFile01,
  );
  static const videoOutlined = KapyIconData(
    0xE06B,
    HugeIcons.strokeRoundedVideo01,
  );
  static const tableRounded = KapyIconData(
    0xE06C,
    HugeIcons.strokeRoundedGridTable,
  );
  static const numberedListRounded = KapyIconData(
    0xE06D,
    HugeIcons.strokeRoundedLeftToRightListNumber,
  );
  static const quoteRounded = KapyIconData(
    0xE06E,
    HugeIcons.strokeRoundedQuoteDown,
  );
  static const heading1Rounded = KapyIconData(
    0xE0D6,
    HugeIcons.strokeRoundedHeading01,
  );
  static const heading2Rounded = KapyIconData(
    0xE0D7,
    HugeIcons.strokeRoundedHeading02,
  );
  static const heading3Rounded = KapyIconData(
    0xE0D8,
    HugeIcons.strokeRoundedHeading03,
  );
  static const formulaRounded = KapyIconData(
    0xE0D9,
    HugeIcons.strokeRoundedFunction,
  );
  static const strikethroughRounded = KapyIconData(
    0xE0DA,
    HugeIcons.strokeRoundedTextStrikethrough,
  );
  static const inlineCodeRounded = KapyIconData(
    0xE0DB,
    HugeIcons.strokeRoundedCode,
  );
  static const infiniteRounded = KapyIconData(
    0xE0E7,
    HugeIcons.strokeRoundedInfinity01,
  );
  static const dividerRounded = KapyIconData(
    0xE06F,
    HugeIcons.strokeRoundedMinusSign,
  );
  static const codeRounded = KapyIconData(
    0xE070,
    HugeIcons.strokeRoundedSourceCode,
  );
  static const tableRowAbove = KapyIconData(
    0xE073,
    HugeIcons.strokeRoundedInsertRowUp,
  );
  static const tableRowBelow = KapyIconData(
    0xE074,
    HugeIcons.strokeRoundedInsertRowDown,
  );
  static const tableColumnLeft = KapyIconData(
    0xE075,
    HugeIcons.strokeRoundedInsertColumnLeft,
  );
  static const tableColumnRight = KapyIconData(
    0xE076,
    HugeIcons.strokeRoundedInsertColumnRight,
  );
  static const tableDeleteRow = KapyIconData(
    0xE077,
    HugeIcons.strokeRoundedDeleteRow,
  );
  static const tableDeleteColumn = KapyIconData(
    0xE078,
    HugeIcons.strokeRoundedDeleteColumn,
  );
  static const alignLeft = KapyIconData(
    0xE079,
    HugeIcons.strokeRoundedTextAlignLeft,
  );
  static const alignCenter = KapyIconData(
    0xE07A,
    HugeIcons.strokeRoundedTextAlignCenter,
  );
  static const alignRight = KapyIconData(
    0xE07B,
    HugeIcons.strokeRoundedTextAlignRight,
  );

  // The drawing canvas.
  static const selectRounded = KapyIconData(
    0xE07D,
    HugeIcons.strokeRoundedCursor02,
  );
  static const penRounded = KapyIconData(0xE07E, HugeIcons.strokeRoundedPencil);
  static const rectangleRounded = KapyIconData(
    0xE07F,
    HugeIcons.strokeRoundedSquare,
  );
  static const arrowUpRounded = KapyIconData(
    0xE10A,
    HugeIcons.strokeRoundedArrowUp02,
  );
  static const arrowRounded = KapyIconData(
    0xE080,
    HugeIcons.strokeRoundedArrowUpRight01,
  );
  static const lineRounded = KapyIconData(0xE081, HugeIcons.strokeRoundedLiner);
  static const eraserRounded = KapyIconData(
    0xE082,
    HugeIcons.strokeRoundedEraser,
  );
  static const undoRounded = KapyIconData(
    0xE083,
    HugeIcons.strokeRoundedUndo02,
  );
  static const sunsetRounded = KapyIconData(
    0xE0E8,
    HugeIcons.strokeRoundedSunset,
  );
  static const sunOutlined = KapyIconData(0xE0ED, HugeIcons.strokeRoundedSun03);
  static const sunriseOutlined = KapyIconData(
    0xE1D1,
    HugeIcons.strokeRoundedSunrise,
  );
  static const userAddOutlined = KapyIconData(
    0xE1D2,
    HugeIcons.strokeRoundedUserAdd01,
  );
  static const quillWriteOutlined = KapyIconData(
    0xE1D3,
    HugeIcons.strokeRoundedQuillWrite01,
  );
  static const moonOutlined = KapyIconData(
    0xE0EE,
    HugeIcons.strokeRoundedMoon02,
  );
  static const redoRounded = KapyIconData(
    0xE084,
    HugeIcons.strokeRoundedRedo02,
  );
  static const panRounded = KapyIconData(
    0xE085,
    HugeIcons.strokeRoundedHandGrab,
  );

  // The settings dialog's rail and General pane, as Riverbank draws them.
  static const paintBoardOutlined = KapyIconData(
    0xE0C0,
    HugeIcons.strokeRoundedPaintBoard,
  );
  static const commandOutlined = KapyIconData(
    0xE0C1,
    HugeIcons.strokeRoundedCommand,
  );
  static const refreshOutlined = KapyIconData(
    0xE0C2,
    HugeIcons.strokeRoundedRefresh,
  );
  static const computerOutlined = KapyIconData(
    0xE0C8,
    HugeIcons.strokeRoundedComputer,
  );
  static const sparklesOutlined = KapyIconData(
    0xE0DC,
    HugeIcons.strokeRoundedSparkles,
  );
  static const chatAddOutlined = KapyIconData(
    0xE0DD,
    HugeIcons.strokeRoundedBubbleChatAdd,
  );

  /// A phone's New chat on its Kapy AI page (2MVR-0).
  static const messageAddOutlined = KapyIconData(
    0xE0F7,
    HugeIcons.strokeRoundedMessageAdd01,
  );

  /// A chat kept, as the first talk says its words are.
  static const chatOutlined = KapyIconData(
    0xE10C,
    HugeIcons.strokeRoundedBubbleChat,
  );

  /// Talking with Kapy, as a phone call is: wherever a talk starts or is
  /// told of.
  static const callOutlined = KapyIconData(
    0xE10D,
    HugeIcons.strokeRoundedCall02,
  );

  /// Hanging up: the red button that ends a talk.
  static const callEndOutlined = KapyIconData(
    0xE10E,
    HugeIcons.strokeRoundedCallEnd01,
  );
  static const chatEditOutlined = KapyIconData(
    0xE0DE,
    HugeIcons.strokeRoundedBubbleChatEdit,
  );
  static const chatHistoryOutlined = KapyIconData(
    0xE0EB,
    HugeIcons.strokeRoundedTransactionHistory,
  );
  static const sendRounded = KapyIconData(
    0xE0DF,
    HugeIcons.strokeRoundedArrowUp02,
  );
  static const commandLineOutlined = KapyIconData(
    0xE0E0,
    HugeIcons.strokeRoundedCommandLine,
  );
  static const keyOutlined = KapyIconData(0xE0E1, HugeIcons.strokeRoundedKey01);
  static const wifiOffRounded = KapyIconData(
    0xE0E2,
    HugeIcons.strokeRoundedWifiOff01,
  );
  static const moreHorizontalRounded = KapyIconData(
    0xE0ED,
    HugeIcons.strokeRoundedMoreHorizontal,
  );
  static const forwardRounded = KapyIconData(
    0xE0EE,
    HugeIcons.strokeRoundedForward01,
  );
  static const pencilEditRounded = KapyIconData(
    0xE0EF,
    HugeIcons.strokeRoundedPencilEdit01,
  );
  static const slidersRounded = KapyIconData(
    0xE0F0,
    HugeIcons.strokeRoundedSlidersHorizontal,
  );
  static const messageQuestionRounded = KapyIconData(
    0xE0F1,
    HugeIcons.strokeRoundedMessageQuestion,
  );
  static const translateRounded = KapyIconData(
    0xE0F4,
    HugeIcons.strokeRoundedTranslate,
  );

  /// A recap: a circling arrow round a play mark, a period played back.
  static const recapOutlined = KapyIconData(
    0xE0F5,
    HugeIcons.strokeRoundedReplay,
  );

  /// A note's calculations, shown or hidden (KAP-601).
  static const calculatorOutlined = KapyIconData(
    0xE0F9,
    HugeIcons.strokeRoundedCalculator01,
  );

  /// A sticky note with its corner turned: notes from Google Keep.
  static const stickyNoteOutlined = KapyIconData(
    0xE0FA,
    HugeIcons.strokeRoundedStickyNote03,
  );

  /// A page with a panel down its right side: a list's note shown beside
  /// Tasks.
  static const sidebarRightOutlined = KapyIconData(
    0xE0FE,
    HugeIcons.strokeRoundedSidebarRight,
  );

  /// Settings' tiles: Kapy AI, Connected apps and Privacy & data.
  static const aiMagicOutlined = KapyIconData(
    0xE103,
    HugeIcons.strokeRoundedAiMagic,
  );
  static const plugOutlined = KapyIconData(
    0xE104,
    HugeIcons.strokeRoundedPlug01,
  );
  static const shieldOutlined = KapyIconData(
    0xE105,
    HugeIcons.strokeRoundedShield01,
  );

  /// The add-ons: more storage, and more minutes of speech to text.
  static const hardDriveOutlined = KapyIconData(
    0xE106,
    HugeIcons.strokeRoundedHardDrive,
  );
  static const audioWaveOutlined = KapyIconData(
    0xE107,
    HugeIcons.strokeRoundedAudioWave01,
  );

  /// A pop-up button: up and down, as macOS draws one.
  static const unfoldRounded = KapyIconData(
    0xE108,
    HugeIcons.strokeRoundedUnfoldMore,
  );

  /// Link a device: a laptop with a phone beside it.
  static const linkDeviceOutlined = KapyIconData(
    0xE109,
    HugeIcons.strokeRoundedLaptopPhoneSync,
  );

  /// Something on its way: a price being asked for, a payment being waited
  /// on.
  static const loadingRounded = KapyIconData(
    0xE10C,
    HugeIcons.strokeRoundedLoading03,
  );

  /// Kapy AI and the web: asking before the first search, what it searched
  /// for and the sites it found, and why it couldn't search.
  static const globalSearchOutlined = KapyIconData(
    0xE10C,
    HugeIcons.strokeRoundedGlobalSearch,
  );
  static const globeOutlined = KapyIconData(
    0xE10D,
    HugeIcons.strokeRoundedGlobe02,
  );
  static const globeOffOutlined = KapyIconData(
    0xE10E,
    HugeIcons.strokeRoundedGlobeX,
  );

  /// Kapy AI's Large view, in the panel's header: two arrows out to the
  /// corners.
  static const largeViewRounded = KapyIconData(
    0xE1D4,
    HugeIcons.strokeRoundedArrowExpand02,
  );

  /// Back to the panel, in the large view's header: the same arrows in.
  static const panelViewRounded = KapyIconData(
    0xE1D5,
    HugeIcons.strokeRoundedArrowShrink02,
  );

  /// Latest, over a chat scrolled up: down to its newest words.
  static const arrowDownRounded = KapyIconData(
    0xE1D6,
    HugeIcons.strokeRoundedArrowDown02,
  );
}
