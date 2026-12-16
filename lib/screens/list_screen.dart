import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;

import 'package:shared_preferences/shared_preferences.dart';

import '../src/app_model.dart';
import '../src/chat_lock.dart';
import '../src/dialogs.dart';
import '../src/folder_tabs.dart';
import '../src/models.dart';
import '../src/reminders.dart';
import '../src/share_service.dart';
import '../src/support_banner.dart';
import '../src/theme.dart';
import '../src/widgets.dart';
import 'agenda_screen.dart';
import 'calendar_screen.dart';
import 'chat_edit_screen.dart';
import 'chat_screen.dart';
import 'chats_order_screen.dart';
import 'settings_screen.dart';
import 'tags_screen.dart';

class ListScreen extends StatefulWidget {
  const ListScreen({super.key, required this.model, this.initialQuery});

  final AppModel model;

  /// Pre-filled search (e.g. '#tag' from the tag manager).
  final String? initialQuery;

  @override
  State<ListScreen> createState() => _ListScreenState();
}

class _ListScreenState extends State<ListScreen> {
  final _search = TextEditingController();
  final _listCtrl = ScrollController();
  String _q = '';
  String? _folderFilter; // null = all, 'smart_tasks' | 'smart_notes' | folderId
  final Set<String> _sel = {};
  bool _showArchive = false;
  double _topOver = 0;
  double _botOver = 0;
  Map<String, bool> _tabsOn = {
    for (final id in FolderTabs.builtin) id: true,
  };
  List<String> _tabOrder = const [];
  String _sortMode = 'recent'; // recent | name | created | manual
  Map<String, String> _drafts = {};
  bool _showSupportBanner = false;

  bool get _selecting => _sel.isNotEmpty;

  @override
  void initState() {
    super.initState();
    widget.model.addListener(_onModel);
    if (widget.initialQuery != null && widget.initialQuery!.isNotEmpty) {
      _q = widget.initialQuery!.trim().toLowerCase();
      _search.text = widget.initialQuery!;
    }
    _loadFolderTabs();
    _loadDrafts();
    _loadSupportBanner();
    if (widget.model.state.damaged) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _showDamaged());
    }
  }

  /// Part of the database could not be read at startup: say so and offer the
  /// untouched original instead of quietly showing fewer notes.
  Future<void> _showDamaged() async {
    final state = widget.model.state;
    if (!mounted || !state.damaged) return;
    state.damaged = false;
    final p = widget.model.p;
    final tr = widget.model.tr;
    final copy = state.damagedCopy;
    final share = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.modalBg,
        title: Text(tr('damaged_title'), style: TextStyle(color: p.text)),
        content: Text(tr('damaged_body'), style: TextStyle(color: p.textSoft)),
        actions: [
          if (copy != null)
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('damaged_share')),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('close')),
          ),
        ],
      ),
    );
    if (share == true && copy != null) {
      try {
        await ShareService.shareFile(copy);
      } catch (_) {}
    }
  }

  Future<void> _loadSupportBanner() async {
    final show = await shouldShowSupportBanner();
    if (!mounted) return;
    setState(() => _showSupportBanner = show);
  }

  Future<void> _loadFolderTabs() async {
    final enabled = await FolderTabs.loadEnabled();
    final order = await FolderTabs.loadOrder(
      widget.model.state.folders.map((f) => f.id).toList(),
    );
    var sortMode = _sortMode;
    try {
      final prefs = await SharedPreferences.getInstance();
      sortMode = prefs.getString('tn-chat-sort') ?? sortMode;
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _tabsOn = enabled;
      _tabOrder = order;
      _sortMode = sortMode;
    });
  }

  Future<void> _loadDrafts() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final map = <String, String>{};
      for (final k in prefs.getKeys()) {
        if (k.startsWith('tn-draft-')) {
          final v = prefs.getString(k);
          if (v != null && v.trim().isNotEmpty) {
            map[k.substring('tn-draft-'.length)] = v.trim();
          }
        }
      }
      if (!mounted) return;
      setState(() => _drafts = map);
    } catch (_) {}
  }

  @override
  void dispose() {
    widget.model.removeListener(_onModel);
    _search.dispose();
    _listCtrl.dispose();
    super.dispose();
  }

  void _onModel() {
    if (mounted) setState(() {});
  }

  Future<void> _openChat(Chat chat, {String? scrollTo, bool highlight = false}) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ChatScreen(model: widget.model, chatId: chat.id,
          scrollToEntryId: scrollTo, highlightEntryId: highlight ? scrollTo : null),
    ));
    await _loadDrafts();
    if (mounted) setState(() {});
  }

  Future<void> _newChat() async {
    final chat = await Navigator.push<Chat>(
      context,
      MaterialPageRoute(builder: (_) => ChatEditScreen(model: widget.model)),
    );
    if (chat == null) return;
    // Only a real folder id may be stored on the chat; smart filters are
    // pseudo-folders ('smart_tasks' / 'smart_notes').
    final folder = _folderFilter;
    if (folder != null &&
        widget.model.state.folders.any((f) => f.id == folder)) {
      chat.folderId = folder;
    }
    if (_sortMode == 'manual') {
      final maxOrder = widget.model.state.chats.fold(
        0,
        (m, c) => c.order > m ? c.order : m,
      );
      chat.order = maxOrder + 1;
    }
    widget.model.state.chats.add(chat);
    await widget.model.save();
    if (!mounted) return;
    setState(() {});
    await _openChat(chat);
  }

  void _onRowTap(Chat chat) {
    if (_selecting) {
      setState(() {
        if (!_sel.remove(chat.id)) _sel.add(chat.id);
      });
    } else {
      _openChat(chat);
    }
  }

  void _onRowLongPress(Chat chat) {
    HapticFeedback.mediumImpact();
    if (_selecting) {
      setState(() {
        if (!_sel.remove(chat.id)) _sel.add(chat.id);
      });
    } else {
      setState(() => _sel.add(chat.id));
    }
  }

  Future<void> _bulkPin() async {
    final model = widget.model;
    final anyUnpinned = model.state.chats.any((c) => _sel.contains(c.id) && !c.pinned);
    for (final c in model.state.chats) {
      if (_sel.contains(c.id)) c.pinned = anyUnpinned;
    }
    await model.save();
    if (mounted) setState(() => _sel.clear());
  }

  Future<void> _bulkFolder(Offset pos) async {
    final model = widget.model;
    if (!mounted) return;
    final folderId = await showMoveToFolderPopup(context, model, pos);
    if (folderId == null) return;
    for (final c in model.state.chats) {
      if (_sel.contains(c.id)) c.folderId = folderId.isEmpty ? null : folderId;
    }
    await model.save();
    if (mounted) setState(() => _sel.clear());
  }

  Future<void> _bulkArchive(bool toArchive) async {
    final model = widget.model;
    for (final c in model.state.chats) {
      if (_sel.contains(c.id)) {
        c.archived = toArchive;
        if (toArchive) c.pinned = false;
      }
    }
    await model.save();
    if (!mounted) return;
    setState(() {
      _sel.clear();
      if (toArchive) _showArchive = true;
    });
  }

  Future<void> _bulkDelete() async {
    final model = widget.model;
    if (!mounted) return;
    final ok = await showDeleteChatDialog(context, model);
    if (ok != true) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final c in model.state.chats) {
      if (_sel.contains(c.id)) c.deletedAt = now;
    }
    // Cancel the native alarms of the trashed chats — both chat reminders
    // and todo deadlines inside them kept firing after bulk delete.
    for (final r in model.state.reminders.toList()) {
      if (!_sel.contains(r.chatId)) continue;
      await RemindersService.instance.cancel(r);
      model.state.reminders.remove(r);
    }
    for (final e in model.state.entries) {
      if (e.dueAt == null) continue;
      final chat = model.state.chatById(e.chatId);
      if (chat != null && chat.isTrashed) {
        await RemindersService.instance.cancelById(stableHash(e.id));
      }
    }
    await model.save();
    if (mounted) setState(() => _sel.clear());
  }

  bool _onScrollNotification(Notification n) {
    if (n is OverscrollNotification) {
      final m = n.metrics;
      if (m.pixels <= 0 && n.overscroll < 0) {
        _topOver += n.overscroll;
        if (!_showArchive && _topOver < -70) {
          HapticFeedback.lightImpact();
          setState(() => _showArchive = true);
          if (_listCtrl.hasClients) {
            _listCtrl.animateTo(0, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
          }
        }
      } else if (m.pixels >= m.maxScrollExtent && n.overscroll > 0) {
        _botOver += n.overscroll;
        if (_showArchive && _botOver > 70) {
          HapticFeedback.lightImpact();
          setState(() => _showArchive = false);
        }
      }
    } else if (n is ScrollEndNotification) {
      _topOver = 0;
      _botOver = 0;
    }
    return false;
  }

  Future<void> _openSettings() async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => SettingsScreen(model: widget.model)));
    await _loadFolderTabs();
    // If the active smart folder was disabled while active, reset the filter.
    if (_folderFilter == 'smart_tasks' && !(_tabsOn['smart_tasks'] ?? true)) {
      _folderFilter = null;
    }
    if (_folderFilter == 'smart_notes' && !(_tabsOn['smart_notes'] ?? true)) {
      _folderFilter = null;
    }
    if (_folderFilter != null &&
        _folderFilter != 'smart_tasks' &&
        _folderFilter != 'smart_notes' &&
        !widget.model.state.folders.any((f) => f.id == _folderFilter)) {
      _folderFilter = null;
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final model = widget.model;
    final p = model.p;
    final tr = model.tr;

    final body = _q.isEmpty ? _buildChats(model, p, tr) : _buildSearchResults(model, p, tr);

    // Back leaves the selection / search first, and only then the app.
    return PopScope(
      canPop: !_selecting && _q.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_selecting) {
          setState(() => _sel.clear());
        } else {
          _clearSearch();
        }
      },
      child: Scaffold(
      backgroundColor: p.bgList,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                switchInCurve: Curves.easeOut,
                switchOutCurve: Curves.easeIn,
                transitionBuilder: (child, anim) => FadeTransition(
                  opacity: anim,
                  child: SlideTransition(
                    position: Tween(begin: const Offset(0, -0.2), end: Offset.zero).animate(anim),
                    child: child,
                  ),
                ),
                child: _selecting
                    ? KeyedSubtree(
                        key: const ValueKey('sel'),
                        child: _buildSelectionBar(model, p, tr),
                      )
                    : KeyedSubtree(
                        key: const ValueKey('search'),
                        child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _search,
                      onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
                      style: TextStyle(color: p.text, fontSize: 14.5),
                      decoration: InputDecoration(
                        hintText: tr('search_hint'),
                        hintStyle: TextStyle(color: p.textFaint, fontSize: 14),
                        prefixIcon: Icon(Icons.search_rounded, color: p.textFaint, size: 20),
                        suffixIcon: _q.isEmpty
                            ? null
                            : IconButton(
                                icon: Icon(Icons.close_rounded,
                                    color: p.textSoft, size: 20),
                                tooltip: tr('close'),
                                onPressed: _clearSearch,
                              ),
                        filled: true,
                        fillColor: p.bgChat,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(vertical: 13),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(TNRadii.md),
                          borderSide: BorderSide.none,
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(TNRadii.md),
                          borderSide: BorderSide(color: p.accent.withValues(alpha: 0.35), width: 1.2),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: p.bgChat,
                      borderRadius: BorderRadius.circular(TNRadii.lg),
                      border: Border.all(color: p.divider.withValues(alpha: 0.5)),
                    ),
                    child: IconButton(
                      icon: Icon(Icons.sort_rounded, color: p.textSoft, size: 20),
                      tooltip: tr('sort_title'),
                      onPressed: () => _showSortSheet(model),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: p.bgChat,
                      borderRadius: BorderRadius.circular(TNRadii.lg),
                      border: Border.all(color: p.divider.withValues(alpha: 0.5)),
                    ),
                    child: IconButton(
                      icon: Icon(Icons.tune_rounded, color: p.textSoft, size: 20),
                      tooltip: tr('settings'),
                      onPressed: _openSettings,
                    ),
                  ),
                ],
                      ),
                      ),
            ),
                ),
            Expanded(child: body),
          ],
        ),
      ),
      floatingActionButton: AnimatedScale(
        scale: (_q.isEmpty && !_selecting) ? 1 : 0,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        child: IgnorePointer(
          ignoring: _q.isNotEmpty || _selecting,
          child: FloatingActionButton.extended(
            backgroundColor: p.accent,
            foregroundColor: Colors.white,
            elevation: 3,
            highlightElevation: 6,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(TNRadii.lg)),
            onPressed: _newChat,
            icon: const Icon(Icons.edit_rounded, color: Colors.white, size: 20),
            label: Text(tr('new_chat'), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: Colors.white)),
          ),
        ),
      ),
      ),
    );
  }

  void _clearSearch() {
    _search.clear();
    FocusScope.of(context).unfocus();
    setState(() => _q = '');
  }

  bool _matchesFolder(Chat c) => switch (_folderFilter) {
        null => true,
        'smart_tasks' => c.kind == 'tasks' || c.kind == 'kanban',
        'smart_notes' => c.kind == 'note',
        _ => c.folderId == _folderFilter,
      };

  Widget _buildChats(AppModel model, Palette p, String Function(String, [List<String>?]) tr) {
    if (model.state.chats.isEmpty) {
      return tnEmptyState(
        p: p,
        icon: Icons.chat_bubble_outline_rounded,
        title: tr('no_chats').split('\n').first,
        subtitle: tr('no_chats').contains('\n') ? tr('no_chats').split('\n').last : tr('chat_hint'),
        actionLabel: tr('new_chat'),
        onAction: _newChat,
      );
    }

    final active = model.state.chats.where((c) => !c.archived && !c.isTrashed).toList();

    final archived = model.state.chats
        .where((c) => c.archived && !c.isTrashed)
        .where((c) => _matchesFolder(c))
        .toList()
      ..sort((a, b) {
        if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });

    final lastByChat = _lastEntryByChat(model);

    final visible = active
        .where((c) => _matchesFolder(c))
        .toList()
      ..sort((a, b) => _compareChats(a, b, lastByChat));

    final rows = <Widget>[];
    if (archived.isNotEmpty) {
      rows.add(_buildArchiveHeader(model, p, tr, archived.length));
      rows.add(AnimatedSize(
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        child: !_showArchive
            ? const SizedBox(width: double.infinity)
            : Column(
                children: [
                  for (final chat in archived)
                    _chatListRow(model, p, tr, chat, lastByChat: lastByChat),
                  const SizedBox(height: 8),
                ],
              ),
      ));
    }
    for (final chat in visible) {
      rows.add(_chatListRow(model, p, tr, chat, lastByChat: lastByChat));
    }
    if (rows.isEmpty) {
      rows.add(Padding(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: Text(tr('no_chats'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, color: p.textFaint, height: 1.5)),
        ),
      ));
    }

    return Column(
      children: [
        if (_showSupportBanner && !_selecting)
          SupportBanner(
            p: p,
            tr: tr,
            onDismiss: () => setState(() => _showSupportBanner = false),
          ),
        _buildFolderTabs(model, p, tr),
        Expanded(
          child: NotificationListener<ScrollNotification>(
            onNotification: _onScrollNotification,
            child: ListView(controller: _listCtrl, children: rows),
          ),
        ),
      ],
    );
  }

  /// One pass over all entries instead of entriesFor() per chat inside the
  /// sort comparator. Auto-collect chats are resolved separately (rare).
  Map<String, Entry> _lastEntryByChat(AppModel model) {
    final map = <String, Entry>{};
    final byId = {for (final c in model.state.chats) c.id: c};

    // A chat with "hide done" must not preview a completed task it hides:
    // the row showed 1/1 while the chat itself looked empty.
    bool visibleInList(Chat? chat, Entry e) {
      if (chat == null || !(chat.kind == 'tasks' && chat.tasksHideDone)) {
        return true;
      }
      if (e.type != 'todo') return true;
      final items = e.items ?? const <TodoItem>[];
      if (items.isEmpty) return true;
      return items.any((i) => !i.done);
    }

    for (final e in model.state.entries) {
      if (!visibleInList(byId[e.chatId], e)) continue;
      final cur = map[e.chatId];
      if (cur == null || e.ts >= cur.ts) map[e.chatId] = e;
    }
    for (final c in model.state.chats) {
      final rule = c.autoCollect;
      if (rule == null || !rule.enabled) continue;
      final merged = model.state.entriesFor(c.id);
      for (var i = merged.length - 1; i >= 0; i--) {
        if (!visibleInList(c, merged[i])) continue;
        map[c.id] = merged[i];
        break;
      }
    }
    return map;
  }

  Widget _chatListRow(AppModel model, Palette p,
      String Function(String, [List<String>?]) tr, Chat chat,
      {required Map<String, Entry> lastByChat}) {
    final last = lastByChat[chat.id];
    final time = last == null ? '' : fmtListTime(last.ts, tr);
    if (ChatLock.isHidden(chat.id, chat.folderId)) {
      return _buildChatRow(chat, p, tr,
          preview: tr('chat_locked_preview'), time: time);
    }
    final draft = _drafts[chat.id];
    if (draft != null && draft.isNotEmpty) {
      // Show draft inline, Telegram-style, in accent color.
      final short = draft.length > 40 ? '${draft.substring(0, 40)}…' : draft;
      return _buildChatRow(chat, p, tr,
          preview: '${tr('draft')}: $short',
          time: time,
          isDraft: true);
    }
    final prio = last == null ? 0 : entryPriority(last);
    return _buildChatRow(chat, p, tr,
        preview: last == null ? tr('no_entries') : entryPreview(last, tr),
        time: time,
        previewColor: prio > 0 ? p.priority(prio) : null);
  }

  Widget _buildArchiveHeader(AppModel model, Palette p,
      String Function(String, [List<String>?]) tr, int count) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      child: Material(
        color: p.bgChat,
        borderRadius: BorderRadius.circular(TNRadii.md),
        child: InkWell(
          borderRadius: BorderRadius.circular(TNRadii.md),
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _showArchive = !_showArchive);
            if (_showArchive && _listCtrl.hasClients) {
              _listCtrl.animateTo(0, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
            }
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(TNRadii.md),
              border: Border.all(color: p.divider.withValues(alpha: 0.45)),
            ),
            child: Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(color: p.accent.withValues(alpha: 0.12), shape: BoxShape.circle),
                  child: Icon(_showArchive ? Icons.archive_rounded : Icons.archive_outlined,
                      size: 18, color: p.accent),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${tr('archive')} · $count',
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: p.text)),
                      Text(tr(_showArchive ? 'archive_hide' : 'archive_show'),
                          style: TextStyle(fontSize: 11, color: p.textFaint)),
                    ],
                  ),
                ),
                Icon(
                    _showArchive
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 22,
                    color: p.textFaint),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildChatRow(Chat chat, Palette p,
      String Function(String, [List<String>?]) tr,
      {required String preview,
      required String time,
      bool isDraft = false,
      Color? previewColor}) {
    final selected = _sel.contains(chat.id);
    // Swipe actions: right → pin, left → archive (haptics + undo).
    Widget rowContent = GestureDetector(
      onTap: () => _onRowTap(chat),
      onLongPressStart: (_) => _onRowLongPress(chat),
      child: Container(
        color:
            selected ? p.accent.withValues(alpha: 0.14) : Colors.transparent,
        child: Stack(
          children: [
            ChatRow(
              chat: chat,
              p: p,
              preview: preview,
              time: time,
              isDraft: isDraft,
              previewColor: previewColor,
              onTap: () => _onRowTap(chat),
            ),
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _selecting ? 1 : 0,
                  duration: const Duration(milliseconds: 150),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: selected
                              ? p.accent
                              : (p.name == 'dark' ? p.bgList : Colors.white),
                          border: Border.all(
                            color: selected ? p.accent : p.textFaint,
                            width: 2,
                          ),
                        ),
                        child: selected
                            ? const Icon(Icons.check,
                                size: 22, color: Colors.white)
                            : null,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    if (_selecting) return rowContent;
    return Dismissible(
      key: ValueKey('chat-${chat.id}'),
      direction: DismissDirection.horizontal,
      confirmDismiss: (dir) async {
        if (dir == DismissDirection.startToEnd) {
          HapticFeedback.lightImpact();
          chat.pinned = !chat.pinned;
          await widget.model.save();
          if (mounted) setState(() {});
        } else if (dir == DismissDirection.endToStart) {
          HapticFeedback.mediumImpact();
          final prev = chat.archived;
          chat.archived = !chat.archived;
          if (chat.archived) chat.pinned = false;
          await widget.model.save();
          if (mounted) setState(() {});
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(chat.archived ? widget.model.tr('to_archive') : widget.model.tr('from_archive')),
              action: SnackBarAction(
                label: widget.model.tr('undo'),
                onPressed: () async {
                  chat.archived = prev;
                  await widget.model.save();
                  if (mounted) setState(() {});
                },
              ),
            ));
          }
        }
        return false;
      },
      background: Container(
        color: p.accent.withValues(alpha: 0.14),
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Icon(chat.pinned ? Icons.push_pin : Icons.push_pin_outlined, color: p.accent),
      ),
      secondaryBackground: Container(
        color: p.accent.withValues(alpha: 0.10),
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Icon(chat.archived ? Icons.unarchive : Icons.archive_outlined, color: p.accent),
      ),
      child: rowContent,
    );
  }

  Widget _buildSelectionBar(AppModel model, Palette p,
      String Function(String, [List<String>?]) tr) {
    final allArchived =
        model.state.chats.any((c) => _sel.contains(c.id) && !c.archived) ==
            false;
    // Only what is on screen: archived chats and other folders used to be
    // selected too, and were deleted along with the visible ones.
    final allIds = model.state.chats
        .where((c) =>
            !c.isTrashed && _matchesFolder(c) && (!c.archived || _showArchive))
        .map((c) => c.id)
        .toSet();
    final allSelected = allIds.isNotEmpty && _sel.containsAll(allIds);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        color: p.accent.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(TNRadii.md),
        border: Border.all(color: p.accent.withValues(alpha: 0.18)),
      ),
      child: Row(
        children: [
          IconButton(
            icon: Icon(Icons.close_rounded, color: p.accent),
            onPressed: () => setState(() => _sel.clear()),
          ),
          Expanded(
            child: Text(tr('selected', ['${_sel.length}']),
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: p.accent)),
          ),
          IconButton(
            icon: Icon(allSelected ? Icons.deselect : Icons.select_all, color: p.textSoft),
            tooltip: allSelected ? tr('deselect') : tr('select'),
            onPressed: () => setState(() {
              if (allSelected) {
                _sel.clear();
              } else {
                _sel.addAll(allIds);
              }
            }),
          ),
          IconButton(
            icon: Icon(Icons.push_pin_outlined, color: p.textSoft),
            tooltip: tr('pin'),
            onPressed: _bulkPin,
          ),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => _bulkFolder(d.globalPosition),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Icon(Icons.drive_file_move_outline, size: 24, color: p.textSoft),
            ),
          ),
          IconButton(
            icon: Icon(allArchived ? Icons.unarchive : Icons.archive_outlined,
                color: p.textSoft),
            tooltip: tr(allArchived ? 'from_archive' : 'to_archive'),
            onPressed: () => _bulkArchive(!allArchived),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
            onPressed: _bulkDelete,
          ),
        ],
      ),
    );
  }

  int _compareChats(Chat a, Chat b, Map<String, Entry> lastByChat) {
    if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
    switch (_sortMode) {
      case 'name':
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      case 'created':
        return b.createdAt.compareTo(a.createdAt);
      case 'manual':
        final byOrder = a.order.compareTo(b.order);
        if (byOrder != 0) return byOrder;
        break;
    }
    final ta = lastByChat[a.id]?.ts ?? 0;
    final tb = lastByChat[b.id]?.ts ?? 0;
    return tb.compareTo(ta);
  }

  Future<void> _saveSortMode(String mode) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('tn-chat-sort', mode);
    } catch (_) {}
  }

  /// First switch to manual: freeze today's visual order as explicit positions.
  Future<void> _normalizeOrder(AppModel model) async {
    if (model.state.chats.any((c) => c.order != 0)) return;
    final last = _lastEntryByChat(model);
    final list = model.state.chats
        .where((c) => !c.isTrashed && !c.archived)
        .toList()
      ..sort((a, b) => _compareChats(a, b, last));
    for (var i = 0; i < list.length; i++) {
      list[i].order = i;
    }
    await model.save();
  }

  Future<void> _showSortSheet(AppModel model) async {
    final p = model.p;
    final tr = model.tr;
    final options = <(String, String, IconData)>[
      ('recent', tr('sort_recent'), Icons.history_rounded),
      ('name', tr('sort_name'), Icons.sort_by_alpha_rounded),
      ('created', tr('sort_created'), Icons.event_available_outlined),
      ('manual', tr('sort_manual'), Icons.drag_indicator_rounded),
    ];
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: p.modalBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
              child: Text(
                tr('sort_title'),
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: p.text,
                ),
              ),
            ),
            for (final (mode, label, icon) in options)
              ListTile(
                leading: Icon(icon, size: 20, color: p.accent),
                title: Text(label, style: TextStyle(color: p.text)),
                trailing: _sortMode == mode
                    ? Icon(Icons.check, size: 20, color: p.accent)
                    : null,
                onTap: () => Navigator.pop(ctx, mode),
              ),
            Divider(height: 1, color: p.divider),
            ListTile(
              leading: Icon(Icons.reorder_rounded, size: 20, color: p.textSoft),
              title: Text(
                tr('chats_order'),
                style: TextStyle(color: p.text),
              ),
              onTap: () => Navigator.pop(ctx, 'order'),
            ),
          ],
        ),
      ),
    );
    if (picked == null) return;
    if (picked == 'order') {
      setState(() => _sortMode = 'manual');
      await _saveSortMode('manual');
      await _normalizeOrder(model);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => ChatsOrderScreen(model: model)),
      );
      if (mounted) setState(() {});
      return;
    }
    setState(() => _sortMode = picked);
    await _saveSortMode(picked);
    if (picked == 'manual') await _normalizeOrder(model);
  }

  Widget _buildFolderTabs(AppModel model, Palette p, String Function(String, [List<String>?]) tr) {
    Widget chip({
      required String label,
      required bool selected,
      VoidCallback? onTap,
      Color? iconColor,
      IconData? icon,
      Widget? trailing,
    }) =>
        AnimatedContainer(
          duration: TNDuration.fast,
          child: Material(
            color: selected ? p.accent : p.bgChat,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(TNRadii.pill),
              side: BorderSide(color: selected ? p.accent : p.divider.withValues(alpha: 0.5)),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(TNRadii.pill),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (icon != null) ...[
                      Icon(icon, size: 15, color: selected ? Colors.white : (iconColor ?? p.textSoft)),
                      const SizedBox(width: 6),
                    ],
                    Text(label,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                          color: selected ? Colors.white : p.textSoft,
                        )),
                    if (trailing != null) ...[const SizedBox(width: 4), trailing],
                  ],
                ),
              ),
            ),
          ),
        );

    // Folder chips: tap = filter, long-press = context menu, reorder via edit screen
    final folders = model.state.folders;
    final order = _tabOrder.isNotEmpty
        ? _tabOrder
        : [
            'smart_tasks',
            'smart_notes',
            ...folders.map((f) => f.id),
            'tags',
            'agenda',
            'calendar',
          ];
    Folder? folderOf(String id) {
      for (final f in folders) {
        if (f.id == id) return f;
      }
      return null;
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(
          dragDevices: {PointerDeviceKind.touch, PointerDeviceKind.mouse},
        ),
        child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            chip(
              label: tr('all_chats'),
              icon: Icons.chat_bubble_outline_rounded,
              selected: _folderFilter == null,
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _folderFilter = null);
              },
            ),
            for (final id in order) ...[
              if (id == 'smart_tasks')
                if (_tabsOn['smart_tasks'] ?? true) ...[
                  const SizedBox(width: 6),
                  chip(
                    label: tr('smart_tasks'),
                    icon: Icons.check_circle_outline,
                    selected: _folderFilter == 'smart_tasks',
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _folderFilter = 'smart_tasks');
                    },
                  ),
                ],
              if (id == 'smart_notes')
                if (_tabsOn['smart_notes'] ?? true) ...[
                  const SizedBox(width: 6),
                  chip(
                    label: tr('smart_notes'),
                    icon: Icons.note_alt_outlined,
                    selected: _folderFilter == 'smart_notes',
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _folderFilter = 'smart_notes');
                    },
                  ),
                ],
              if (id == 'tags')
                if (_tabsOn['tags'] ?? true) ...[
                  const SizedBox(width: 6),
                  chip(
                    label: tr('tags_title'),
                    icon: Icons.tag,
                    selected: false,
                    onTap: () async {
                      HapticFeedback.selectionClick();
                      final q = await Navigator.of(context).push<String>(
                        MaterialPageRoute(
                          builder: (_) => TagsScreen(model: model),
                        ),
                      );
                      if (q == null || !mounted) return;
                      _search.text = q;
                      setState(() => _q = q.toLowerCase());
                    },
                  ),
                ],
              if (id == 'agenda')
                if (_tabsOn['agenda'] ?? true) ...[
                  const SizedBox(width: 6),
                  chip(
                    label: tr('agenda_title'),
                    icon: Icons.event_outlined,
                    selected: false,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => AgendaScreen(model: model),
                        ),
                      );
                    },
                  ),
                ],
              if (id == 'calendar')
                if (_tabsOn['calendar'] ?? true) ...[
                  const SizedBox(width: 6),
                  chip(
                    label: tr('calendar_title'),
                    icon: Icons.calendar_month_outlined,
                    selected: false,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => CalendarScreen(model: model),
                        ),
                      );
                    },
                  ),
                ],
              if (!FolderTabs.isBuiltin(id))
                if (folderOf(id) case final f?) ...[
                  const SizedBox(width: 6),
                  chip(
                    label: f.name,
                    icon: Icons.folder_outlined,
                    iconColor: f.color != null ? colorFromHex(f.color!) : null,
                    selected: _folderFilter == f.id,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _folderFilter = f.id);
                    },
                  ),
                ],
            ],
          ],
        ),
      ),
      ),
    );
  }

  Widget _buildSearchResults(AppModel model, Palette p, String Function(String, [List<String>?]) tr) {
    final q = _q;
    final matchedChats = <Chat>[];
    final matchedEntries = <Entry>[];

    for (final c in model.state.chats) {
      if (!c.isTrashed && c.name.toLowerCase().contains(q)) matchedChats.add(c);
    }
    for (final e in model.state.searchEntries(q)) {
      final chat = model.state.chatById(e.chatId);
      if (chat == null || chat.isTrashed) continue;
      if (ChatLock.isHidden(chat.id, chat.folderId)) continue;
      matchedEntries.add(e);
    }

    if (matchedChats.isEmpty && matchedEntries.isEmpty) {
      return tnEmptyState(
        p: p,
        icon: Icons.search_off_rounded,
        title: tr('no_search_results', [q]).replaceAll('«', '').replaceAll('»', ''),
        subtitle: tr('nothing_found'),
        actionLabel: tr('close'),
        onAction: _clearSearch,
      );
    }

    final rows = <Widget>[];
    for (final c in matchedChats) {
      rows.add(SearchResultRow(
        chat: c,
        p: p,
        snippet: tr('chat_subtitle'),
        query: q,
        onTap: () => _openChat(c),
      ));
    }
    for (final e in matchedEntries) {
      final chat = model.state.chatById(e.chatId);
      if (chat == null) continue;
      rows.add(SearchResultRow(
        chat: chat,
        p: p,
        snippet: snippetFor(e, q, tr),
        query: q,
        onTap: () => _openChat(chat, scrollTo: e.id, highlight: true),
      ));
    }

    return ListView(children: rows);
  }
}