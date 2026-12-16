import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:image_picker/image_picker.dart';
import 'package:open_filex/open_filex.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../src/app_lock.dart';
import '../src/app_model.dart';
import '../src/chat_lock.dart';
import '../src/dialogs.dart';
import '../src/link_preview.dart';
import '../src/media.dart';
import '../src/models.dart';
import '../src/reminders.dart';
import '../src/rss.dart';
import '../src/share_service.dart';
import '../src/sound.dart';
import '../src/speech_service.dart';
import '../src/voice_ai.dart';
import '../src/theme.dart';
import '../src/undo.dart';
import '../src/undo_toast.dart';
import '../src/widgets.dart';
import 'biz_chat_screen.dart';
import 'chat_edit_screen.dart';

/// Opens the right screen for the chat type; every caller uses this one.
class ChatScreen extends StatelessWidget {
  const ChatScreen({
    super.key,
    required this.model,
    required this.chatId,
    this.scrollToEntryId,
    this.highlightEntryId,
  });

  final AppModel model;
  final String chatId;
  final String? scrollToEntryId;
  final String? highlightEntryId;

  @override
  Widget build(BuildContext context) {
    if (model.state.chatById(chatId)?.isBiz ?? false) {
      return BizChatScreen(
        model: model,
        chatId: chatId,
        openEntryId: scrollToEntryId,
      );
    }
    return _NotesChatScreen(
      model: model,
      chatId: chatId,
      scrollToEntryId: scrollToEntryId,
      highlightEntryId: highlightEntryId,
    );
  }
}

class _NotesChatScreen extends StatefulWidget {
  const _NotesChatScreen({
    required this.model,
    required this.chatId,
    this.scrollToEntryId,
    this.highlightEntryId,
  });

  final AppModel model;
  final String chatId;
  final String? scrollToEntryId;
  final String? highlightEntryId;

  @override
  State<_NotesChatScreen> createState() => _ChatScreenState();
}

class _KanbanMoveSnapshot {
  _KanbanMoveSnapshot(Entry entry)
      : entry = entry,
        boardId = entry.boardId,
        done = (entry.items ?? const <TodoItem>[])
            .map((item) => item.done)
            .toList(),
        dueAt = entry.dueAt;

  final Entry entry;
  final String? boardId;
  final List<bool> done;
  final int? dueAt;

  void restore() {
    entry.boardId = boardId;
    final items = entry.items;
    if (items != null && items.length == done.length) {
      for (var i = 0; i < items.length; i++) {
        items[i].done = done[i];
      }
    }
    entry.dueAt = dueAt;
    entry.updatedAt = DateTime.now().millisecondsSinceEpoch;
  }
}

class _ChatScreenState extends State<_NotesChatScreen> {
  final _text = TextEditingController();
  final _editText = TextEditingController();
  final _searchCtrl = TextEditingController();
  final _listCtrl = ScrollController();
  bool _searching = false;
  String _searchQuery = '';
  final Set<String> _selectedIds = {};
  bool get _selecting => _selectedIds.isNotEmpty;
  final _imagePicker = ImagePicker();
  final _audioPlayer = AudioPlayer();
  final _recorder = AudioRecorder();

  String? _editingId;
  String? _highlightId;
  String? _playingId;
  String? _pendingImagePath;
  // Kanban: currently selected column tab (boardId). Null = first column.
  String? _boardTab;
  bool _deepLinkBoardPrepared = false;
  bool _recording = false;
  bool _recLocked = false;
  bool _finishing = false;
  int _recordSec = 0;
  double _dragDx = 0;
  double _dragDy = 0;
  final List<double> _recLevels = [];
  Timer? _recordTimer;
  StreamSubscription<Amplitude>? _ampSub;
  Duration _playPos = Duration.zero;
  Duration? _playDur;

  // ── Мини-ИИ голос→текст (локально) ──
  bool _dictating = false;
  bool _locked = false;
  String _dictationText = '';
  final Map<String, String> _transcribed = {};
  final Map<String, bool> _transcribing = {};
  final Map<String, int> _transcribeProgress = {};

  Chat? get _chatOrNull => widget.model.state.chatById(widget.chatId);
  Chat get _chat => _chatOrNull!;
  Palette get p => widget.model.p;

  bool get _isKanban => _chatOrNull?.isKanban ?? false;
  bool get _isTaskLike =>
      _chatOrNull?.kind == 'tasks' || _chatOrNull?.kind == 'kanban';

  List<BoardColumn> _boards() {
    final c = _chatOrNull;
    if (c == null) return const [];
    return c.effectiveBoard(widget.model.tr);
  }

  String? _currentBoardId() {
    final boards = _boards();
    if (boards.isEmpty) return null;
    if (_boardTab != null && boards.any((b) => b.id == _boardTab)) {
      return _boardTab;
    }
    return boards.first.id;
  }

  void _ensureBoardTab() {
    final c = _chatOrNull;
    if (c == null || !c.isKanban) return;
    c.ensureBoard(widget.model.tr);
    final boards = c.effectiveBoard(widget.model.tr);
    if (boards.isEmpty) return;
    if (_boardTab == null || !boards.any((b) => b.id == _boardTab)) {
      _boardTab = boards.first.id;
    }
  }

  void _prepareBoardForTarget() {
    if (_deepLinkBoardPrepared || !_isKanban) return;
    final targetId = widget.scrollToEntryId;
    if (targetId == null) {
      _deepLinkBoardPrepared = true;
      return;
    }
    for (final entry in widget.model.state.entries) {
      if (entry.id != targetId || entry.chatId != widget.chatId) continue;
      _boardTab = resolvedBoardId(entry, _chat, widget.model.tr);
      break;
    }
    _deepLinkBoardPrepared = true;
  }

  /// Board id for newly created cards: current tab in kanban, null otherwise.
  /// Null means "first column" for legacy/migration paths.
  String? _newBoardId() {
    if (!_isKanban) return null;
    _ensureBoardTab();
    return _currentBoardId();
  }

  /// Cached media path / link preview futures — a FutureBuilder that
  /// re-creates its future on every build restarts the work each time.
  final Map<String, Future<String>> _pathFutures = {};
  final Map<String, Future<LinkPreviewData?>> _previewFutures = {};
  final Map<String, GestureRecognizer> _recognizers = {};

  Future<String> _pathOf(String media) =>
      _pathFutures.putIfAbsent(media, () => MediaStore().pathOf(media));

  Future<LinkPreviewData?> _previewFor(String url) =>
      _previewFutures.putIfAbsent(url, () => LinkPreview.fetch(url));

  String? _tagQuery;

  void _updateTagQuery() {
    final txt = _text.text;
    final sel = _text.selection.baseOffset;
    if (sel < 0 || txt.isEmpty) {
      _tagQuery = null;
      return;
    }
    final before = txt.substring(0, sel);
    final m = RegExp(r'#([\wа-яёіїєґА-ЯЁІЇЄҐ]*)$').firstMatch(before);
    if (m != null) {
      _tagQuery = m.group(1)!.toLowerCase();
    } else {
      _tagQuery = null;
    }
  }

  @override
  void initState() {
    super.initState();
    final chat = _chatOrNull;
    _locked = chat != null &&
        ChatLock.isLocked(widget.chatId, chat.folderId) &&
        !ChatLock.isSessionUnlocked(widget.chatId, chat.folderId);
    widget.model.addListener(_onModel);
    _highlightId = widget.highlightEntryId;
    _prepareBoardForTarget();
    _loadDraft();
    _text.addListener(_saveDraft);
    _text.addListener(_updateTagQuery);
    _audioPlayer.onPlayerStateChanged.listen((s) {
      if (s == PlayerState.completed && _playingId != null) {
        _playingId = null;
        _playPos = Duration.zero;
        _playDur = null;
        if (mounted) setState(() {});
      }
    });
    _audioPlayer.onPositionChanged.listen((pos) {
      if (mounted && _playingId != null) setState(() => _playPos = pos);
    });
    _audioPlayer.onDurationChanged.listen((d) {
      if (d > Duration.zero) _playDur = d;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.scrollToEntryId == null) _scrollToBottom(animate: false);
      _scrollToTarget();
    });
    if (chat != null && chat.rssUrl != null && chat.rssUrl!.isNotEmpty) {
      RssService.fetchForChat(chat, widget.model.state).then((_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void didUpdateWidget(covariant _NotesChatScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chatId == widget.chatId &&
        oldWidget.scrollToEntryId == widget.scrollToEntryId) {
      return;
    }
    _deepLinkBoardPrepared = false;
    _prepareBoardForTarget();
    if (widget.scrollToEntryId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToTarget());
    }
  }

  @override
  void dispose() {
    widget.model.removeListener(_onModel);
    _text.removeListener(_saveDraft);
    if (_draftTimer != null) _flushDraft();
    _text.removeListener(_updateTagQuery);
    _text.dispose();
    _editText.dispose();
    _searchCtrl.dispose();
    _listCtrl.dispose();
    _audioPlayer.dispose();
    // Disposing a recorder that was never started throws on Android; the
    // screen can be closed without recording, so ignore that plugin error.
    _recorder.dispose().catchError((_) {});
    _recordTimer?.cancel();
    _ampSub?.cancel();
    if (_dictating) SpeechService.cancel();
    for (final r in _recognizers.values) {
      r.dispose();
    }
    super.dispose();
  }

  /// Pins the reversed list to its offset-0 edge == visual bottom, so newly
  /// sent messages are always visible appearing from the bottom.
  void _scrollToBottom({bool animate = true}) {
    if (!_listCtrl.hasClients) return;
    if (animate) {
      _listCtrl.animateTo(
        0,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    } else {
      _listCtrl.jumpTo(0);
    }
  }

  void _onModel() {
    if (mounted) setState(() {});
  }

  // ---- drafts ----

  String get _draftKey => 'tn-draft-${widget.chatId}';

  Future<void> _loadDraft() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final draft = prefs.getString(_draftKey);
      if (draft != null && draft.isNotEmpty && mounted) {
        _text.text = draft;
      }
    } catch (_) {}
  }

  Timer? _draftTimer;

  /// Every write rewrites the whole preferences file (all notes included),
  /// so typing only saves after a short pause and when the chat closes.
  void _saveDraft() {
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 500), _flushDraft);
  }

  void _flushDraft() {
    _draftTimer?.cancel();
    _draftTimer = null;
    final text = _text.text;
    SharedPreferences.getInstance().then((prefs) {
      if (text.isEmpty) {
        prefs.remove(_draftKey);
      } else {
        prefs.setString(_draftKey, text);
      }
    });
  }

  void _clearDraft() {
    _draftTimer?.cancel();
    _draftTimer = null;
    SharedPreferences.getInstance().then((prefs) => prefs.remove(_draftKey));
  }

  void _scrollToTarget() {
    final target = widget.scrollToEntryId;
    if (target == null) return;
    _jumpToEntry(target);
  }

  final Map<String, BuildContext> _bubbleContexts = {};

  /// Child index (in the newest-first `children` array incl. day pills) per
  /// entry id. Built for the WHOLE chat even though rows render lazily —
  /// needed to step toward far, not-yet-built rows on jump.
  final Map<String, int> _childIndices = {};

  /// Due chip: today shows only the time, other days a compact numeric date.
  String _fmtDue(int ms, String Function(String, [List<String>?]) tr) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    final now = DateTime.now();
    final today =
        d.year == now.year && d.month == now.month && d.day == now.day;
    String two(int v) => v.toString().padLeft(2, '0');
    final date = d.year == now.year
        ? '${d.day}.${two(d.month)}'
        : '${d.day}.${two(d.month)}.${d.year % 100}';
    return today ? fmtTime(ms) : '$date ${fmtTime(ms)}';
  }

  // ---------------- actions ----------------

  Future<void> _sendText() async {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    _text.clear();
    _clearDraft();
    final isTasksChat = _chat.kind == 'tasks';
    widget.model.state.entries.add(
      Entry(
        id: uid('e'),
        chatId: widget.chatId,
        type: isTasksChat ? 'todo' : 'text',
        ts: DateTime.now().millisecondsSinceEpoch,
        text: isTasksChat ? '' : text,
        items: isTasksChat ? [TodoItem(id: uid('t'), text: text)] : null,
        tags: extractTags(text),
        boardId: _newBoardId(),
      ),
    );
    HapticFeedback.lightImpact();
    if (mounted) setState(() {});
    widget.model.save();
  }

  /// Date/time/recurrence pipeline shared by attach-todo and long-press send.
  Future<
    ({
      int? dueAt,
      String? recurrence,
      List<int>? recurrenceDays,
      int? monthDay,
      int priority,
    })?
  >
  _pickTaskSchedule() async {
    if (!mounted) return null;
    final res = await showScheduleSheet(
      context,
      widget.model,
      showPriority: true,
      // A text note "with a date" is a reminder, so only tasks may skip it.
      allowNoDate: _isTaskLike,
    );
    if (res == null) return null;
    return (
      dueAt: res.dueAt,
      recurrence: res.recurrence,
      recurrenceDays: res.recurrenceDays,
      monthDay: res.monthDay,
      priority: res.priority,
    );
  }

  Future<void> _scheduleEntryReminder(Entry entry) async {
    final chat = _chatOrNull;
    if (chat == null || chat.isTrashed || !chat.notificationsEnabled) return;
    // Never arm the past (fires instantly) or a completed task.
    if (entry.dueAt == null) return;
    if (entry.dueAt! <= DateTime.now().millisecondsSinceEpoch) return;
    if (entry.isDone) return;
    await RemindersService.instance.requestPermissions();
    await RemindersService.instance.schedule(
      Reminder(id: entry.id, chatId: widget.chatId, when: entry.dueAt!),
      widget.model.tr('remind_title', [_chat.name]),
      widget.model.notifBodyFor(entry, chat),
      actionLabels: [
        widget.model.tr('notif_postpone'),
        widget.model.tr('notif_done'),
      ],
    );
  }

  /// Task-chat send: opens the schedule sheet (with a priority picker below
  /// the time presets) and creates the task with the chosen due time,
  /// recurrence and priority. In note chats it creates a text entry with a
  /// reminder (notification only, not shown in the widget).
  Future<void> _sendTextWithDate() async {
    final text = _text.text.trim();
    if (text.isEmpty || _pendingImagePath != null) return;
    HapticFeedback.mediumImpact();
    final sched = await _pickTaskSchedule();
    if (!mounted || sched == null) return;
    final isTaskLike = _isTaskLike;
    final entry = Entry(
      id: uid('e'),
      chatId: widget.chatId,
      type: isTaskLike ? 'todo' : 'text',
      ts: DateTime.now().millisecondsSinceEpoch,
      items: isTaskLike
          ? [TodoItem(id: uid('t'), text: text, priority: sched.priority)]
          : null,
      text: isTaskLike ? '' : text,
      tags: extractTags(text),
      dueAt: sched.dueAt,
      recurrence: sched.recurrence,
      recurrenceDays: sched.recurrenceDays == null
          ? null
          : List.of(sched.recurrenceDays!),
      monthDay: sched.monthDay,
      boardId: _newBoardId(),
    );
    widget.model.state.entries.add(entry);
    _text.clear();
    _clearDraft();
    if (mounted) setState(() {});
    await _scheduleEntryReminder(entry);
    widget.model.save();
  }

  /// Long-press send in tasks/kanban chats: open a list editor where several
  /// subtasks (parent + nested) can be typed at once, with optional
  /// date/priority. Creates one todo entry carrying that whole tree
  /// in the current kanban column.
  Future<void> _addSubtaskGroup() async {
    if (_pendingImagePath != null) return;
    HapticFeedback.mediumImpact();
    final draft = _text.text.trim();
    Entry? seed;
    if (draft.isNotEmpty) {
      seed = Entry(
        id: 'seed',
        chatId: widget.chatId,
        type: 'todo',
        ts: 0,
        items: [TodoItem(id: uid('t'), text: draft)],
      );
    }
    final res = await showTodoEditorDialog(context, widget.model, entry: seed);
    if (!mounted || res == null || res.items.isEmpty) return;
    final entry = Entry(
      id: uid('e'),
      chatId: widget.chatId,
      type: 'todo',
      ts: DateTime.now().millisecondsSinceEpoch,
      text: '',
      items: res.items,
      dueAt: res.schedule?.dueAt,
      recurrence: res.schedule?.recurrence,
      recurrenceDays: res.schedule?.recurrenceDays,
      monthDay: res.schedule?.monthDay,
      boardId: _newBoardId(),
    );
    if (res.schedule != null &&
        res.schedule!.priority != 0 &&
        entry.items!.isNotEmpty &&
        entry.items!.first.priority == 0) {
      entry.items!.first.priority = res.schedule!.priority;
    }
    widget.model.state.entries.add(entry);
    _text.clear();
    _clearDraft();
    if (mounted) setState(() {});
    await widget.model.save();
    await _scheduleEntryReminder(entry);
  }

  Future<void> _pickImage({bool camera = false}) async {
    try {
      final file = await _imagePicker.pickImage(
        source: camera ? ImageSource.camera : ImageSource.gallery,
      );
      if (file == null) return;
      HapticFeedback.lightImpact();
      setState(() => _pendingImagePath = file.path);
    } catch (_) {
      _toast(widget.model.tr('photo_error'), error: true);
    }
  }

  Future<void> _showAttachSheet(AppModel model) async {
    final p = model.p;
    final result = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: p.modalBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 36,
              height: 4,
              margin: const EdgeInsets.only(top: 10, bottom: 16),
              decoration: BoxDecoration(
                color: p.textFaint.withValues(alpha: .3),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            ListTile(
              leading: Icon(Icons.photo_outlined, color: p.accent),
              title: Text(
                model.tr('attach_photo'),
                style: TextStyle(color: p.text),
              ),
              onTap: () => Navigator.pop(ctx, 'photo'),
            ),
            if (Platform.isAndroid || Platform.isIOS)
              ListTile(
                leading: Icon(Icons.photo_camera_outlined, color: p.accent),
                title: Text(
                  model.tr('photo_take'),
                  style: TextStyle(color: p.text),
                ),
                onTap: () => Navigator.pop(ctx, 'photo_camera'),
              ),
            ListTile(
              leading: Icon(Icons.video_library_outlined, color: p.accent),
              title: Text(
                model.tr('video_gallery'),
                style: TextStyle(color: p.text),
              ),
              onTap: () => Navigator.pop(ctx, 'video'),
            ),
            if (Platform.isAndroid || Platform.isIOS)
              ListTile(
                leading: Icon(Icons.videocam_outlined, color: p.accent),
                title: Text(
                  model.tr('video_record'),
                  style: TextStyle(color: p.text),
                ),
                onTap: () => Navigator.pop(ctx, 'video_camera'),
              ),
            ListTile(
              leading: Icon(Icons.insert_drive_file_outlined, color: p.accent),
              title: Text(
                model.tr('attach_doc'),
                style: TextStyle(color: p.text),
              ),
              onTap: () => Navigator.pop(ctx, 'doc'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (result == 'photo') {
      await _pickImage();
    } else if (result == 'photo_camera') {
      await _pickImage(camera: true);
    } else if (result == 'video') {
      await _pickVideo(camera: false);
    } else if (result == 'video_camera') {
      await _pickVideo(camera: true);
    } else if (result == 'doc') {
      await _pickDocument();
    }
  }

  Future<void> _pickVideo({required bool camera}) async {
    try {
      final file = await _imagePicker.pickVideo(
        source: camera ? ImageSource.camera : ImageSource.gallery,
      );
      if (file == null) return;
      HapticFeedback.lightImpact();
      final size = await File(file.path).length();
      final stored = await MediaStore().saveFile(file.path, 'vid');
      final entry = Entry(
        id: uid('e'),
        chatId: widget.chatId,
        type: 'video',
        ts: DateTime.now().millisecondsSinceEpoch,
        media: stored,
        mediaName: file.name,
        mediaSize: _fmtDocSize(size),
        boardId: _newBoardId(),
      );
      widget.model.state.entries.add(entry);
      if (mounted) setState(() {});
      await widget.model.save();
    } catch (_) {
      if (mounted) _toast(widget.model.tr('video_error'), error: true);
    }
  }

  Future<void> _pickDocument() async {
    try {
      final file = await openFile(
        acceptedTypeGroups: [
          XTypeGroup(
            label: 'documents',
            extensions: [
              'pdf',
              'txt',
              'doc',
              'docx',
              'xls',
              'xlsx',
              'csv',
              'json',
              'xml',
              'html',
              'md',
              'zip',
              'rar',
            ],
          ),
        ],
      );
      if (file == null) return;
      HapticFeedback.lightImpact();
      // Save to media store and create doc entry directly.
      final stored = await MediaStore().saveFile(file.path, 'file');
      final size = await File(file.path).length();
      final name = file.name;
      final entry = Entry(
        id: uid('e'),
        chatId: widget.chatId,
        type: 'doc',
        ts: DateTime.now().millisecondsSinceEpoch,
        media: stored,
        mediaName: name,
        mediaSize: _fmtDocSize(size),
        boardId: _newBoardId(),
      );
      widget.model.state.entries.add(entry);
      if (mounted) setState(() {});
      widget.model.save();
    } catch (_) {
      _toast(widget.model.tr('cant_open_file'), error: true);
    }
  }

  String _fmtDocSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1048576) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / 1048576).toStringAsFixed(1)} MB';
  }

  Future<void> _sendPendingImage() async {
    final tmp = _pendingImagePath;
    if (tmp == null) return;
    final caption = _text.text.trim();
    _text.clear();
    _clearDraft();
    setState(() => _pendingImagePath = null);
    try {
      final store = MediaStore();
      final name = await store.quickCopy(tmp);
      widget.model.state.entries.add(
        Entry(
          id: uid('e'),
          chatId: widget.chatId,
          type: 'image',
          ts: DateTime.now().millisecondsSinceEpoch,
          text: caption,
          tags: extractTags(caption),
          media: name,
          mediaName: name,
          boardId: _newBoardId(),
        ),
      );
      HapticFeedback.lightImpact();
      if (mounted) setState(() {});
      widget.model.save();
      store.optimizeImage(name);
    } catch (_) {
      _toast(widget.model.tr('photo_error'), error: true);
    }
  }

  Future<void> _submitComposer() async {
    if (_pendingImagePath != null) {
      await _sendPendingImage();
      return;
    }
    if (_chat.kind == 'tasks') {
      await _sendTextWithDate();
      return;
    }
    await _sendText();
  }

  Future<void> _beginRecord() async {
    if (_recording || _finishing) return;
    try {
      final ok = await _recorder.hasPermission();
      if (!ok) {
        _toast(widget.model.tr('record_error'), error: true);
        return;
      }
      final tmp =
          '${Directory.systemTemp.path}${Platform.pathSeparator}${uid('rec')}.m4a';
      await _recorder.start(
        const RecordConfig(encoder: AudioEncoder.aacLc),
        path: tmp,
      );
      _recordSec = 0;
      _recLevels.clear();
      _dragDx = 0;
      _dragDy = 0;
      _recLocked = false;
      _finishing = false;
      _recording = true;
      _recordTimer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (mounted) setState(() => _recordSec++);
      });
      _ampSub?.cancel();
      _ampSub = _recorder
          .onAmplitudeChanged(const Duration(milliseconds: 100))
          .listen((a) {
            // dBFS: silence ≈ -60, loud ≈ 0
            final level = ((a.max + 60) / 60).clamp(0.05, 1.0);
            if (!mounted) return;
            setState(() {
              _recLevels.add(level);
              if (_recLevels.length > 60) _recLevels.removeAt(0);
            });
          });
      setState(() {});
    } catch (_) {
      _toast(widget.model.tr('record_error'), error: true);
    }
  }

  void _onRecDrag(LongPressMoveUpdateDetails d) {
    if (!_recording || _finishing) return;
    final offset = d.offsetFromOrigin;
    setState(() {
      _dragDx = offset.dx;
      _dragDy = offset.dy;
    });
    if (!_recLocked && offset.dy < -70) {
      setState(() {
        _recLocked = true;
        _dragDx = 0;
        _dragDy = 0;
      });
      HapticFeedback.mediumImpact();
      return;
    }
    if (!_recLocked && offset.dx < -70) {
      _finishRecord(send: false);
    }
  }

  void _endRecPress(LongPressEndDetails d) {
    if (!_recording || _finishing) return;
    if (_recLocked) return; // keep recording while locked
    _finishRecord(send: true);
  }

  List<int> _downsampleWaveform(List<double> levels, int target) {
    if (levels.isEmpty) return const <int>[];
    final out = <int>[];
    final step = levels.length / target;
    for (var i = 0; i < target; i++) {
      final start = (i * step).floor();
      var end = ((i + 1) * step).ceil();
      if (end <= start) end = start + 1;
      var peak = 0.0;
      for (var j = start; j < end && j < levels.length; j++) {
        if (levels[j] > peak) peak = levels[j];
      }
      out.add(((peak * 100).round()).clamp(6, 100));
    }
    return out;
  }

  Future<void> _finishRecord({required bool send}) async {
    if (!_recording || _finishing) return;
    _finishing = true;
    _recordTimer?.cancel();
    await _ampSub?.cancel();
    _ampSub = null;
    String? path;
    try {
      path = await _recorder.stop();
    } catch (_) {}
    final secs = _recordSec;
    final levels = List<double>.of(_recLevels);
    final wasLocked = _recLocked;
    _recording = false;
    _recLocked = false;
    _recLevels.clear();
    _dragDx = 0;
    _dragDy = 0;
    if (mounted) setState(() {});

    if (!send) {
      await _deleteTemp(path);
      _finishing = false;
      return;
    }
    if (path == null || path.isEmpty || secs < 1) {
      await _deleteTemp(path);
      _finishing = false;
      if (secs < 1 && wasLocked == false) {
        _toast(widget.model.tr('rec_too_short'));
      }
      return;
    }
    try {
      final name = await MediaStore().saveFile(path, 'audio');
      String? sizeLabel;
      try {
        sizeLabel = _fmtDocSize(await File(path).length());
      } catch (_) {}
      widget.model.state.entries.add(
        Entry(
          id: uid('e'),
          chatId: widget.chatId,
          type: 'audio',
          ts: DateTime.now().millisecondsSinceEpoch,
          media: name,
          duration: secs,
          mediaSize: sizeLabel,
          waveform: _downsampleWaveform(levels, 40),
          boardId: _newBoardId(),
        ),
      );
      await widget.model.save();
      if (mounted) setState(() {});
    } catch (_) {}
    await _deleteTemp(path);
    _finishing = false;
  }

  Future<void> _deleteTemp(String? path) async {
    if (path == null) return;
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  // ── Мини-ИИ: локальное распознавание речи → задачи/заметки ──
  Future<void> _startDictation() async {
    if (_dictating || _recording) return;
    HapticFeedback.mediumImpact();
    final locale = SpeechService.localeFor(widget.model.state.lang);
    final ok = await SpeechService.init();
    if (!ok) {
      if (mounted) _toast(widget.model.tr('ai_unavailable'));
      return;
    }
    setState(() {
      _dictating = true;
      _dictationText = '';
    });
    final started = await SpeechService.startListening(
      localeId: locale,
      onResult: (text, _) {
        if (!mounted) return;
        setState(() => _dictationText = text);
      },
      onError: () {
        // Nothing heard, or no offline language pack: do not sit in
        // "listening" for ever. Text already recognised stays on screen.
        if (!mounted || !_dictating || _dictationText.trim().isNotEmpty) return;
        setState(() => _dictating = false);
        _toast(widget.model.tr('transcribe_failed'));
      },
    );
    if (!started && mounted) {
      setState(() => _dictating = false);
      _toast(widget.model.tr('ai_unavailable'));
    }
  }

  Future<void> _stopDictation({bool save = true}) async {
    if (!_dictating) return;
    await SpeechService.stop();
    if (!mounted) return;
    final text = _dictationText.trim();
    setState(() => _dictating = false);
    if (!save || text.isEmpty) {
      setState(() => _dictationText = '');
      return;
    }
    // Сохраняем как задачу или заметку в зависимости от типа чата — локально.
    final isTasks = _isTaskLike;
    final entry = Entry(
      id: uid('e'),
      chatId: widget.chatId,
      type: isTasks ? 'todo' : 'text',
      ts: DateTime.now().millisecondsSinceEpoch,
      text: isTasks ? '' : text,
      items: isTasks ? [TodoItem(id: uid('t'), text: text)] : null,
      tags: extractTags(text),
      boardId: _newBoardId(),
    );
    widget.model.state.entries.add(entry);
    await widget.model.save();
    if (mounted) {
      setState(() => _dictationText = '');
      _scrollToBottom();
      _toast(
        isTasks
            ? widget.model.tr('todo_added', [_chat.name])
            : widget.model.tr('note_created'),
      );
    }
    HapticFeedback.lightImpact();
  }

  Future<void> _cancelDictation() async {
    if (!_dictating) return;
    await SpeechService.cancel();
    if (!mounted) return;
    setState(() {
      _dictating = false;
      _dictationText = '';
    });
  }

  // ── Расшифровка голосового сообщения (кнопка на пузыре) ──
  Future<void> _transcribeVoice(Entry entry) async {
    if (entry.media == null) return;
    if (_transcribing[entry.id] == true) return;
    setState(() {
      _transcribing[entry.id] = true;
      _transcribeProgress[entry.id] = 0;
    });
    try {
      // Первый раз модель base ~150MB качается — показываем что это локальный ИИ, телефоном обрабатывается
      final ready = await VoiceAi.isModelReady();
      if (!ready) {
        if (mounted)
          _toast(widget.model.tr('ai_model_download'));
        final ok = await VoiceAi.ensureModelDownloaded();
        if (!ok) {
          if (!mounted) return;
          setState(() {
            _transcribing[entry.id] = false;
            _transcribeProgress.remove(entry.id);
          });
          _toast(
            widget.model.tr('ai_model_missing'),
          );
          return;
        }
        if (mounted) _toast(widget.model.tr('ai_model_ready'));
      }
      final path = await _pathOf(entry.media!);
      final text = await VoiceAi.transcribeFile(
        path,
        appLang: widget.model.state.lang,
        onProgress: (p) {
          if (mounted) setState(() => _transcribeProgress[entry.id] = p);
        },
      );
      if (!mounted) return;
      if (text != null && text.trim().isNotEmpty) {
        setState(() {
          _transcribed[entry.id] = text.trim();
          _transcribing[entry.id] = false;
          _transcribeProgress.remove(entry.id);
        });
        // Сохраняем расшифровку прямо в тексте аудио-записи для истории.
        entry.text = text.trim();
        entry.updatedAt = DateTime.now().millisecondsSinceEpoch;
        await widget.model.save();
        if (mounted) setState(() {});
        final preview = text.trim().length > 30
            ? '${text.trim().substring(0, 30)}…'
            : text.trim();
        _toast('✓ $preview');
      } else {
        setState(() {
          _transcribing[entry.id] = false;
          _transcribeProgress.remove(entry.id);
        });
        if (mounted) _toast(widget.model.tr('transcribe_failed'));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _transcribing[entry.id] = false;
        _transcribeProgress.remove(entry.id);
      });
      _toast(widget.model.tr('ai_error', ['$e']));
    }
  }

  Future<void> _saveTranscribedAsTaskOrNote(String text) async {
    final t = text.trim();
    if (t.isEmpty) return;
    final isTasks = _isTaskLike;
    if (isTasks) {
      // Показать меню времени/важности как перед отправкой задачи (последний фикс сегодня)
      final sched = await showScheduleSheet(
        context,
        widget.model,
        showPriority: true,
        allowNoDate: true,
      );
      if (sched == null) {
        // Пользователь отменил — не создаём задачу, или создаём без времени? Пока не создаём
        return;
      }
      final entry = Entry(
        id: uid('e'),
        chatId: widget.chatId,
        type: 'todo',
        ts: DateTime.now().millisecondsSinceEpoch,
        text: '',
        items: [TodoItem(id: uid('t'), text: t, priority: sched.priority)],
        tags: extractTags(t),
        dueAt: sched.dueAt,
        recurrence: sched.recurrence,
        recurrenceDays: sched.recurrenceDays,
        monthDay: sched.monthDay,
        boardId: _newBoardId(),
      );
      widget.model.state.entries.add(entry);
      await widget.model.save();
      await _scheduleEntryReminder(entry);
      if (mounted) {
        setState(() {});
        _scrollToBottom();
        _toast(widget.model.tr('todo_added', [_chat.name]));
      }
      return;
    }
    // Для заметок — просто текст
    final entry = Entry(
      id: uid('e'),
      chatId: widget.chatId,
      type: 'text',
      ts: DateTime.now().millisecondsSinceEpoch,
      text: t,
      tags: extractTags(t),
      boardId: _newBoardId(),
    );
    widget.model.state.entries.add(entry);
    await widget.model.save();
    if (mounted) {
      setState(() {});
      _scrollToBottom();
      _toast(widget.model.tr('note_created'));
    }
  }

  Future<void> _playAudio(Entry entry) async {
    if (entry.media == null) return;
    final path = await _pathOf(entry.media!);
    if (!mounted) return;
    if (_playingId == entry.id) {
      await _audioPlayer.stop();
      setState(() {
        _playingId = null;
        _playPos = Duration.zero;
        _playDur = null;
      });
      return;
    }
    setState(() {
      _playingId = entry.id;
      _playPos = Duration.zero;
      _playDur = null;
    });
    await _audioPlayer.play(DeviceFileSource(path));
  }

  void _showImage(Entry entry) {
    if (entry.media == null) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FutureBuilder<String>(
          future: MediaStore().pathOf(entry.media!),
          builder: (ctx, snap) {
            if (!snap.hasData)
              return const Scaffold(
                backgroundColor: Colors.black,
                body: Center(child: CircularProgressIndicator()),
              );
            return Scaffold(
              backgroundColor: Colors.black,
              appBar: AppBar(
                backgroundColor: Colors.black,
                iconTheme: const IconThemeData(color: Colors.white),
                actions: [
                  IconButton(
                    icon: const Icon(Icons.share, color: Colors.white),
                    tooltip: widget.model.tr('share'),
                    onPressed: () => _shareEntry(entry),
                  ),
                  IconButton(
                    icon: const Icon(Icons.download, color: Colors.white),
                    tooltip: widget.model.tr('download'),
                    onPressed: () async {
                      await _downloadEntry(entry);
                    },
                  ),
                ],
              ),
              body: GestureDetector(
                onTap: () => Navigator.pop(ctx),
                child: Center(
                  child: InteractiveViewer(child: Image.file(File(snap.data!))),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _editChat() async {
    final result = await Navigator.push<Chat>(
      context,
      MaterialPageRoute(
        builder: (_) => ChatEditScreen(model: widget.model, chat: _chat),
      ),
    );
    if (result == null) return;
    await widget.model.save();
    if (mounted) setState(() {});
  }

  Future<void> _setReminder() async {
    final when = await showReminderPicker(context, widget.model);
    if (when == null) return;
    final r = Reminder(
      id: uid('rm'),
      chatId: widget.chatId,
      when: when.millisecondsSinceEpoch,
    );
     widget.model.state.reminders.add(r);
     await widget.model.save();
     if (!_chat.notificationsEnabled) return;
     await RemindersService.instance.requestPermissions();
    await RemindersService.instance.schedule(
      r,
      widget.model.tr('remind_title', [_chat.name]),
      widget.model.tr('remind_body'),
      // Same buttons as alarms rebuilt by rescheduleAlarms — a freshly set
      // reminder used to come without "postpone" / "done".
      actionLabels: [
        widget.model.tr('notif_postpone'),
        widget.model.tr('notif_done'),
      ],
    );
    _toast(widget.model.tr('remind_set'));
  }

  Future<void> _deleteChat() async {
    final ok = await showDeleteChatDialog(context, widget.model);
    if (ok != true) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final c in widget.model.state.chats.where(
      (c) => c.id == widget.chatId,
    )) {
      c.deletedAt = now;
    }
    for (final r in widget.model.state.reminders.toList()) {
      if (r.chatId == widget.chatId) {
        await RemindersService.instance.cancel(r);
        widget.model.state.reminders.remove(r);
      }
    }
    for (final e in widget.model.state.ownEntriesFor(widget.chatId)) {
      await RemindersService.instance.cancelById(stableHash(e.id));
    }
    await widget.model.save();
    await widget.model.rescheduleAlarms();
    if (mounted) Navigator.of(context).pop();
  }

  List<Entry> get _selectedEntries => widget.model.state.entries
      .where((e) => _selectedIds.contains(e.id))
      .toList();

  List<Entry> get _ownedSelectedEntries =>
      _selectedEntries.where((e) => e.chatId == widget.chatId).toList();

  void _toggleSelect(String id) {
    HapticFeedback.selectionClick();
    setState(() {
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
      } else {
        _selectedIds.add(id);
      }
    });
  }

  Future<void> _shareEntry(Entry e) async {
    try {
      await ShareService.shareEntry(e);
    } catch (_) {
      if (mounted) _toast(widget.model.tr('backup_error'), error: true);
    }
  }

  Future<void> _downloadEntry(Entry e) async {
    final path = await ShareService.downloadMedia(e);
    if (!mounted) return;
    if (path != null) {
      _toast(widget.model.tr('downloaded'));
    } else {
      _toast(widget.model.tr('download_error'), error: true);
    }
  }

  Future<void> _shareSelected() async {
    final entries = _selectedEntries;
    if (entries.isEmpty) return;
    try {
      await ShareService.shareEntries(entries);
    } catch (_) {
      if (mounted) _toast(widget.model.tr('backup_error'), error: true);
    }
  }

  Future<void> _copySelected() async {
    final entries = _selectedEntries;
    if (entries.isEmpty) return;
    final texts = entries
        .map((e) {
          if (e.type == 'todo') {
            return (e.items ?? const <TodoItem>[])
                .map((i) => '${i.done ? '☑' : '☐'} ${i.text}')
                .join('\n');
          }
          return e.text;
        })
        .where((t) => t.isNotEmpty)
        .join('\n\n');
    if (texts.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: texts));
    if (!mounted) return;
    _toast(widget.model.tr('copied'));
    setState(() => _selectedIds.clear());
  }

  Future<void> _forwardSelected() async {
    final entries = _selectedEntries;
    if (entries.isEmpty) return;
    final target = await showForwardDialog(context, widget.model);
    if (target == null) return;
    await _forwardEntries(entries, target);
  }

  Future<void> _deleteSelected() async {
    final entries = widget.model.state.entries
        .where((e) => _selectedIds.contains(e.id) && e.chatId == widget.chatId)
        .toList();
    if (entries.isEmpty) return;
    final ids = entries.map((e) => e.id).toSet();
    await UndoService.deleteEntries(
      widget.model,
      entries,
      ownerChatId: widget.chatId,
    );
    _selectedIds.removeAll(ids);
    if (mounted) {
      setState(() {});
      _showUndoBar(entries);
    }
  }

  /// Telegram-style "Deleted · UNDO" pill with a 5-second countdown ring.
  void _showUndoBar(List<Entry> entries) {
    UndoToast.show(
      context,
      message: widget.model.tr('deleted'),
      actionLabel: widget.model.tr('undo'),
      p: p,
      onUndo: () => UndoService.restoreEntries(widget.model, entries),
    );
  }

  Future<void> _onCtxAction(Entry entry, EntryAction action) async {
    if (entry.chatId != widget.chatId &&
        (action == EntryAction.schedTime ||
            action == EntryAction.edit ||
            action == EntryAction.pin ||
            action == EntryAction.boardMove ||
            action == EntryAction.skipOccurrence ||
            action == EntryAction.delete)) {
      return;
    }
    switch (action) {
      case EntryAction.schedTime:
        if (!mounted) return;
        await _editEntrySchedule(entry);
        break;
      case EntryAction.select:
        _toggleSelect(entry.id);
        HapticFeedback.selectionClick();
        break;
      case EntryAction.pin:
        entry.pinned = !entry.pinned;
        entry.updatedAt = DateTime.now().millisecondsSinceEpoch;
        await widget.model.save();
        if (mounted) setState(() {});
        break;
      case EntryAction.share:
        await _shareEntry(entry);
        break;
      case EntryAction.download:
        await _downloadEntry(entry);
        break;
      case EntryAction.copy:
        final text = entry.type == 'todo'
            ? (entry.items ?? const <TodoItem>[])
                  .map((i) => '${i.done ? '☑' : '☐'} ${i.text}')
                  .join('\n')
            : entry.text;
        await Clipboard.setData(ClipboardData(text: text));
        _toast(widget.model.tr('copied'));
        break;
      case EntryAction.edit:
        if (entry.type == 'todo') {
          final res = await showTodoEditorDialog(
            context,
            widget.model,
            entry: entry,
          );
          if (res == null) return;
          entry.items = res.items;
          // Обновляем срок/повтор/важность из меню с часами.
          if (res.schedule != null) {
            entry.dueAt = res.schedule!.dueAt;
            entry.recurrence = res.schedule!.recurrence;
            entry.recurrenceDays = res.schedule!.recurrenceDays == null
                ? null
                : List<int>.of(res.schedule!.recurrenceDays!);
            entry.monthDay = res.schedule!.monthDay;
            // если приоритет выбран в шапке — синхронизируем у корневых задач, у которых 0.
            final pr = res.schedule!.priority;
            if (pr != 0) {
              for (final it in entry.items ?? const <TodoItem>[]) {
                if (it.parentId == null && it.priority == 0) it.priority = pr;
              }
            }
          } else {
            // Часы сброшены — чистим срок.
            entry.dueAt = null;
            entry.recurrence = null;
            entry.recurrenceDays = null;
            entry.monthDay = null;
          }
          entry.editedAt = DateTime.now().millisecondsSinceEpoch;
          entry.updatedAt = DateTime.now().millisecondsSinceEpoch;
          await widget.model.save();
          await widget.model.rescheduleAlarms();
          if (mounted) setState(() {});
        } else {
          _editText.text = entry.text;
          setState(() => _editingId = entry.id);
        }
        break;
      case EntryAction.forward:
        final target = await showForwardDialog(context, widget.model);
        if (target == null || target.id == widget.chatId) return;
        await _forwardEntries([entry], target);
        break;
      case EntryAction.boardMove:
        await _pickAndMoveBoard(entry);
        break;
      case EntryAction.skipOccurrence:
        final prevDue = entry.dueAt;
        final prevDone = {
          for (final i in entry.items ?? const <TodoItem>[]) i.id: i.done,
        };
        final next = skipRecurringOccurrence(entry, DateTime.now());
        if (next == null) return;
        widget.model.dropEntrySnooze(entry);
        await widget.model.save();
        await widget.model.rescheduleAlarms();
        if (!mounted) return;
        setState(() {});
        final tr = widget.model.tr;
        UndoToast.show(
          context,
          message: tr('skipped_to', ['${fmtDay(next, tr)} ${fmtTime(next)}']),
          actionLabel: tr('undo'),
          p: p,
          icon: Icons.skip_next_rounded,
          iconColor: p.accent,
          onUndo: () {
            entry.dueAt = prevDue;
            for (final i in entry.items ?? const <TodoItem>[]) {
              i.done = prevDone[i.id] ?? i.done;
            }
            entry.updatedAt = DateTime.now().millisecondsSinceEpoch;
            unawaited(() async {
              await widget.model.save();
              await widget.model.rescheduleAlarms();
              if (mounted) setState(() {});
            }());
          },
        );
        break;
      case EntryAction.delete:
        final deleted = List<Entry>.of([entry]);
        await UndoService.deleteEntries(widget.model, [
          entry,
        ], ownerChatId: widget.chatId);
        if (mounted) setState(() {});
        if (mounted) _showUndoBar(deleted);
        break;
    }
  }

  /// Kanban: "…" picker → move to any column (backwards allowed here).
  Future<void> _pickAndMoveBoard(Entry entry) async {
    if (!_isKanban || !mounted) return;
    final targetId = await showBoardMoveSheet(
      context,
      widget.model,
      _chat,
      entry,
    );
    if (targetId == null) return;
    await _moveKanbanEntry(entry, targetId);
  }

  BoardColumn? _findBoard(String id) {
    for (final board in _boards()) {
      if (board.id == id) return board;
    }
    return null;
  }

  _KanbanMoveSnapshot? _stageKanbanMove(Entry entry, String targetId) {
    final chat = _chatOrNull;
    if (chat == null || !chat.isKanban || entry.chatId != widget.chatId) {
      return null;
    }
    final target = _findBoard(targetId);
    if (target == null) return null;
    final prevBoard = resolvedBoardId(entry, chat, widget.model.tr);
    if (prevBoard == target.id) return null;
    final snapshot = _KanbanMoveSnapshot(entry);
    moveEntryToBoard(entry, chat, target.id, widget.model.tr);
    return snapshot;
  }

  /// Returns the recurring entries whose overdue (past-day) occurrence was
  /// just closed and that reopened for today / the next task day.
  Future<List<Entry>> _runTaskPipeline(
    List<Entry> entries, {
    bool rollRecurring = true,
  }) async {
    final reopened = <Entry>[];
    if (entries.isEmpty) return reopened;
    if (rollRecurring) {
      final now = DateTime.now();
      for (final entry in entries) {
        if (entry.recurrence != null && snapCompletedRecurring(entry, now)) {
          reopened.add(entry);
        }
        if (entry.isDone || reopened.contains(entry)) {
          widget.model.dropEntrySnooze(entry);
        }
      }
      widget.model.rolloverRecurring();
    }
    await widget.model.save();
    await widget.model.rescheduleAlarms();
    return reopened;
  }

  Future<void> _restoreKanbanMoves(
    List<_KanbanMoveSnapshot> snapshots,
  ) async {
    if (snapshots.isEmpty) return;
    for (final snapshot in snapshots) {
      snapshot.restore();
    }
    await _runTaskPipeline(
      snapshots.map((s) => s.entry).toList(),
      rollRecurring: false,
    );
    if (mounted) setState(() {});
  }

  void _showKanbanUndo(
    List<_KanbanMoveSnapshot> snapshots,
    String targetId,
  ) {
    if (!mounted || snapshots.isEmpty) return;
    final tr = widget.model.tr;
    final targetName = _findBoard(targetId)?.name ?? targetId;
    UndoToast.show(
      context,
      message: tr('board_moved', [targetName]),
      actionLabel: tr('undo'),
      p: p,
      icon: Icons.drive_file_move_outline,
      iconColor: p.accent,
      onUndo: () => unawaited(_restoreKanbanMoves(snapshots)),
    );
  }

  Future<void> _moveKanbanEntry(Entry entry, String targetId) async {
    final snapshot = _stageKanbanMove(entry, targetId);
    if (snapshot == null) return;
    await _runTaskPipeline([entry]);
    if (!mounted) return;
    setState(() {
      if (_searching) _boardTab = targetId;
    });
    _showKanbanUndo([snapshot], targetId);
  }

  /// Swipe right: forward-only (idea → work → done). Last column = stop.
  Future<void> _moveKanbanForward(Entry entry) async {
    final chat = _chatOrNull;
    if (chat == null) return;
    final next = nextBoardId(entry, chat, widget.model.tr);
    if (next == null) {
      if (mounted) _toast(widget.model.tr('board_last'));
      return;
    }
    HapticFeedback.lightImpact();
    await _moveKanbanEntry(entry, next);
  }

  /// Bulk move from selection bar (kanban only).
  Future<void> _moveSelectedToBoard() async {
    final chat = _chatOrNull;
    if (chat == null || !chat.isKanban) return;
    final entries = _ownedSelectedEntries;
    if (entries.isEmpty) return;
    final targetId = await showBoardMoveSheet(
      context,
      widget.model,
      chat,
      entries.first,
    );
    if (targetId == null) return;
    final target = _findBoard(targetId);
    if (target == null) return;
    final snapshots = <_KanbanMoveSnapshot>[];
    final moved = <Entry>[];
    for (final entry in entries) {
      final snapshot = _stageKanbanMove(entry, target.id);
      if (snapshot == null) continue;
      snapshots.add(snapshot);
      moved.add(entry);
    }
    await _runTaskPipeline(moved);
    if (!mounted) return;
    setState(() => _selectedIds.clear());
    if (snapshots.isEmpty) {
      _toast(widget.model.tr('board_moved', [target.name]));
      return;
    }
    _showKanbanUndo(snapshots, target.id);
  }

  /// Forward with full field parity AND copy-on-forward media: the old
  /// copies silently dropped `monthDay`/`recurrenceDays` (breaking forwarded
  /// recurring tasks) and shared one media file between copies, so deleting
  /// either copy destroyed both.
  Future<void> _forwardEntries(List<Entry> list, Chat target) async {
    final store = MediaStore();
    for (final e in list) {
      final copy = e.copyForForward(target.id);
      if ((e.type == 'image' ||
              e.type == 'audio' ||
              e.type == 'video' ||
              e.type == 'doc') &&
          e.media != null) {
        final newName = await store.copyMedia(e.media!);
        if (newName != null) {
          copy
            ..media = newName
            ..mediaName = e.type == 'image' ? newName : e.mediaName;
        }
      }
      if (target.isKanban) {
        target.ensureBoard(widget.model.tr);
        final boards = target.effectiveBoard(widget.model.tr);
        // Forwarded cards land in the first column; Done auto-check only
        // applies to explicit moves, never to forwards.
        copy.boardId = boards.isEmpty ? null : boards.first.id;
      } else {
        copy.boardId = null;
      }
      widget.model.state.entries.add(copy);
    }
    await widget.model.save();
    if (mounted) {
      setState(() => _selectedIds.clear());
      _toast(widget.model.tr('forwarded_to', [target.name]));
    }
  }

  Future<void> _saveEdit(Entry entry) async {
    final text = _editText.text.trim();
    // A caption may be cleared; a text note may not become empty.
    if (text.isEmpty && entry.media == null) return;
    entry.text = text;
    entry.tags = extractTags(text);
    entry.editedAt = DateTime.now().millisecondsSinceEpoch;
    entry.updatedAt = DateTime.now().millisecondsSinceEpoch;
    _editingId = null;
    _editText.clear();
    await widget.model.save();
    if (mounted) setState(() {});
  }

  String _timeWithEdited(Entry e) {
    // Defensive: if ts is 0 (legacy/corrupted entry), show nothing.
    if (e.ts == 0) return '';
    final base = fmtTime(e.ts);
    if (e.isEdited) return '$base · ${widget.model.tr('edited')}';
    return base;
  }

  /// Tappable timestamp under every message: opens the unified schedule
  /// sheet (date + time + repeat presets) — in tasks and kanban chats.
  Widget _timeLabel(Entry e) {
    final label = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
      child: Text(
        _timeWithEdited(e),
        style: TextStyle(fontSize: 10.5, color: p.textFaint),
      ),
    );
    if (!_isTaskLike) return label;
    return InkWell(
      borderRadius: BorderRadius.circular(4),
      onTap: () => _editEntrySchedule(e),
      child: label,
    );
  }

  Future<void> _editEntrySchedule(Entry entry) async {
    if (entry.chatId != widget.chatId) return;
    final res = await showScheduleSheet(
      context,
      widget.model,
      initialDueAt: entry.dueAt,
      initialRecurrence: entry.recurrence,
      initialRecurrenceDays: entry.recurrenceDays,
      initialMonthDay: entry.monthDay,
      allowNoDate: entry.dueAt != null,
    );
    if (res == null) return;
    entry.dueAt = res.dueAt;
    entry.recurrence = res.recurrence;
    entry.recurrenceDays = res.recurrenceDays == null
        ? null
        : List.of(res.recurrenceDays!);
    entry.monthDay = res.monthDay;
    entry.updatedAt = DateTime.now().millisecondsSinceEpoch;
    widget.model.dropEntrySnooze(entry); // new time replaces a postpone
    await widget.model.save();
    await widget.model.rescheduleAlarms();
    if (mounted) {
      setState(() {});
      _toast(widget.model.tr('change_time_done'));
    }
  }

  void _toast(String msg, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        duration: const Duration(milliseconds: 2500),
        backgroundColor: error ? const Color(0xFF3A2020) : p.bgChat,
      ),
    );
  }

  // ---------------- pinned banner ----------------

  List<Entry> _pinnedEntries() =>
      widget.model.state.entries
          .where((e) => e.chatId == widget.chatId && e.pinned)
          .toList()
        ..sort((a, b) => b.ts.compareTo(a.ts));

  Widget _buildPinnedBanner() {
    final pinned = _pinnedEntries();
    if (pinned.isEmpty) return const SizedBox.shrink();
    return Material(
      color: p.accent.withValues(alpha: .08),
      child: InkWell(
        onTap: () => _showPinnedSheet(pinned),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Row(
            children: [
              Icon(Icons.push_pin, size: 16, color: p.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  widget.model.tr('pinned_count', [pinned.length.toString()]),
                  style: TextStyle(
                    fontSize: 13,
                    color: p.accent,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Icon(Icons.chevron_right, size: 18, color: p.accent),
            ],
          ),
        ),
      ),
    );
  }

  void _showPinnedSheet(List<Entry> pinned) {
    showModalBottomSheet(
      context: context,
      backgroundColor: p.bgChat,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: .4,
        minChildSize: .2,
        maxChildSize: .7,
        expand: false,
        builder: (ctx, scrollCtrl) => Column(
          children: [
            Container(
              margin: const EdgeInsets.only(top: 10),
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: p.textFaint.withValues(alpha: .3),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Icon(Icons.push_pin, size: 18, color: p.accent),
                  const SizedBox(width: 8),
                  Text(
                    widget.model.tr('pinned_count', [pinned.length.toString()]),
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: p.text,
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: p.bubbleBorder),
            Expanded(
              child: ListView.builder(
                controller: scrollCtrl,
                itemCount: pinned.length,
                itemBuilder: (_, i) {
                  final e = pinned[i];
                  final preview = e.type == 'todo'
                      ? (e.items?.map((t) => t.text).join(', ') ?? '')
                      : e.text;
                  return ListTile(
                    leading: Icon(
                      e.type == 'todo'
                          ? Icons.check_circle_outline
                          : Icons.article_outlined,
                      size: 20,
                      color: p.textSoft,
                    ),
                    title: Text(
                      preview,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, color: p.text),
                    ),
                    subtitle: Text(
                      _timeWithEdited(e),
                      style: TextStyle(fontSize: 11, color: p.textFaint),
                    ),
                    trailing: IconButton(
                      icon: Icon(Icons.close, size: 18, color: p.textSoft),
                      onPressed: () async {
                        e.pinned = false;
                        e.updatedAt = DateTime.now().millisecondsSinceEpoch;
                        await widget.model.save();
                        if (mounted) setState(() {});
                        if (ctx.mounted) {
                          final remaining = _pinnedEntries();
                          if (remaining.isEmpty) {
                            Navigator.pop(ctx);
                          } else {
                            Navigator.pop(ctx);
                            _showPinnedSheet(remaining);
                          }
                        }
                      },
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      _jumpToEntry(e.id);
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _flashHighlight(String entryId) {
    _highlightId = entryId;
    if (mounted) setState(() {});
    Future.delayed(const Duration(seconds: 3), () {
      if (mounted && _highlightId == entryId) {
        setState(() => _highlightId = null);
      }
    });
  }

  Future<bool> _revealBuilt(String entryId) async {
    final ctx = _bubbleContexts[entryId];
    if (ctx == null) return false;
    try {
      await Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeOut,
        alignment: .3,
      );
    } catch (_) {
      return false;
    }
    return true;
  }

  void _jumpToEntry(String entryId) {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // Fast path: the row is already built.
      if (await _revealBuilt(entryId)) {
        _flashHighlight(entryId);
        return;
      }
      // Far rows aren't built yet (lazy list) — step toward the known child
      // index, measuring real offsets of built rows to converge. In the
      // reversed list offset 0 is the newest child and grows with the index.
      final targetIdx = _childIndices[entryId];
      if (targetIdx == null || !_listCtrl.hasClients) return;
      for (var attempt = 0; attempt < 8; attempt++) {
        if (!mounted || !_listCtrl.hasClients) return;
        if (await _revealBuilt(entryId)) {
          _flashHighlight(entryId);
          return;
        }
        final samples = <int, double>{};
        for (final kv in _bubbleContexts.entries) {
          final idx = _childIndices[kv.key];
          if (idx == null) continue;
          try {
            final ro = kv.value.findRenderObject();
            final vp = ro != null ? RenderAbstractViewport.of(ro) : null;
            if (ro == null || vp == null) continue;
            samples[idx] = vp.getOffsetToReveal(ro, 0.0).offset;
          } catch (_) {}
          if (samples.length > 60) break;
        }
        if (samples.length < 2) return;
        var i0 = samples.keys.first;
        var i1 = samples.keys.first;
        for (final k in samples.keys) {
          if (k < i0) i0 = k;
          if (k > i1) i1 = k;
        }
        var avg = 140.0;
        if (i1 != i0) {
          avg = ((samples[i1]! - samples[i0]!).abs() / (i1 - i0)).clamp(
            40.0,
            3000.0,
          );
        }
        final refIdx = (targetIdx - i0).abs() < (targetIdx - i1).abs()
            ? i0
            : i1;
        final est = samples[refIdx]! + (targetIdx - refIdx) * avg;
        final max = _listCtrl.position.maxScrollExtent;
        if (max <= 0) return;
        _listCtrl.jumpTo(est.clamp(0.0, max));
        await Future.delayed(const Duration(milliseconds: 120));
        if (!mounted) return;
        await Future.delayed(Duration.zero);
      }
      if (await _revealBuilt(entryId)) _flashHighlight(entryId);
    });
  }

  /// Long-press on a day pill → month calendar with dots on days that have
  /// (visible) notes; tap a dotted day to jump straight to it.
  Future<void> _showDayPicker(
    DateTime initialMonth,
    List<Entry> visible,
  ) async {
    DateTime dayStartOf(int ts) {
      final d = DateTime.fromMillisecondsSinceEpoch(ts);
      return DateTime(d.year, d.month, d.day);
    }

    final counts = <DateTime, int>{};
    for (final e in visible) {
      final d = dayStartOf(e.ts);
      counts[d] = (counts[d] ?? 0) + 1;
    }
    if (counts.isEmpty) return;
    var cursor = DateTime(initialMonth.year, initialMonth.month);
    final today = DateTime.now();
    final todayStart = DateTime(today.year, today.month, today.day);

    final picked = await showModalBottomSheet<DateTime>(
      context: context,
      backgroundColor: p.modalBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final tr = widget.model.tr;
          final leading = DateTime(cursor.year, cursor.month).weekday - 1;
          final weekDays = tr('weekdays_short').split(' ');
          Widget dayCell(DateTime day, {required bool inMonth}) {
            final count = counts[day] ?? 0;
            final isToday = day == todayStart;
            final enabled = inMonth && count > 0;
            return InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: enabled ? () => Navigator.pop(ctx, day) : null,
              child: Container(
                height: 44,
                decoration: BoxDecoration(
                  color: isToday && inMonth
                      ? p.accent.withValues(alpha: .14)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  border: isToday && inMonth
                      ? Border.all(color: p.accent, width: 1.2)
                      : null,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      '${day.day}',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: isToday ? FontWeight.w700 : FontWeight.w500,
                        color: !inMonth
                            ? p.textFaint.withValues(alpha: .35)
                            : count > 0
                            ? p.text
                            : p.textFaint.withValues(alpha: .55),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Container(
                      width: 5,
                      height: 5,
                      decoration: BoxDecoration(
                        color: count > 0 && inMonth
                            ? p.accent
                            : Colors.transparent,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }

          final cells = <Widget>[];
          final firstVisible = DateTime(
            cursor.year,
            cursor.month,
          ).subtract(Duration(days: leading));
          for (var i = 0; i < 42; i++) {
            final day = DateTime(
              firstVisible.year,
              firstVisible.month,
              firstVisible.day + i,
            );
            cells.add(dayCell(day, inMonth: day.month == cursor.month));
          }
          // Drop trailing empty weeks for compactness.
          while (cells.length > 35 &&
              cells.sublist(35).every((w) => (w as InkWell).onTap == null)) {
            cells.removeRange(35, 42);
          }

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: p.divider,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      IconButton(
                        icon: Icon(Icons.chevron_left, color: p.textSoft),
                        onPressed: () => setSheet(
                          () =>
                              cursor = DateTime(cursor.year, cursor.month - 1),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          '${tr('month_${cursor.month}')} ${cursor.year}',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: p.text,
                          ),
                        ),
                      ),
                      IconButton(
                        icon: Icon(Icons.chevron_right, color: p.textSoft),
                        onPressed: () => setSheet(
                          () =>
                              cursor = DateTime(cursor.year, cursor.month + 1),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      for (var i = 0; i < 7 && i < weekDays.length; i++)
                        Expanded(
                          child: Center(
                            child: Text(
                              weekDays[i],
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: p.textFaint,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  GridView.count(
                    crossAxisCount: 7,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    childAspectRatio: 0.92,
                    children: cells,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (picked == null || !mounted) return;
    Entry? target;
    for (final e in visible) {
      if (dayStartOf(e.ts) == picked) {
        target = e;
        break;
      }
    }
    if (target != null) _jumpToEntry(target.id);
  }

  // ---------------- build ----------------

  @override
  Widget build(BuildContext context) {
    final chat = _chatOrNull;
    if (_locked && chat != null) {
      return LockScreen(
        tr: widget.model.tr,
        onUnlocked: () async {
          ChatLock.markSessionUnlocked(widget.chatId, chat.folderId);
          if (mounted) setState(() => _locked = false);
        },
      );
    }
    final model = widget.model;

    // The chat can disappear while this screen is open (trash purge, sync).
    if (chat == null) {
      return Scaffold(
        backgroundColor: p.bg,
        body: Center(
          child: Text(
            model.tr('chat_deleted'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13.5, color: p.textFaint),
          ),
        ),
      );
    }

    return PopScope(
      canPop: !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selecting) {
          setState(() => _selectedIds.clear());
        }
      },
      child: Scaffold(
        backgroundColor: p.bg,
        body: SafeArea(
          child: Stack(
            children: [
              Column(
                children: [
                  _buildTopbar(chat),
                  if (chat.isKanban) _buildBoardTabs(chat),
                  _buildPinnedBanner(),
                  Expanded(child: _buildMessages(model)),
                  _buildComposer(),
                ],
              ),
              if (_recording)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: _buildRecordingPanel(),
                ),
              if (_dictating)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: _buildDictationPanel(),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopbar(Chat chat) {
    if (_selecting) {
      final matches = _selectedEntries;
      final ownedMatches = _ownedSelectedEntries;
      final one = matches.length == 1 && ownedMatches.length == 1
          ? ownedMatches.first
          : null;
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        color: p.accent.withValues(alpha: .12),
        child: Row(
          children: [
            IconButton(
              icon: Icon(Icons.close, color: p.accent),
              onPressed: () => setState(() => _selectedIds.clear()),
            ),
            Text(
              widget.model.tr('selected', ['${_selectedIds.length}']),
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: p.accent,
              ),
            ),
            const Spacer(),
            PopupMenuButton<String>(
              icon: Icon(Icons.more_vert, color: p.accent),
              tooltip: 'menu',
              color: p.modalBg,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              onSelected: (v) async {
                if (v == 'time' && one != null) {
                  // Leave selection mode first — otherwise the checkboxes
                  // and highlight stay around the editor.
                  if (mounted) setState(() => _selectedIds.clear());
                  await _onCtxAction(one, EntryAction.schedTime);
                } else if (v == 'edit' && one != null) {
                  if (mounted) setState(() => _selectedIds.clear());
                  await _onCtxAction(one, EntryAction.edit);
                } else if (v == 'move' && _isKanban) {
                  await _moveSelectedToBoard();
                } else if (v == 'pin') {
                  for (final e in ownedMatches) {
                    e.pinned = !e.pinned;
                    e.updatedAt = DateTime.now().millisecondsSinceEpoch;
                  }
                  await widget.model.save();
                  if (mounted) setState(() => _selectedIds.clear());
                } else if (v == 'copy') {
                  await _copySelected();
                } else if (v == 'forward') {
                  await _forwardSelected();
                } else if (v == 'download' && one != null) {
                  if (mounted) setState(() => _selectedIds.clear());
                  await _downloadEntry(one);
                } else if (v == 'share') {
                  await _shareSelected();
                } else if (v == 'delete') {
                  await _deleteSelected();
                }
              },
              itemBuilder: (_) => [
                if (one?.media != null)
                  PopupMenuItem(
                    value: 'download',
                    height: 42,
                    child: Row(
                      children: [
                        Icon(Icons.download, size: 18, color: p.textSoft),
                        const SizedBox(width: 10),
                        Text(
                          widget.model.tr('download'),
                          style: TextStyle(fontSize: 14, color: p.text),
                        ),
                      ],
                    ),
                  ),
                if (_isKanban && ownedMatches.isNotEmpty)
                  PopupMenuItem(
                    value: 'move',
                    height: 42,
                    child: Row(
                      children: [
                        Icon(
                          Icons.swap_horiz_rounded,
                          size: 18,
                          color: p.accent,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          widget.model.tr('board_move_to'),
                          style: TextStyle(fontSize: 14, color: p.text),
                        ),
                      ],
                    ),
                  ),
                if (_isTaskLike)
                  PopupMenuItem(
                    value: 'time',
                    enabled: one != null,
                    height: 42,
                    child: Row(
                      children: [
                        Icon(
                          Icons.schedule_outlined,
                          size: 18,
                          color: one != null ? p.accent : p.textFaint,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          widget.model.tr('change_time'),
                          style: TextStyle(
                            fontSize: 14,
                            color: one != null ? p.text : p.textFaint,
                          ),
                        ),
                      ],
                    ),
                  ),
                PopupMenuItem(
                  value: 'edit',
                  enabled:
                      one != null && one.isTextEditable,
                  height: 42,
                  child: Row(
                    children: [
                      Icon(
                        Icons.edit,
                        size: 18,
                        color:
                            one != null && one.isTextEditable
                            ? p.textSoft
                            : p.textFaint,
                      ),
                      const SizedBox(width: 10),
                      Text(
                        widget.model.tr(
                          one?.media != null
                              ? 'edit_caption'
                              : 'edit',
                        ),
                        style: TextStyle(
                          fontSize: 14,
                          color:
                              one != null && one.isTextEditable
                              ? p.text
                              : p.textFaint,
                        ),
                      ),
                    ],
                  ),
                ),
                if (ownedMatches.isNotEmpty)
                  PopupMenuItem(
                    value: 'pin',
                    height: 42,
                    child: Row(
                      children: [
                        Icon(
                          Icons.push_pin_outlined,
                          size: 18,
                          color: p.accent,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          widget.model.tr('pin'),
                          style: TextStyle(fontSize: 14, color: p.text),
                        ),
                      ],
                    ),
                  ),
                const PopupMenuDivider(),
                PopupMenuItem(
                  value: 'copy',
                  height: 42,
                  child: Row(
                    children: [
                      Icon(Icons.copy, size: 18, color: p.textSoft),
                      const SizedBox(width: 10),
                      Text(
                        widget.model.tr('copy'),
                        style: TextStyle(fontSize: 14, color: p.text),
                      ),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 'forward',
                  height: 42,
                  child: Row(
                    children: [
                      Icon(Icons.forward, size: 18, color: p.textSoft),
                      const SizedBox(width: 10),
                      Text(
                        widget.model.tr('forward'),
                        style: TextStyle(fontSize: 14, color: p.text),
                      ),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 'share',
                  height: 42,
                  child: Row(
                    children: [
                      Icon(Icons.share, size: 18, color: p.textSoft),
                      const SizedBox(width: 10),
                      Text(
                        widget.model.tr('share'),
                        style: TextStyle(fontSize: 14, color: p.text),
                      ),
                    ],
                  ),
                ),
                if (ownedMatches.isNotEmpty)
                  PopupMenuItem(
                    value: 'delete',
                    height: 42,
                    child: Row(
                      children: [
                        Icon(Icons.delete_outline, size: 18, color: p.danger),
                        const SizedBox(width: 10),
                        Text(
                          widget.model.tr('delete'),
                          style: TextStyle(fontSize: 14, color: p.danger),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      );
    }
    if (_searching) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        color: p.bgList,
        child: Row(
          children: [
            IconButton(
              icon: Icon(Icons.arrow_back, color: p.textSoft),
              onPressed: () => setState(() {
                _searching = false;
                _searchCtrl.clear();
                _searchQuery = '';
              }),
            ),
            Expanded(
              child: TextField(
                controller: _searchCtrl,
                autofocus: true,
                onChanged: (v) =>
                    setState(() => _searchQuery = v.trim().toLowerCase()),
                style: TextStyle(color: p.text, fontSize: 14),
                decoration: InputDecoration(
                  hintText: widget.model.tr('search'),
                  hintStyle: TextStyle(color: p.textFaint),
                  border: InputBorder.none,
                  isDense: true,
                ),
              ),
            ),
            IconButton(
              icon: Icon(Icons.close, color: p.textSoft),
              onPressed: () => setState(() {
                _searching = false;
                _searchCtrl.clear();
                _searchQuery = '';
              }),
            ),
          ],
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      color: p.bgList,
      child: Row(
        children: [
          IconButton(
            icon: Icon(Icons.arrow_back, color: p.textSoft),
            onPressed: () => Navigator.of(context).pop(),
          ),
          GestureDetector(
            onTap: _editChat,
            child: Row(
              children: [
                ChatAvatar(chat: chat, size: 38, iconSize: 18),
                const SizedBox(width: 10),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 170,
                      child: Text(
                        chat.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w600,
                          color: p.text,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const Spacer(),
          PopupMenuButton<ChatTopAction>(
            icon: Icon(Icons.more_vert, color: p.textSoft),
            color: p.modalBg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            onSelected: (v) async {
              switch (v) {
                case ChatTopAction.search:
                  setState(() => _searching = true);
                  break;
                case ChatTopAction.export:
                  await ShareService.exportChatMarkdown(
                    _chat.name,
                    widget.model.state.entriesFor(widget.chatId),
                  );
                  break;
                case ChatTopAction.edit:
                  await _editChat();
                  break;
                case ChatTopAction.delete:
                  await _deleteChat();
                  break;
                case ChatTopAction.boardManage:
                  _ensureBoardTab();
                  final changed = await showBoardManageSheet(
                    context,
                    widget.model,
                    _chat,
                  );
                  if (changed && mounted) setState(() {});
                  _ensureBoardTab();
                  if (mounted) setState(() {});
                  break;
                case ChatTopAction.toggleHide:
                  _chat.tasksHideDone = !_chat.tasksHideDone;
                  await widget.model.save();
                  if (mounted) setState(() {});
                  break;
                case ChatTopAction.toggleNotifications:
                  _chat.notificationsEnabled = !_chat.notificationsEnabled;
                  await widget.model.save();
                  await widget.model.rescheduleAlarms();
                  if (mounted) {
                    setState(() {});
                    _toast(
                      _chat.notificationsEnabled
                          ? widget.model.tr('notifications_on')
                          : widget.model.tr('notifications_off'),
                    );
                  }
                  break;
                case ChatTopAction.remind:
                  await _setReminder();
                  break;
                case ChatTopAction.lock:
                  if (!await AppLock.isEnabled()) {
                    if (mounted) _toast(widget.model.tr('lock_need_setup'));
                    break;
                  }
                  final lockNow = !ChatLock.isChatLocked(widget.chatId);
                  await ChatLock.setChat(widget.chatId, lockNow);
                  if (lockNow) {
                    ChatLock.markSessionUnlocked(
                      widget.chatId,
                      _chatOrNull?.folderId,
                    );
                  }
                  await widget.model.onLockChanged();
                  if (mounted) setState(() {});
                  break;
              }
            },
            itemBuilder: (ctx) => [
              PopupMenuItem(
                value: ChatTopAction.remind,
                child: Row(
                  children: [
                    Icon(Icons.alarm, size: 18, color: p.accent),
                    const SizedBox(width: 10),
                    Text(
                      widget.model.tr('remind'),
                      style: TextStyle(color: p.text),
                    ),
                  ],
                ),
              ),
              if (AppLock.supported)
                PopupMenuItem(
                  value: ChatTopAction.lock,
                  child: Row(
                    children: [
                      Icon(
                        ChatLock.isChatLocked(widget.chatId)
                            ? Icons.lock_rounded
                            : Icons.lock_open_rounded,
                        size: 18,
                        color: p.accent,
                      ),
                      const SizedBox(width: 10),
                      Text(
                        widget.model.tr(
                          ChatLock.isChatLocked(widget.chatId)
                              ? 'unlock_chat'
                              : 'lock_chat',
                        ),
                        style: TextStyle(color: p.text),
                      ),
                    ],
                  ),
                ),
              PopupMenuItem(
                value: ChatTopAction.search,
                child: Row(
                  children: [
                    Icon(Icons.search, size: 18, color: p.accent),
                    const SizedBox(width: 10),
                    Text(
                      widget.model.tr('search_in_chat'),
                      style: TextStyle(color: p.text),
                    ),
                  ],
                ),
              ),
              PopupMenuItem(
                value: ChatTopAction.export,
                child: Row(
                  children: [
                    Icon(Icons.ios_share, size: 18, color: p.textSoft),
                    const SizedBox(width: 10),
                    Text(
                      widget.model.tr('export_chat'),
                      style: TextStyle(color: p.text),
                    ),
                  ],
                ),
              ),
              PopupMenuItem(
                value: ChatTopAction.toggleNotifications,
                child: Row(
                  children: [
                    Icon(
                      _chat.notificationsEnabled
                          ? Icons.notifications
                          : Icons.notifications_off,
                      size: 18,
                      color: p.textSoft,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      _chat.notificationsEnabled
                          ? widget.model.tr('notifications_on')
                          : widget.model.tr('notifications_off'),
                      style: TextStyle(color: p.text),
                    ),
                  ],
                ),
              ),
              if (_chat.kind == 'tasks')
                PopupMenuItem(
                  value: ChatTopAction.toggleHide,
                  child: Row(
                    children: [
                      Icon(
                        _chat.tasksHideDone
                            ? Icons.visibility_off
                            : Icons.visibility,
                        size: 18,
                        color: p.textSoft,
                      ),
                      const SizedBox(width: 10),
                      Text(
                        _chat.tasksHideDone
                            ? widget.model.tr('show_done')
                            : widget.model.tr('hide_done'),
                        style: TextStyle(color: p.text),
                      ),
                    ],
                  ),
                ),
              if (_chat.isKanban)
                PopupMenuItem(
                  value: ChatTopAction.boardManage,
                  child: Row(
                    children: [
                      Icon(
                        Icons.view_column_outlined,
                        size: 18,
                        color: p.accent,
                      ),
                      const SizedBox(width: 10),
                      Text(
                        widget.model.tr('board_manage'),
                        style: TextStyle(color: p.text),
                      ),
                    ],
                  ),
                ),
              PopupMenuItem(
                value: ChatTopAction.edit,
                child: Row(
                  children: [
                    Icon(Icons.edit_outlined, size: 18, color: p.textSoft),
                    const SizedBox(width: 10),
                    Text(
                      widget.model.tr('edit_chat'),
                      style: TextStyle(color: p.text),
                    ),
                  ],
                ),
              ),
              PopupMenuItem(
                value: ChatTopAction.delete,
                child: Row(
                  children: [
                    Icon(Icons.delete_outline, size: 18, color: p.danger),
                    const SizedBox(width: 10),
                    Text(
                      widget.model.tr('delete'),
                      style: TextStyle(color: p.danger),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBoardTabs(Chat chat) {
    _ensureBoardTab();
    final boards = chat.effectiveBoard(widget.model.tr);
    final cur = _currentBoardId();
    final counts = <String, int>{for (final board in boards) board.id: 0};
    for (final entry in widget.model.state.entries.where(
      (entry) => entry.chatId == chat.id,
    )) {
      final id = resolvedBoardId(entry, chat, widget.model.tr);
      counts[id] = (counts[id] ?? 0) + 1;
    }
    return ColoredBox(
      color: p.bgList,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var i = 0; i < boards.length; i++)
                Padding(
                  padding: EdgeInsets.only(
                    right: i + 1 == boards.length ? 0 : TNSpacing.sm,
                  ),
                  child: Builder(
                    builder: (context) {
                      final selected = cur == boards[i].id;
                      return Material(
                        key: ValueKey('kanban-tab-${boards[i].id}'),
                        color: selected ? p.accent : p.bgChat,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(TNRadii.md),
                          side: BorderSide(
                            color: selected
                                ? p.accent
                                : p.divider.withValues(alpha: 0.6),
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(TNRadii.md),
                          onTap: () {
                            HapticFeedback.selectionClick();
                            setState(() => _boardTab = boards[i].id);
                          },
                          onLongPress: () async {
                            final changed = await showBoardManageSheet(
                              context,
                              widget.model,
                              chat,
                            );
                            if (changed && mounted) setState(() {});
                            _ensureBoardTab();
                            if (mounted) setState(() {});
                          },
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 44),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    boards[i].name,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: selected ? Colors.white : p.text,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: selected
                                          ? Colors.white.withValues(alpha: 0.22)
                                          : p.accent.withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(
                                        TNRadii.pill,
                                      ),
                                    ),
                                    child: Text(
                                      '${counts[boards[i].id] ?? 0}',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: selected
                                            ? Colors.white
                                            : p.accent,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMessages(AppModel model) {
    var entries = sortedEntriesFor(model.state, widget.chatId);
    final totalEntries = entries.length;
    if (_chat.kind == 'tasks' && _chat.tasksHideDone) {
      entries = entries.where((e) {
        if (e.type != 'todo') return true;
        final items = e.items ?? const <TodoItem>[];
        if (items.isEmpty) return true;
        return items.any((i) => !i.done);
      }).toList();
    }
    final isKanbanView = _chat.isKanban;
    if (isKanbanView) {
      _prepareBoardForTarget();
      _ensureBoardTab();
    }
    final searchingActive = _searching && _searchQuery.isNotEmpty;
    if (isKanbanView && !searchingActive) {
      final cur = _currentBoardId();
      final tr = model.tr;
      entries = entries
          .where((e) => resolvedBoardId(e, _chat, tr) == cur)
          .toList();
    }
    if (searchingActive) {
      final q = _searchQuery;
      entries = entries
          .where(
            (e) =>
                e.text.toLowerCase().contains(q) ||
                e.tags.any((t) => t.toLowerCase().contains(q)) ||
                (e.items?.any((i) => i.text.toLowerCase().contains(q)) ??
                    false),
          )
          .toList();
    }
    final tr = model.tr;
    _bubbleContexts.clear();

    if (entries.isEmpty) {
      // "Hide done" can make a non-empty chat look completely empty; explain
      // it and offer to show the completed tasks instead of "write something".
      if (totalEntries > 0 && _chat.kind == 'tasks' && _chat.tasksHideDone) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.check_circle_outline, size: 34, color: p.accent),
                const SizedBox(height: 10),
                Text(
                  tr('todo_all_done'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13.5,
                    color: p.textFaint,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 6),
                TextButton(
                  onPressed: () async {
                    _chat.tasksHideDone = false;
                    await model.save();
                    if (mounted) setState(() {});
                  },
                  child: Text(tr('show_done')),
                ),
              ],
            ),
          ),
        );
      }
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            tr('no_messages'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13.5, color: p.textFaint, height: 1.5),
          ),
        ),
      );
    }

    Widget pill(String label, DateTime day) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: GestureDetector(
        onLongPress: () => _showDayPicker(day, entries),
        child: DayPill(label: label, p: p),
      ),
    );

    Widget makeRow(Entry e) {
      final highlight = _highlightId == e.id;
      final isSelected = _selectedIds.contains(e.id);
      final bubble = Builder(
        builder: (ctx) {
          _bubbleContexts[e.id] = ctx;
          return _buildBubble(
            model,
            e,
            highlight: highlight || isSelected,
            selected: isSelected,
          );
        },
      );
      Widget row = GestureDetector(
        onTap: _selecting ? () => _toggleSelect(e.id) : null,
        onLongPressStart: (d) {
          HapticFeedback.mediumImpact();
          _toggleSelect(e.id);
        },
        onSecondaryTapDown: (d) async {
          if (_selecting) {
            _toggleSelect(e.id);
          } else {
            final action = await showEntryCtxPopup(
              context,
              model,
              e,
              d.globalPosition,
              chatKind: _chat.kind,
              readOnly: e.chatId != widget.chatId,
            );
            if (action != null) await _onCtxAction(e, action);
          }
        },
        child: bubble,
      );
      final base = AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        color: isSelected
            ? p.accent.withValues(alpha: .08)
            : Colors.transparent,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              alignment: Alignment.centerLeft,
              child: _selecting
                  ? Checkbox(
                      value: isSelected,
                      activeColor: p.accent,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(4),
                      ),
                      onChanged: (_) => _toggleSelect(e.id),
                    )
                  : const SizedBox.shrink(),
            ),
            Expanded(child: row),
          ],
        ),
      );
      // Kanban swipe right → next column (forward-only). Last column = no swipe.
      if (!isKanbanView || _selecting || searchingActive) return base;
      final nextId = nextBoardId(e, _chat, tr);
      if (nextId == null) return base;
      final boards = _chat.effectiveBoard(tr);
      final nextName = boards
          .firstWhere((b) => b.id == nextId, orElse: () => boards.first)
          .name;
      return Dismissible(
        key: ValueKey('kanban-${e.id}-${resolvedBoardId(e, _chat, tr)}'),
        direction: DismissDirection.startToEnd,
        confirmDismiss: (_) async {
          await _moveKanbanForward(e);
          return false;
        },
        background: Container(
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 18),
          decoration: BoxDecoration(
            color: p.accent.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.arrow_forward_rounded, color: p.accent),
              const SizedBox(width: 6),
              Text(
                nextName,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: p.accent,
                ),
              ),
            ],
          ),
        ),
        child: base,
      );
    }

    // Messenger mode, like Telegram: newest at bottom, view pinned to the bottom.
    // NOTE: sortedEntriesFor returns newest-first already.
    DateTime dayStartOf(int ts) {
      final d = DateTime.fromMillisecondsSinceEpoch(ts);
      return DateTime(d.year, d.month, d.day);
    }

    final children = <Widget>[];
    _childIndices.clear();
    String? currentDay;
    DateTime? currentDayStart;
    for (final e in entries) {
      final day = fmtDay(e.ts, tr);
      if (currentDay != null && day != currentDay) {
        children.add(pill(currentDay, currentDayStart!));
      }
      currentDay = day;
      currentDayStart = dayStartOf(e.ts);
      children.add(makeRow(e));
      _childIndices[e.id] = children.length - 1;
    }
    if (currentDay != null) children.add(pill(currentDay, currentDayStart!));

    // builder + reverse: index 0 renders at the BOTTOM, and children[0] is
    // the NEWEST row (entries iterate newest-first) — plain children[i] puts
    // old messages on top and fresh ones arriving from the bottom edge.
    // Lazy building keeps long chats from materializing every row at once.
    return ListView.builder(
      controller: _listCtrl,
      reverse: true,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      itemCount: children.length,
      itemBuilder: (ctx, i) => children[i],
    );
  }

  // Unified bubble metrics — every message type shares one radius/shadow spec.
  BoxDecoration _bubbleDeco({bool overdue = false, bool highlight = false}) =>
      BoxDecoration(
        color: p.bubbleOwn,
        border: Border.all(
          color: highlight
              ? p.accent
              : overdue
              ? p.danger.withValues(alpha: 0.45)
              : p.bubbleBorder,
          width: highlight || overdue ? 1.4 : 1,
        ),
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(TNRadii.bubble),
          topRight: Radius.circular(TNRadii.bubble),
          bottomLeft: Radius.circular(TNRadii.bubble),
          bottomRight: Radius.circular(3),
        ),
        boxShadow: p.isDark
            ? []
            : [
                BoxShadow(
                  color: const Color(0x0A0F1721),
                  blurRadius: 8,
                  offset: const Offset(0, 1),
                ),
              ],
      );

  Widget _kanbanCardHeader(AppModel model, Entry entry) {
    final chat = _chatOrNull;
    if (chat == null) return const SizedBox.shrink();
    final colName = boardNameFor(entry, chat, model.tr);
    return Padding(
      padding: const EdgeInsets.only(bottom: TNSpacing.xs),
      child: Row(
        children: [
          Expanded(
            child: Material(
              color: p.accent.withValues(alpha: 0.12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(TNRadii.sm),
                side: BorderSide(
                  color: p.accent.withValues(alpha: 0.22),
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                borderRadius: BorderRadius.circular(TNRadii.sm),
                onTap: () async {
                  if (_searching) {
                    final target = resolvedBoardId(entry, chat, model.tr);
                    setState(() {
                      _boardTab = target;
                      _searching = false;
                      _searchCtrl.clear();
                      _searchQuery = '';
                      _highlightId = entry.id;
                    });
                    WidgetsBinding.instance.addPostFrameCallback(
                      (_) => _jumpToEntry(entry.id),
                    );
                  } else {
                    await _pickAndMoveBoard(entry);
                  }
                },
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 40),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        colName,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: p.accent,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: TNSpacing.xs),
          Material(
            color: Colors.transparent,
            child: InkWell(
              key: ValueKey('kanban-move-menu-${entry.id}'),
              borderRadius: BorderRadius.circular(TNRadii.sm),
              onTap: () => _pickAndMoveBoard(entry),
              child: SizedBox(
                width: 44,
                height: 44,
                child: Icon(
                  Icons.more_horiz_rounded,
                  size: 20,
                  color: p.textFaint,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBubble(
    AppModel model,
    Entry entry, {
    required bool highlight,
    bool selected = false,
  }) {
    Widget content = switch (entry.type) {
      _ when _editingId == entry.id => _buildEditBox(model, entry),
      'text' => _buildTextBubble(model, entry),
      'image' => _buildImageBubble(model, entry),
      'audio' => _buildAudioBubble(model, entry),
      'video' => _buildVideoBubble(model, entry),
      'todo' => _buildTodoBubble(model, entry),
      'doc' => _buildDocBubble(model, entry),
      _ => const SizedBox(),
    };
    // Kanban: column badge + "…" move menu on every card (spec: hold → "…" menu).
    if (_isKanban && _editingId != entry.id) {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [_kanbanCardHeader(model, entry), content],
      );
    }

    final isHl = highlight || selected;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 3.5),
      decoration: isHl
          ? BoxDecoration(
              border: Border.all(color: p.accent, width: 1.6),
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(TNRadii.bubble),
                topRight: Radius.circular(TNRadii.bubble),
                bottomLeft: Radius.circular(TNRadii.bubble),
                bottomRight: Radius.circular(3),
              ),
            )
          : null,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          content,
          if (entry.pinned)
            Positioned(
              top: -5,
              right: 6,
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: p.accent,
                  shape: BoxShape.circle,
                  border: Border.all(color: p.bubbleOwn, width: 1.5),
                ),
                child: const Icon(
                  Icons.push_pin,
                  size: 10,
                  color: Colors.white,
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Inline editor of a text note or of a photo/file caption.
  Widget _buildEditBox(AppModel model, Entry entry) {
      final field = TextField(
        controller: _editText,
        autofocus: true,
        minLines: 2,
        maxLines: 6,
        style: TextStyle(color: p.text, fontSize: 14.5),
        decoration: InputDecoration(
          enabledBorder: OutlineInputBorder(
            borderSide: BorderSide(color: p.accent),
          ),
          focusedBorder: OutlineInputBorder(
            borderSide: BorderSide(color: p.accent),
          ),
        ),
      );
      return Container(
        width: 320,
        padding: const EdgeInsets.all(10),
        decoration: _bubbleDeco(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            field,
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  onPressed: () => setState(() => _editingId = null),
                  child: Text(
                    model.tr('cancel'),
                    style: TextStyle(color: p.textSoft),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: p.accent),
                  onPressed: () => _saveEdit(entry),
                  child: Text(model.tr('save')),
                ),
              ],
            ),
          ],
        ),
      );
  }

  Widget _buildTextBubble(AppModel model, Entry entry) {
    final isMd = _isMarkdown(entry.text);
    return Container(
      constraints: const BoxConstraints(maxWidth: 320),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
      decoration: _bubbleDeco(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: isMd
                ? MarkdownBody(
                    data: entry.text,
                    selectable: true,
                    styleSheet: MarkdownStyleSheet(
                      p: TextStyle(fontSize: 14.5, color: p.text, height: 1.35),
                      strong: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: p.text,
                      ),
                      em: TextStyle(fontStyle: FontStyle.italic, color: p.text),
                      code: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 13,
                        color: p.text,
                        backgroundColor: p.bgChat,
                      ),
                      blockquote: TextStyle(
                        color: p.textSoft,
                        fontStyle: FontStyle.italic,
                      ),
                      tableHead: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: p.text,
                      ),
                      tableBody: TextStyle(color: p.text),
                      checkbox: TextStyle(color: p.accent),
                    ),
                    onTapLink: (text, href, title) {
                      if (href != null && href.isNotEmpty) {
                        launchUrl(
                          Uri.parse(href),
                          mode: LaunchMode.externalApplication,
                        );
                      }
                    },
                  )
                : SelectableText.rich(
                    TextSpan(children: _highlightTags(entry.text, p)),
                    style: TextStyle(
                      fontSize: 14.5,
                      color: p.text,
                      height: 1.35,
                    ),
                  ),
          ),
          // Link preview card: fetch OG metadata for the first URL in the text.
          if (!isMd) ..._maybeLinkPreview(entry.text),
          if (entry.tags.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final t in entry.tags)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: p.accent.withValues(alpha: .12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '#$t',
                        style: TextStyle(
                          fontSize: 11,
                          color: p.accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          _timeLabel(entry),
        ],
      ),
    );
  }

  bool _isMarkdown(String t) {
    if (t.contains('```')) return true;
    if (t.contains('|') && t.contains('\n')) return true;
    if (RegExp(r'(^|\n)#{1,6}\s').hasMatch(t)) return true;
    if (RegExp(r'\*\*[^*]+\*\*').hasMatch(t)) return true;
    if (RegExp(r'__[^_]+__').hasMatch(t)) return true;
    if (RegExp(r'^\s*[-*]\s+\[.\].*', multiLine: true).hasMatch(t)) return true;
    if (RegExp(r'^\s*[-*]\s+').hasMatch(t)) return true;
    if (RegExp(r'^\s*\d+\.\s+').hasMatch(t)) return true;
    if (t.contains('](')) return true;
    return false;
  }

  List<TextSpan> _highlightTags(String text, Palette p) {
    final spans = <TextSpan>[];
    // Combined regex: #tag OR https URL.
    final re = RegExp(r'(#[\wа-яёіїєґА-ЯЁІЇЄҐ]+|https?://[^\s<>")\]]+)');
    var last = 0;
    for (final m in re.allMatches(text)) {
      if (m.start > last) {
        spans.add(TextSpan(text: text.substring(last, m.start)));
      }
      final match = m.group(0)!;
      if (match.startsWith('#')) {
        spans.add(
          TextSpan(
            text: match,
            style: TextStyle(color: p.accent, fontWeight: FontWeight.w600),
          ),
        );
      } else {
        // URL: styled as a link and wrapped with tap gesture. One recognizer
        // per address, disposed with the State: rebuilding one bubble used
        // to dispose the links of every other bubble on screen.
        final recognizer = _recognizers.putIfAbsent(
          match,
          () => _linkTapRecognizer(match),
        );
        spans.add(
          TextSpan(
            text: match,
            style: TextStyle(
              color: Colors.blue[400],
              decoration: TextDecoration.underline,
              fontSize: 14.5,
              height: 1.35,
            ),
            recognizer: recognizer,
          ),
        );
      }
      last = m.end;
    }
    if (last < text.length) spans.add(TextSpan(text: text.substring(last)));
    return spans;
  }

  GestureRecognizer _linkTapRecognizer(String url) {
    return TapGestureRecognizer()
      ..onTap = () {
        launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      };
  }

  /// If [text] contains a URL, return a widget list with a compact preview
  /// card; otherwise an empty list (used with the spread operator `...`).
  List<Widget> _maybeLinkPreview(String text) {
    final m = RegExp(r'https?://[^\s<>")\]]+').firstMatch(text);
    if (m == null) return const [];
    final url = m.group(0)!;
    return [
      Padding(
        padding: const EdgeInsets.only(top: 6),
        child: FutureBuilder<LinkPreviewData?>(
          future: _previewFor(url),
          builder: (ctx, snap) {
            if (!snap.hasData) return const SizedBox.shrink();
            final d = snap.data!;
            return InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => launchUrl(
                Uri.parse(url),
                mode: LaunchMode.externalApplication,
              ),
              child: Container(
                constraints: const BoxConstraints(maxWidth: 280),
                decoration: BoxDecoration(
                  color: p.bgChat,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: p.bubbleBorder),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (d.imageUrl != null)
                      SizedBox(
                        width: double.infinity,
                        height: 100,
                        child: Image.network(
                          d.imageUrl!,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const SizedBox(),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            d.domain,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11, color: p.textFaint),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            d.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: p.text,
                            ),
                          ),
                          if (d.description.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              d.description,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: p.textSoft),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    ];
  }

  Widget _buildImageBubble(AppModel model, Entry entry) {
    if (entry.media == null) return const SizedBox.shrink();
    return GestureDetector(
      onTap: () => _showImage(entry),
      child: Container(
        width: 268,
        decoration: _bubbleDeco(),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FutureBuilder<String>(
              future: _pathOf(entry.media!),
              builder: (ctx, snap) => snap.hasData
                  ? SizedBox(
                      width: 260,
                      height: 300,
                      // Decode at display resolution, not file size — a
                      // 12 MP quickCopy used to allocate a full bitmap.
                      child: Image.file(
                        File(snap.data!),
                        fit: BoxFit.cover,
                        alignment: Alignment.center,
                        cacheWidth:
                            (260 * MediaQuery.devicePixelRatioOf(context))
                                .round(),
                      ),
                    )
                  : Container(width: 260, height: 300, color: p.bgChat),
            ),
            if (entry.text.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
                child: Text(
                  entry.text,
                  style: TextStyle(fontSize: 13.5, color: p.text, height: 1.35),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(right: 8, bottom: 4),
              child: Align(
                alignment: Alignment.centerRight,
                child: _timeLabel(entry),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAudioBubble(AppModel model, Entry entry) {
    final playing = _playingId == entry.id;
    final dur = entry.duration ?? 0;
    final totalMs = _playDur?.inMilliseconds ?? (dur > 0 ? dur * 1000 : 0);
    // Только у играющего сообщения двигаются полосочки — иначе 0
    final progress = playing && totalMs > 0
        ? (_playPos.inMilliseconds / totalMs).clamp(0.0, 1.0)
        : 0.0;
    // When not playing we still show 0 progress but allow scrubbing to seek & start.
    String two(int v) => v.toString().padLeft(2, '0');
    final posLabel = playing
        ? '${_playPos.inMinutes}:${two(_playPos.inSeconds % 60)}'
        : '${dur ~/ 60}:${two(dur % 60)}';
    void seekFromDx(double dx, double width) {
      if (totalMs <= 0 || width <= 0) return;
      final p = (dx / width).clamp(0.0, 1.0);
      final target = Duration(milliseconds: (totalMs * p).round());
      _audioPlayer.seek(target);
      if (_playingId != entry.id) {
        // Start playback from scrub position if not playing.
        _playAudioFrom(entry, target);
      } else {
        setState(() => _playPos = target);
      }
    }

    final durLabel = '${dur ~/ 60}:${two(dur % 60)}';
    final sizeLabel = entry.mediaSize?.isNotEmpty == true
        ? ', ${entry.mediaSize}'
        : ' ${model.tr('sec')}';
    return Container(
      width: 270,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: _bubbleDeco(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Telegram-style round play button with a soft accent glow.
              Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: p.accent.withValues(alpha: .35),
                      blurRadius: 12,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Material(
                  color: p.accent,
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => _playAudio(entry),
                    child: SizedBox(
                      width: 48,
                      height: 48,
                      child: Icon(
                        playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 28,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: LayoutBuilder(
                  builder: (ctx, cts) {
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapDown: (d) =>
                          seekFromDx(d.localPosition.dx, cts.maxWidth),
                      onHorizontalDragUpdate: (d) =>
                          seekFromDx(d.localPosition.dx, cts.maxWidth),
                      onHorizontalDragStart: (d) =>
                          seekFromDx(d.localPosition.dx, cts.maxWidth),
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          _StaticWaveform(
                            samples: entry.waveform ?? const <int>[],
                            progress: progress,
                            playedColor: p.accent,
                            restColor: p.isDark
                                ? Colors.white.withValues(alpha: .5)
                                : p.textSoft.withValues(alpha: .55),
                          ),
                          // Thumb at progress — только у играющего
                          if (playing && totalMs > 0)
                            Positioned(
                              left: (progress * (cts.maxWidth - 8)).clamp(
                                0.0,
                                cts.maxWidth - 8,
                              ),
                              child: Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  color: p.accent,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.white,
                                    width: 1.2,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                        alpha: 0.15,
                                      ),
                                      blurRadius: 3,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          // Duration + file size under the waves, message time at the right.
          Row(
            children: [
              Icon(Icons.mic_rounded, size: 12, color: p.textFaint),
              const SizedBox(width: 4),
              Text(
                playing ? '$posLabel / $durLabel' : '$durLabel$sizeLabel',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: p.textSoft,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const Spacer(),
              _timeLabel(entry),
            ],
          ),
          // ── Мини-ИИ: расшифровка на самом сообщении ──
          if (_transcribing[entry.id] == true) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: (_transcribeProgress[entry.id] ?? 0) > 0
                    ? (_transcribeProgress[entry.id]! / 100)
                    : null,
                minHeight: 3,
                backgroundColor: p.divider,
                valueColor: AlwaysStoppedAnimation(p.accent),
              ),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.8,
                    color: p.accent,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  model.tr('ai_transcribing'),
                  style: TextStyle(
                    fontSize: 11,
                    color: p.textFaint,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ],
            ),
          ] else if (_transcribed[entry.id] != null ||
              entry.text.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: p.bgChat,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: p.divider.withValues(alpha: .45)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.auto_awesome_rounded,
                        size: 12,
                        color: p.accent,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '${widget.model.tr('transcript')}:',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: p.accent,
                          letterSpacing: .3,
                        ),
                      ),
                      const Spacer(),
                      InkWell(
                        onTap: () async {
                          final t = _transcribed[entry.id] ?? entry.text;
                          await Clipboard.setData(ClipboardData(text: t));
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(model.tr('copied'))),
                          );
                        },
                        child: Icon(
                          Icons.copy_rounded,
                          size: 14,
                          color: p.textFaint,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _transcribed[entry.id] ?? entry.text,
                    style: TextStyle(fontSize: 13, color: p.text, height: 1.35),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: p.accent,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        icon: Icon(
                          _isTaskLike
                              ? Icons.checklist_rounded
                              : Icons.note_add_rounded,
                          size: 14,
                          color: Colors.white,
                        ),
                        label: Text(
                          _isTaskLike
                              ? model.tr('save_as_task')
                              : model.tr('save_as_note'),
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        onPressed: () => _saveTranscribedAsTaskOrNote(
                          _transcribed[entry.id] ?? entry.text,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ] else ...[
            const SizedBox(height: 8),
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => _transcribeVoice(entry),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: p.accent.withValues(alpha: .10),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: p.accent.withValues(alpha: .22)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.auto_awesome_rounded, size: 14, color: p.accent),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        model.tr('transcribe'),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: p.accent,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _playAudioFrom(Entry entry, Duration pos) async {
    if (entry.media == null) return;
    final path = await _pathOf(entry.media!);
    if (!mounted) return;
    setState(() {
      _playingId = entry.id;
      _playPos = pos;
    });
    await _audioPlayer.play(DeviceFileSource(path));
    await _audioPlayer.seek(pos);
  }

  Widget _buildVideoBubble(AppModel model, Entry entry) {
    return InkWell(
      borderRadius: BorderRadius.circular(TNRadii.bubble),
      onTap: () => _showDocument(entry),
      child: Container(
        width: 270,
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
        decoration: _bubbleDeco(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.videocam, color: p.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    entry.mediaName ?? model.tr('video'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: p.text,
                    ),
                  ),
                ),
              ],
            ),
            if (entry.text.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                entry.text,
                style: TNTypography.bubbleText.copyWith(color: p.text),
              ),
            ],
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if ((entry.mediaSize ?? '').isNotEmpty)
                  Text(
                    '${entry.mediaSize ?? ''} ·',
                    style: TextStyle(fontSize: 11, color: p.textFaint),
                  ),
                _timeLabel(entry),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTodoBubble(AppModel model, Entry entry) {
    final allItems = entry.items ?? const <TodoItem>[];
    final overdue =
        entry.dueAt != null &&
        entry.dueAt! < DateTime.now().millisecondsSinceEpoch &&
        allItems.any((i) => !i.done);
    final doneCount = allItems.where((i) => i.done).length;
    final progress = allItems.isEmpty ? 0.0 : doneCount / allItems.length;
    final rows = _todoRows(model, entry, allItems);
    return Container(
      width: 310,
      padding: const EdgeInsets.fromLTRB(11, 10, 12, 8),
      decoration: _bubbleDeco(overdue: overdue),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (entry.dueAt != null)
            GestureDetector(
              onTap: () => _editEntrySchedule(entry),
              child: Container(
                margin: const EdgeInsets.only(bottom: 7),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: overdue
                      ? p.danger.withValues(alpha: .12)
                      : p.accent.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(TNRadii.pill),
                  border: Border.all(
                    color: overdue
                        ? p.danger.withValues(alpha: 0.22)
                        : p.accent.withValues(alpha: 0.18),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      overdue
                          ? Icons.warning_amber_rounded
                          : Icons.schedule_rounded,
                      size: 13,
                      color: overdue ? p.danger : p.accent,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      _fmtDue(entry.dueAt!, model.tr),
                      style: TextStyle(
                        fontSize: 11,
                        color: overdue ? p.danger : p.accent,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (allItems.length > 1)
            Padding(
              padding: const EdgeInsets.only(bottom: 7),
              child: Row(
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 4,
                        backgroundColor: p.divider,
                        valueColor: AlwaysStoppedAnimation(p.accent),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '$doneCount/${allItems.length}',
                    style: TextStyle(
                      fontSize: 10.5,
                      color: p.textFaint,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          if (rows.isEmpty && allItems.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                model.tr('todo_all_done'),
                style: TextStyle(
                  fontSize: 13,
                  color: p.textFaint,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),
          ...rows,
          Align(
            alignment: Alignment.centerLeft,
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => _showTaskItemSheet(model, entry),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.add, size: 15, color: p.accent),
                    const SizedBox(width: 3),
                    Text(
                      model.tr('todo_add'),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: p.accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          _timeLabel(entry),
        ],
      ),
    );
  }

  List<Widget> _todoRows(AppModel model, Entry entry, List<TodoItem> allItems) {
    final hideDone = _chat.kind == 'tasks' && _chat.tasksHideDone;
    final byParent = <String?, List<TodoItem>>{};
    for (final it in allItems) {
      byParent.putIfAbsent(it.parentId, () => []).add(it);
    }

    bool hidden(TodoItem t) {
      if (!hideDone || !t.done) return false;
      return (byParent[t.id] ?? const <TodoItem>[]).every(hidden);
    }

    final rows = <Widget>[];
    void walk(String? parent, int depth) {
      for (final it in byParent[parent] ?? const <TodoItem>[]) {
        if (hidden(it)) continue;
        rows.add(_todoRow(model, entry, it, depth));
        walk(it.id, depth + 1);
      }
    }

    walk(null, 0);
    return rows;
  }

  Widget _todoRow(AppModel model, Entry entry, TodoItem item, int depth) {
    final isSub = depth > 0;
    return Padding(
      padding: EdgeInsets.only(left: depth * 22.0, bottom: isSub ? 0 : 1),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (item.priority > 0 && !isSub)
            Padding(
              padding: const EdgeInsets.only(top: 8, right: 4),
              child: Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: item.done
                      ? p.textFaint.withValues(alpha: .4)
                      : p.priority(item.priority),
                  shape: BoxShape.circle,
                ),
              ),
            ),
          InkWell(
            customBorder: const CircleBorder(),
            onTap: () => _toggleTodoItem(entry, item),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: isSub ? 17 : 20,
                height: isSub ? 17 : 20,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: item.done ? p.accent : Colors.transparent,
                  border: Border.all(
                    color: item.done
                        ? p.accent
                        : p.textFaint.withValues(alpha: .55),
                    width: 2,
                  ),
                ),
                child: item.done
                    ? Icon(Icons.check, size: 12, color: Colors.white)
                    : null,
              ),
            ),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () => _showTaskItemSheet(model, entry, item: item),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4.5),
                child: Text(
                  item.text,
                  style: TextStyle(
                    fontSize: isSub ? 12.5 : 13.5,
                    color: item.done ? p.textFaint : p.text,
                    decoration: item.done ? TextDecoration.lineThrough : null,
                    decorationColor: p.textFaint,
                  ),
                ),
              ),
            ),
          ),
          if (!isSub)
            InkWell(
              customBorder: const CircleBorder(),
              onTap: () => _showTaskItemSheet(model, entry, parentId: item.id),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 6, 0, 6),
                child: Icon(
                  Icons.subdirectory_arrow_right,
                  size: 14,
                  color: p.textFaint,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _toggleTodoItem(Entry entry, TodoItem item) async {
    final items = entry.items ??= <TodoItem>[];
    final prevDone = {for (final i in items) i.id: i.done};
    final prevDue = entry.dueAt;
    if (!toggleTodoCascade(items, item.id)) {
      _toast(widget.model.tr('finish_subtasks'));
      return;
    }
    entry.updatedAt = DateTime.now().millisecondsSinceEpoch;
    final becameDone = item.done;
    final reopened = await _runTaskPipeline([entry]);
    if (becameDone) unawaited(Sounds.taskDone());
    if (mounted) setState(() {});
    if (!mounted || reopened.isEmpty) return;
    // Overdue occurrence closed: the task stays in the list for its new
    // day, unchecked — say so (otherwise the tap looks like it did nothing)
    // and allow taking it back.
    final tr = widget.model.tr;
    UndoToast.show(
      context,
      message: tr('recurring_past_closed', [
        '${fmtDay(entry.dueAt!, tr)} ${fmtTime(entry.dueAt!)}',
      ]),
      actionLabel: tr('undo'),
      p: p,
      icon: Icons.event_repeat,
      iconColor: p.accent,
      onUndo: () {
        for (final i in items) {
          i.done = prevDone[i.id] ?? i.done;
        }
        entry.dueAt = prevDue;
        entry.updatedAt = DateTime.now().millisecondsSinceEpoch;
        unawaited(() async {
          await widget.model.save();
          await widget.model.rescheduleAlarms();
          if (mounted) setState(() {});
        }());
      },
    );
  }

  /// Bottom sheet for creating / renaming / deleting a single task item.
  /// [parentId] starts a new subtask under that parent.
  Future<void> _showTaskItemSheet(
    AppModel model,
    Entry entry, {
    TodoItem? item,
    String? parentId,
  }) async {
    if (entry.chatId != widget.chatId) return;
    final ctrl = TextEditingController(text: item?.text ?? '');
    var priority = item?.priority ?? 0;
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: p.modalBg,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              16,
              16,
              16 + MediaQuery.of(ctx).viewInsets.bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  item != null ? model.tr('edit') : model.tr('todo_add'),
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: p.text,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: ctrl,
                  autofocus: true,
                  maxLines: 3,
                  minLines: 1,
                  style: TextStyle(color: p.text, fontSize: 14),
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: p.bgChat,
                    hintText: model.tr('todo_item_hint'),
                    hintStyle: TextStyle(color: p.textFaint, fontSize: 13.5),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                  onSubmitted: (_) => Navigator.pop(ctx, 'save'),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Text(
                      model.tr('priority'),
                      style: TextStyle(
                        fontSize: 12,
                        color: p.textSoft,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 8),
                    for (final pr in [0, 1, 2])
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          selected: priority == pr,
                          onSelected: (_) => setSheetState(() => priority = pr),
                          label: Text(
                            model.tr('priority_$pr'),
                            style: TextStyle(
                              fontSize: 12,
                              color: priority == pr ? Colors.white : p.text,
                            ),
                          ),
                          selectedColor: p.priority(pr),
                          backgroundColor: p.bgChat,
                          visualDensity: VisualDensity.compact,
                          showCheckmark: false,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    if (item != null)
                      TextButton.icon(
                        onPressed: () => Navigator.pop(ctx, 'delete'),
                        icon: Icon(
                          Icons.delete_outline,
                          size: 18,
                          color: p.danger,
                        ),
                        label: Text(
                          model.tr('delete'),
                          style: TextStyle(color: p.danger, fontSize: 13),
                        ),
                      ),
                    const Spacer(),
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: Text(
                        model.tr('cancel'),
                        style: TextStyle(color: p.textSoft),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: p.accent),
                      onPressed: () => Navigator.pop(ctx, 'save'),
                      child: Text(model.tr('save')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (action == null) return;
    final items = entry.items ??= <TodoItem>[];
    if (action == 'delete') {
      removeTodoItem(items, item!.id);
    } else if (action == 'save') {
      final text = ctrl.text.trim();
      if (text.isEmpty) return;
      if (item != null) {
        item.text = text;
        item.priority = priority;
      } else {
        items.insert(
          _insertAfterSubtree(items, parentId),
          TodoItem(
            id: uid('t'),
            text: text,
            parentId: parentId,
            priority: priority,
          ),
        );
      }
    }
    // Without a fresh stamp the next cloud merge took the old copy back.
    entry.updatedAt = DateTime.now().millisecondsSinceEpoch;
    await model.save();
    // Item add/delete changes the done-composition: a removed last undone
    // item (or an added undone one) must re-arm/drop the alarm.
    await model.rescheduleAlarms();
    if (mounted) setState(() {});
  }

  /// Index right after the last descendant of [parentId] — keeps a newly
  /// added subtask visually grouped with its parent in list order.
  int _insertAfterSubtree(List<TodoItem> items, String? parentId) {
    if (parentId == null) return items.length;
    var idx = items.indexWhere((i) => i.id == parentId);
    if (idx < 0) return items.length;
    final ids = {parentId};
    var changed = true;
    while (changed) {
      changed = false;
      for (var i = idx + 1; i < items.length; i++) {
        if (ids.contains(items[i].parentId)) {
          ids.add(items[i].id);
          idx = i;
          changed = true;
        }
      }
    }
    return idx + 1;
  }

  // -- doc bubble & viewer ------------------------------------------------

  static IconData _fileIcon(String? name) {
    final ext = (name?.split('.').last ?? '').toLowerCase();
    return switch (ext) {
      'pdf' => Icons.picture_as_pdf,
      'txt' || 'log' || 'csv' => Icons.description,
      'doc' || 'docx' => Icons.article,
      'xls' || 'xlsx' || 'csv' => Icons.table_chart,
      'ppt' || 'pptx' => Icons.slideshow,
      'zip' || 'rar' || '7z' || 'tar' || 'gz' => Icons.folder_zip,
      'json' || 'xml' || 'html' || 'htm' => Icons.code,
      'md' => Icons.smart_toy_outlined,
      _ => Icons.insert_drive_file,
    };
  }

  /// Whether the file extension is one we can display as readable text.
  static bool _isTextFile(String? name) {
    final ext = (name?.split('.').last ?? '').toLowerCase();
    return const {
      'txt',
      'log',
      'csv',
      'json',
      'xml',
      'html',
      'htm',
      'md',
      'yaml',
      'yml',
      'ini',
      'cfg',
      'conf',
      'sh',
      'dart',
      'py',
      'js',
      'ts',
      'css',
    }.contains(ext);
  }

  Widget _buildDocBubble(AppModel model, Entry entry) {
    final ext = (entry.mediaName?.split('.').last ?? '').toUpperCase();
    return InkWell(
      borderRadius: BorderRadius.circular(TNRadii.bubble),
      onTap: () => _showDocument(entry),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 310),
        padding: const EdgeInsets.all(13),
        decoration: _bubbleDeco(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: p.accent.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    _fileIcon(entry.mediaName),
                    color: p.accent,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.mediaName ?? entry.media ?? 'file',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: p.text,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${ext.isNotEmpty ? '$ext · ' : ''}${entry.mediaSize ?? ''}',
                        style: TextStyle(fontSize: 11.5, color: p.textFaint),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (entry.text.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                entry.text,
                maxLines: 6,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  color: p.textSoft,
                  height: 1.4,
                ),
              ),
            ],
            const SizedBox(height: 4),
            _timeLabel(entry),
          ],
        ),
      ),
    );
  }

  Future<void> _showDocument(Entry entry) async {
    if (entry.media == null) return;
    final path = await MediaStore().pathOf(entry.media!);
    if (!mounted) return;

    // Text-readable files: show content in-app. Cap the size — reading a
    // huge log/json into memory froze/crashed the app; fall through to the
    // system handler for those.
    final textFile =
        _isTextFile(entry.mediaName) && await File(path).exists();
    final textSize = textFile ? await File(path).length() : 0;
    if (textFile && textSize <= 2 * 1024 * 1024) {
      try {
        final content = await File(path).readAsString();
        if (!mounted) return;
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => Scaffold(
              backgroundColor: p.bg,
              appBar: AppBar(
                backgroundColor: p.bg,
                iconTheme: IconThemeData(color: p.text),
                title: Text(
                  entry.mediaName ?? 'file',
                  style: TextStyle(color: p.text, fontSize: 15),
                ),
                actions: [
                  IconButton(
                    icon: const Icon(Icons.share),
                    tooltip: widget.model.tr('share'),
                    onPressed: () => _shareEntry(entry),
                  ),
                ],
              ),
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: SelectableText(
                  content,
                  style: TextStyle(
                    fontSize: 13.5,
                    color: p.text,
                    fontFamily: 'monospace',
                    height: 1.5,
                  ),
                ),
              ),
            ),
          ),
        );
        return;
      } catch (_) {}
    }

    // Everything else: open with the system handler. `launchUrl(file://)`
    // throws FileUriExposedException on Android 7+, so use the FileProvider
    // plugin that is already a dependency.
    try {
      final result = await OpenFilex.open(path);
      if (result.type != ResultType.done) {
        if (mounted) _toast(widget.model.tr('cant_open_file'));
      }
    } catch (_) {
      if (mounted) _toast(widget.model.tr('cant_open_file'));
    }
  }

  Widget _buildComposer() {
    final model = widget.model;
    if (_chat.kind == 'rss') {
      return Container(
        padding: const EdgeInsets.all(12),
        color: p.bgList,
        child: Row(
          children: [
            Icon(Icons.rss_feed, color: p.textFaint, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                model.tr('rss_only_channel'),
                style: TextStyle(color: p.textFaint, fontSize: 13),
              ),
            ),
            TextButton(
              onPressed: () async {
                await RssService.fetchForChat(_chat, model.state);
                if (mounted) setState(() {});
              },
              child: Text(
                model.tr('rss_refresh'),
                style: TextStyle(color: p.accent),
              ),
            ),
          ],
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 10),
      decoration: BoxDecoration(
        color: p.bgList,
        border: Border(
          top: BorderSide(color: p.divider.withValues(alpha: 0.5)),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_pendingImagePath != null) _buildPendingImageBar(model),
          if (_tagQuery != null) _buildTagSuggestions(p),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: p.bgChat,
                  shape: BoxShape.circle,
                  border: Border.all(color: p.divider.withValues(alpha: 0.5)),
                ),
                child: IconButton(
                  icon: Icon(
                    Icons.attach_file_rounded,
                    color: p.textSoft,
                    size: 20,
                  ),
                  tooltip: model.tr('attach'),
                  onPressed: () => _showAttachSheet(model),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: TextField(
                  controller: _text,
                  style: TextStyle(color: p.text, fontSize: 14.5),
                  minLines: 1,
                  maxLines: 5,
                  keyboardType: TextInputType.multiline,
                  textInputAction: TextInputAction.newline,
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: p.bgChat,
                    hintText: _pendingImagePath != null
                        ? model.tr('caption_hint')
                        : model.tr('message_hint'),
                    hintStyle: TextStyle(color: p.textFaint, fontSize: 14),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 13,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(TNRadii.lg),
                      borderSide: BorderSide(
                        color: p.divider.withValues(alpha: 0.45),
                      ),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(TNRadii.lg),
                      borderSide: BorderSide(
                        color: p.divider.withValues(alpha: 0.45),
                      ),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(TNRadii.lg),
                      borderSide: BorderSide(color: p.accent, width: 1.6),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              ListenableBuilder(
                listenable: _text,
                builder: (context, _) {
                  final hasSomething =
                      _text.text.trim().isNotEmpty || _pendingImagePath != null;
                  return hasSomething
                      ? GestureDetector(
                          onLongPressStart: _isTaskLike
                              ? (d) => _addSubtaskGroup()
                              : null,
                          child: IconButton.filled(
                            icon: const Icon(Icons.send, color: Colors.white),
                            style: IconButton.styleFrom(
                              backgroundColor: p.accent,
                            ),
                            onPressed: _submitComposer,
                          ),
                        )
                      : GestureDetector(
                          onTap: _startDictation,
                          onLongPressStart: (d) => _beginRecord(),
                          onLongPressMoveUpdate: _onRecDrag,
                          onLongPressEnd: _endRecPress,
                          onLongPressCancel: () => _finishRecord(send: true),
                          child: Container(
                            width: 46,
                            height: 46,
                            decoration: BoxDecoration(
                              color: p.accent,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.mic,
                              color: Colors.white,
                              size: 24,
                            ),
                          ),
                        );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPendingImageBar(AppModel model) {
    return Container(
      margin: const EdgeInsets.fromLTRB(46, 4, 4, 6),
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: p.bgChat,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.file(
              File(_pendingImagePath!),
              width: 52,
              height: 52,
              fit: BoxFit.cover,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              model.tr('photo'),
              style: TextStyle(fontSize: 13.5, color: p.textSoft),
            ),
          ),
          IconButton(
            icon: Icon(Icons.close, size: 20, color: p.textFaint),
            tooltip: model.tr('cancel'),
            onPressed: () => setState(() => _pendingImagePath = null),
          ),
        ],
      ),
    );
  }

  Widget _buildTagSuggestions(Palette p) {
    // Collect all tags, filter by _tagQuery, show up to 8.
    final all = <String, int>{};
    final trashed = widget.model.state.chats
        .where((c) => c.isTrashed)
        .map((c) => c.id)
        .toSet();
    for (final e in widget.model.state.entries) {
      if (trashed.contains(e.chatId)) continue;
      for (final t in e.tags) all[t] = (all[t] ?? 0) + 1;
    }
    final q = _tagQuery ?? '';
    var tags = all.keys.where((t) => q.isEmpty || t.contains(q)).toList();
    tags.sort((a, b) => (all[b] ?? 0).compareTo(all[a] ?? 0));
    if (tags.length > 8) tags = tags.sublist(0, 8);
    if (tags.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      height: 34,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: tags.length,
        separatorBuilder: (_, __) => const SizedBox(width: 6),
        itemBuilder: (_, i) {
          final t = tags[i];
          return InkWell(
            borderRadius: BorderRadius.circular(TNRadii.pill),
            onTap: () {
              final txt = _text.text;
              final sel = _text.selection.baseOffset;
              final before = txt.substring(0, sel);
              final m = RegExp(r'#([\wа-яёіїєґА-ЯЁІЇЄҐ]*)$').firstMatch(before);
              if (m != null) {
                final start = m.start;
                final newText = txt.replaceRange(start, sel, '#$t ');
                _text.value = TextEditingValue(
                  text: newText,
                  selection: TextSelection.collapsed(
                    offset: start + t.length + 2,
                  ),
                );
              }
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: p.accent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(TNRadii.pill),
                border: Border.all(color: p.accent.withValues(alpha: 0.22)),
              ),
              child: Text(
                '#$t',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: p.accent,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildRecordingPanel() {
    final model = widget.model;
    final lockProgress = (-_dragDy / 70).clamp(0.0, 1.0);
    final cancelProgress = (-_dragDx / 70).clamp(0.0, 1.0);

    String two(int v) => v.toString().padLeft(2, '0');
    final timeLabel = '${(_recordSec / 60).floor()}:${two(_recordSec % 60)}';

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
      decoration: BoxDecoration(
        color: p.bgChat,
        border: Border(
          top: BorderSide(color: p.divider.withValues(alpha: 0.6)),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.07),
            blurRadius: 12,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Top hint: slide up to lock
          if (!_recLocked)
            AnimatedOpacity(
              opacity: lockProgress > 0.05 ? 1 : 0.45,
              duration: const Duration(milliseconds: 120),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.keyboard_arrow_up_rounded,
                    color: lockProgress > 0.5 ? p.accent : p.textFaint,
                    size: 18,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    model.tr('rec_lock_hint'),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: lockProgress > 0.5 ? p.accent : p.textSoft,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    width: 44,
                    height: 4,
                    decoration: BoxDecoration(
                      color: p.divider,
                      borderRadius: BorderRadius.circular(2),
                    ),
                    child: FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: lockProgress,
                      child: Container(
                        decoration: BoxDecoration(
                          color: p.accent,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (!_recLocked) const SizedBox(height: 10),
          Row(
            children: [
              // Left: cancel
              if (_recLocked)
                Material(
                  color: p.danger.withValues(alpha: 0.12),
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => _finishRecord(send: false),
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Icon(
                        Icons.delete_outline,
                        color: p.danger,
                        size: 22,
                      ),
                    ),
                  ),
                )
              else
                AnimatedOpacity(
                  opacity: (0.4 + cancelProgress * 0.6).clamp(0.0, 1.0),
                  duration: const Duration(milliseconds: 80),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.chevron_left_rounded,
                        color: p.danger,
                        size: 20,
                      ),
                      Icon(Icons.delete_outline, color: p.danger, size: 20),
                      const SizedBox(width: 4),
                      Text(
                        model.tr('rec_cancel'),
                        style: TextStyle(
                          fontSize: 13,
                          color: p.danger,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(width: 10),
              // Center: timer + live waveform (expands)
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: p.bgList,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: p.divider.withValues(alpha: 0.5)),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: const BoxDecoration(
                          color: Color(0xFFF04438),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        timeLabel,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: p.text,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _LiveWaveform(
                          levels: _recLevels,
                          color: p.accent,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              // Right: send / hint
              if (_recLocked)
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: p.accent,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 12,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(22),
                    ),
                  ),
                  icon: const Icon(
                    Icons.send_rounded,
                    size: 18,
                    color: Colors.white,
                  ),
                  label: Text(
                    model.tr('send'),
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  onPressed: () => _finishRecord(send: true),
                )
              else
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.mic_rounded, color: p.accent, size: 22),
                    const SizedBox(height: 2),
                    Text(
                      model.tr('rec_locked').isNotEmpty ? '↑' : '',
                      style: TextStyle(fontSize: 10, color: p.textFaint),
                    ),
                  ],
                ),
            ],
          ),
          if (_recLocked) ...[
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: p.accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.lock, color: p.accent, size: 13),
                      const SizedBox(width: 4),
                      Text(
                        model.tr('rec_locked'),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: p.accent,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ] else
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                '< ${model.tr('rec_cancel')}  •  ${model.tr('rec_lock_hint')} ↑',
                style: TextStyle(fontSize: 10.5, color: p.textFaint),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildDictationPanel() {
    final model = widget.model;
    final isTasks = _isTaskLike;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
      decoration: BoxDecoration(
        color: p.bgChat,
        border: Border(
          top: BorderSide(color: p.divider.withValues(alpha: 0.6)),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.07),
            blurRadius: 12,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: p.accent.withValues(alpha: .12),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.auto_awesome_rounded,
                  color: p.accent,
                  size: 18,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'AI • ${isTasks ? model.tr('kind_tasks') : model.tr('kind_note')}',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: p.accent,
                        letterSpacing: .4,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _dictating
                          ? model.tr('ai_listening')
                          : model.tr('todo_done'),
                      style: TextStyle(fontSize: 12.5, color: p.textSoft),
                    ),
                  ],
                ),
              ),
              if (_dictating)
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: p.accent,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            constraints: const BoxConstraints(minHeight: 56, maxHeight: 120),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: p.bgList,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: p.divider.withValues(alpha: .5)),
            ),
            child: _dictationText.isEmpty
                ? Text(
                    model.tr('ai_speak_hint'),
                    style: TextStyle(
                      fontSize: 13,
                      color: p.textFaint,
                      fontStyle: FontStyle.italic,
                    ),
                  )
                : Text(
                    _dictationText,
                    style: TextStyle(fontSize: 14, color: p.text, height: 1.35),
                  ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              TextButton.icon(
                onPressed: _cancelDictation,
                icon: Icon(Icons.close, size: 18, color: p.textSoft),
                label: Text(
                  model.tr('cancel'),
                  style: TextStyle(color: p.textSoft),
                ),
              ),
              const Spacer(),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: p.divider),
                ),
                onPressed: _dictating
                    ? null
                    : () => _stopDictation(save: false),
                child: Text(model.tr('rec_cancel')),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: p.accent),
                icon: Icon(
                  isTasks ? Icons.checklist : Icons.note_add,
                  size: 18,
                  color: Colors.white,
                ),
                label: Text(
                  isTasks ? model.tr('todo_add') : model.tr('save'),
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                onPressed: (_dictationText.trim().isEmpty && !_dictating)
                    ? null
                    : () => _stopDictation(save: true),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              model.tr('ai_local_hint'),
              style: TextStyle(fontSize: 10, color: p.textFaint),
            ),
          ),
        ],
      ),
    );
  }
}

class _LiveWaveform extends StatelessWidget {
  const _LiveWaveform({required this.levels, required this.color});

  final List<double> levels;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final shown = levels.length > 36
        ? levels.sublist(levels.length - 36)
        : levels;
    return SizedBox(
      height: 30,
      width: 120,
      child: CustomPaint(
        painter: _WaveformPainter(
          samples: shown.map((l) => (l * 100).round().clamp(6, 100)).toList(),
          progress: 1,
          playedColor: color,
          restColor: color.withValues(alpha: .35),
          barWidth: 2.5,
          gap: 1,
        ),
      ),
    );
  }
}

class _StaticWaveform extends StatelessWidget {
  const _StaticWaveform({
    required this.samples,
    required this.progress,
    required this.playedColor,
    required this.restColor,
  });

  final List<int> samples;
  final double progress;
  final Color playedColor;
  final Color restColor;

  @override
  Widget build(BuildContext context) {
    // Если волн нет (старые записи) — генерируем синтетическую волну, чтобы
    // скруб-бар всегда был волнами, как просил юзер: волны + прогресс в одном
    final effective = samples.isEmpty
        ? List<int>.generate(40, (i) => [18, 28, 42, 60, 42, 28, 14, 22][i % 8])
        : samples;
    // width: infinity — обязательно: внутри Stack волны иначе схлопываются
    // в нулевую ширину (loose constraints) и их не видно вообще.
    return SizedBox(
      height: 34,
      width: double.infinity,
      child: CustomPaint(
        painter: _WaveformPainter(
          samples: effective,
          progress: progress,
          playedColor: playedColor,
          restColor: restColor,
          barWidth: 3.2,
          gap: 2.0,
          radius: 2.0,
        ),
      ),
    );
  }
}

class _WaveformPainter extends CustomPainter {
  _WaveformPainter({
    required this.samples,
    required this.progress,
    required this.playedColor,
    required this.restColor,
    required this.barWidth,
    required this.gap,
    this.radius = 1.5,
  });

  final List<int> samples;
  final double progress;
  final Color playedColor;
  final Color restColor;
  final double barWidth;
  final double gap;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    if (samples.isEmpty || size.width <= 0 || size.height <= 0) return;
    final step = barWidth + gap;
    final count = (size.width / step).floor();
    if (count <= 0) return;
    final paintPlayed = Paint()..color = playedColor;
    final paintRest = Paint()..color = restColor;
    for (var i = 0; i < count; i++) {
      // stretch/compress sample list to fit the available width
      final idx = (i * samples.length / count).floor().clamp(
        0,
        samples.length - 1,
      );
      final h = ((samples[idx] / 100) * size.height).clamp(2.0, size.height);
      final x = i * step;
      final rect = Rect.fromLTWH(x, (size.height - h) / 2, barWidth, h);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(radius)),
        (i / count) < progress ? paintPlayed : paintRest,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _WaveformPainter old) =>
      old.samples != samples ||
      old.progress != progress ||
      old.playedColor != playedColor ||
      old.restColor != restColor;
}
