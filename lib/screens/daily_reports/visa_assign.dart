import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/cloud/cloud_api.dart';
import '../../services/daily_reports_service.dart';
import '../../services/drive_service.dart';
import '../../services/students_service.dart';
import '../../state/app_state.dart';
import '../../state/mobile_navigation.dart';
import 'checklist.dart';
import 'task_countries.dart';

/// The saved visa document lists (read when the Visa tab opens).
final visaListsProvider = FutureProvider.autoDispose<List<VisaList>>(
  (ref) => ref.read(dailyReportsProvider).visaLists(),
);

/// A client from Student tracker.
typedef VisaClient = ({String rec, String name, String department});

/// Where finding the client's Drive folder got to.
enum VisaFolderState { none, finding, found, notFound, failed, offline }

/// What the Visa tab holds while a visa task is being assigned.
class VisaController extends ChangeNotifier {
  VisaClient? client;
  String? country;
  String type = '';
  VisaFolder? folder;
  VisaFolderState folderState = VisaFolderState.none;

  /// Why the folder couldn't be found or used.
  String? folderNote;

  /// The documents to check (sent as the task's checklist).
  List<CheckItem> items = const [];

  /// The saved list [items] came from (to tell whether they were changed).
  VisaList? fromList;

  /// Counts folder look-ups, so an old one that answers late is ignored.
  int _seq = 0;

  void update(VoidCallback change) {
    change();
    notifyListeners();
  }

  /// The documents as a list's items.
  List<VisaItem> get listItems => [
    for (final i in items) VisaItem(i.text, i.match),
  ];

  /// The documents differ from the saved list they came from (or there
  /// was none).
  bool get changedFromList =>
      fromList == null || !listEquals(listItems, fromList!.items);

  /// Fills the documents from [list].
  void useList(VisaList list) => update(() {
    fromList = list;
    type = list.type;
    items = [
      for (final i in list.items)
        CheckItem(id: CheckItem.newId(), text: i.text, match: i.match),
    ];
  });

  /// "Visa review: Brian Sample (UK Student visa)".
  String get title {
    final who = client?.name ?? '';
    if (who.isEmpty) return '';
    final what = [
      if (country != null) visaCountryName(country!),
      type.trim(),
    ].where((s) => s.isNotEmpty).join(' ');
    return what.isEmpty ? 'Visa review: $who' : 'Visa review: $who ($what)';
  }

  /// What's missing before it can be assigned; null when it's ready.
  String? get problem {
    if (client == null) return 'Choose the client.';
    if (country == null) return 'Pick the country the visa is for.';
    if (type.trim().isEmpty) return 'Say which visa it is, e.g. Student visa.';
    if (items.isEmpty) return 'Add the documents to check.';
    return null;
  }

  TaskVisa get visa => TaskVisa(
    type: type.trim(),
    rec: client?.rec,
    client: client?.name ?? '',
    folderId: folder?.id,
    folderName: folder?.name ?? '',
    folderPath: folder?.pathText ?? '',
  );

  /// Looks for [c]'s Drive folder (linking it when there's just one).
  Future<void> findFolder(WidgetRef ref, VisaClient c) async {
    final seq = ++_seq;
    update(() {
      folder = null;
      folderNote = null;
      folderState = VisaFolderState.finding;
    });
    try {
      final status = await ref.read(driveStatusProvider.future);
      if (seq != _seq) return;
      if (!status.ready) {
        update(() => folderState = VisaFolderState.offline);
        return;
      }
      final found = await ref.read(driveProvider).student(c.rec);
      if (seq != _seq) return;
      final f = found.folder;
      update(() {
        if (f == null) {
          folderState = VisaFolderState.notFound;
          folderNote = found.matches.length > 1
              ? 'More than one folder is named like ${c.name}. Paste the '
                    'right one’s link.'
              : null;
        } else {
          folder = VisaFolder(
            id: f.id,
            name: f.name,
            path: [
              if ((status.rootName ?? '').isNotEmpty) status.rootName!,
              if (f.destination.isNotEmpty) f.destination,
              f.name,
            ],
          );
          folderState = VisaFolderState.found;
        }
      });
    } catch (e) {
      if (seq != _seq) return;
      update(() {
        folderState = VisaFolderState.failed;
        folderNote = describeDriveError(e);
      });
    }
  }

  /// Uses the folder at [link] (a pasted Drive link or id).
  Future<bool> useLink(WidgetRef ref, String link) async {
    final seq = ++_seq;
    update(() {
      folderNote = null;
      folderState = VisaFolderState.finding;
    });
    try {
      final f = await ref.read(driveProvider).visaFolder(link);
      if (seq != _seq) return false;
      update(() {
        folder = f;
        folderState = VisaFolderState.found;
      });
      return true;
    } catch (e) {
      if (seq != _seq) return false;
      update(() {
        folderState = folder == null
            ? VisaFolderState.failed
            : VisaFolderState.found;
        final code = e is CloudException ? e.code : '';
        folderNote = switch (code) {
          'not_allowed' =>
            'That folder isn’t inside the clients folder in Drive.',
          'bad_request' => 'That isn’t a link to a Drive folder.',
          _ => describeDriveError(e),
        };
      });
      return false;
    }
  }
}

/// A visa country's name, short ("UK", "New Zealand").
String visaCountryName(String id) =>
    id == 'uk' ? 'UK' : taskCountry(id)?.label ?? '';

/// The country a Student tracker department names ("Application-
/// Australia" → australia), if one.
String? countryOfDepartment(String department) {
  final d = department.toLowerCase();
  for (final (id, words) in const [
    ('australia', ['australia']),
    ('germany', ['germany']),
    ('new_zealand', ['new zealand', 'nz']),
    ('uk', ['uk', 'united kingdom', 'britain', 'england']),
    ('canada', ['canada']),
    ('ireland', ['ireland']),
  ]) {
    for (final w in words) {
      if (RegExp('(^|[^a-z])${RegExp.escape(w)}([^a-z]|\$)').hasMatch(d)) {
        return id;
      }
    }
  }
  return null;
}

/// Assign a task › Visa: the client, country and visa, their Drive folder,
/// and the documents to check (from a saved list, changed for this
/// client if need be).
class VisaFields extends ConsumerStatefulWidget {
  const VisaFields({super.key, required this.controller, this.enabled = true});

  final VisaController controller;
  final bool enabled;

  @override
  ConsumerState<VisaFields> createState() => _VisaFieldsState();
}

class _VisaFieldsState extends ConsumerState<VisaFields> {
  VisaController get _v => widget.controller;
  final _type = TextEditingController();
  final _link = TextEditingController();
  bool _pasting = false;
  bool _savingList = false;
  String? _listNote;

  @override
  void initState() {
    super.initState();
    _type.text = _v.type;
    _v.addListener(_changed);
  }

  @override
  void dispose() {
    _v.removeListener(_changed);
    _type.dispose();
    _typeFocus.dispose();
    _link.dispose();
    super.dispose();
  }

  void _changed() {
    if (_type.text != _v.type) _type.text = _v.type;
    if (mounted) setState(() {});
  }

  /// The saved lists for the chosen country.
  List<VisaList> _listsFor(List<VisaList> all) => [
    for (final l in all)
      if (l.country == _v.country) l,
  ];

  VisaList? _savedFor(List<VisaList> all) {
    final t = _v.type.trim().toLowerCase();
    if (t.isEmpty) return null;
    return _listsFor(all).where((l) => l.type.toLowerCase() == t).firstOrNull;
  }

  void _pickClient(VisaClient c) {
    _v.update(() {
      _v.client = c;
      _v.country ??= countryOfDepartment(c.department);
    });
    _v.findFolder(ref, c);
  }

  void _pickType(String type, List<VisaList> all) {
    _v.update(() => _v.type = type);
    final saved = _savedFor(all);
    // A saved list fills the documents unless they were changed by hand.
    if (saved != null && (_v.items.isEmpty || !_v.changedFromList)) {
      _v.useList(saved);
    }
  }

  Future<void> _saveList(VisaList? existing) async {
    final country = _v.country;
    if (country == null || _v.type.trim().isEmpty || _v.items.isEmpty) return;
    setState(() {
      _savingList = true;
      _listNote = null;
    });
    try {
      final saved = await ref
          .read(dailyReportsProvider)
          .saveVisaList(
            VisaList(
              id: existing?.id,
              country: country,
              type: _v.type.trim(),
              items: _v.listItems,
            ),
          );
      ref.invalidate(visaListsProvider);
      if (!mounted) return;
      _v.update(() => _v.fromList = saved);
      setState(() {
        _savingList = false;
        _listNote =
            'Saved as the ${visaCountryName(country)} ${saved.type} list.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _savingList = false;
        _listNote = describeReportError(e);
      });
    }
  }

  Future<void> _deleteList(VisaList list) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete the ${list.type} list?'),
        content: const Text(
          'Tasks already given keep their documents. The list just won’t be '
          'offered any more.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep it'),
          ),
          FilledButton(
            key: const ValueKey('visa-list-delete-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    try {
      await ref.read(dailyReportsProvider).deleteVisaList(list.id!);
      ref.invalidate(visaListsProvider);
      if (!mounted) return;
      _v.update(() => _v.fromList = null);
      setState(() => _listNote = 'The ${list.type} list was deleted.');
    } catch (e) {
      if (mounted) setState(() => _listNote = describeReportError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final lists = ref.watch(visaListsProvider).value ?? const <VisaList>[];
    final saved = _savedFor(lists);
    return Column(
      key: const ValueKey('visa-fields'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('CLIENT', style: microLabel(theme)),
        const SizedBox(height: 6),
        if (_v.client == null)
          _ClientField(enabled: widget.enabled, onPicked: _pickClient)
        else
          _clientCard(theme, c),
        const SizedBox(height: 16),
        Text('COUNTRY', style: microLabel(theme)),
        const SizedBox(height: 6),
        CountryPicker(
          keyPrefix: 'visa-country',
          chosen: [?_v.country],
          onChanged: widget.enabled
              ? (ids) => _v.update(() {
                  final added = ids.where((x) => x != _v.country).firstOrNull;
                  _v.country = added ?? (ids.isEmpty ? null : _v.country);
                })
              : null,
        ),
        const SizedBox(height: 16),
        Text('VISA', style: microLabel(theme)),
        const SizedBox(height: 6),
        _typeField(theme, c, lists),
        const SizedBox(height: 16),
        Text('GOOGLE DRIVE FOLDER', style: microLabel(theme)),
        const SizedBox(height: 6),
        _folderCard(theme, c, muted),
        const SizedBox(height: 18),
        ChecklistEditor(
          key: const ValueKey('visa-documents'),
          title: 'Documents to check',
          documents: true,
          compactHeader: true,
          items: _v.items,
          enabled: widget.enabled,
          onChanged: (items) => _v.update(() => _v.items = items),
        ),
        const SizedBox(height: 6),
        Text(
          'Documents with words are ticked when a file with one of them in '
          'its name is in the folder, and unticked if it goes. The rest are '
          'ticked by hand.',
          style: muted,
        ),
        if (_v.country != null &&
            _v.type.trim().isNotEmpty &&
            _v.items.isNotEmpty)
          _listActions(theme, c, muted, saved),
      ],
    );
  }

  Widget _clientCard(ThemeData theme, Clarity c) {
    final client = _v.client!;
    return Container(
      key: const ValueKey('visa-client'),
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      child: Row(
        children: [
          Icon(AppTab.students.icon, size: 18, color: c.textSecondary),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  client.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (client.department.isNotEmpty)
                  Text(
                    client.department,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: c.textMuted,
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            key: const ValueKey('visa-client-clear'),
            tooltip: 'Choose someone else',
            visualDensity: VisualDensity.compact,
            onPressed: widget.enabled
                ? () => _v.update(() {
                    _v.client = null;
                    _v.folder = null;
                    _v.folderNote = null;
                    _v.folderState = VisaFolderState.none;
                  })
                : null,
            icon: const Icon(Icons.close, size: 18),
          ),
        ],
      ),
    );
  }

  Widget _typeField(ThemeData theme, Clarity c, List<VisaList> lists) {
    final types = [for (final l in _listsFor(lists)) l.type];
    return RawAutocomplete<String>(
      textEditingController: _type,
      focusNode: _typeFocus,
      optionsBuilder: (value) {
        final q = value.text.trim().toLowerCase();
        return [
          for (final t in types)
            if (q.isEmpty || t.toLowerCase().contains(q)) t,
        ];
      },
      onSelected: (t) => _pickType(t, lists),
      fieldViewBuilder: (context, controller, focus, _) => TextField(
        key: const ValueKey('visa-type'),
        controller: controller,
        focusNode: focus,
        enabled: widget.enabled,
        maxLength: 80,
        textCapitalization: TextCapitalization.words,
        onChanged: (t) => _pickType(t, lists),
        decoration: InputDecoration(
          isDense: true,
          counterText: '',
          hintText: types.isEmpty
              ? 'e.g. Student visa'
              : 'e.g. ${types.first} — or type another',
          prefixIcon: const Icon(Icons.badge_outlined, size: 18),
        ),
      ),
      optionsViewBuilder: (context, onSelected, options) {
        final list = options.toList();
        return Align(
          alignment: Alignment.topLeft,
          child: Material(
            key: const ValueKey('visa-type-options'),
            color: c.surfaceRaised,
            elevation: 6,
            shadowColor: Colors.black.withValues(alpha: .25),
            shape: RoundedRectangleBorder(
              side: BorderSide(color: c.border),
              borderRadius: BorderRadius.circular(Dt.rMd),
            ),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240, maxWidth: 420),
              child: ListView.builder(
                padding: const EdgeInsets.all(4),
                shrinkWrap: true,
                itemCount: list.length,
                itemBuilder: (context, i) {
                  final t = list[i];
                  final n =
                      lists
                          .where((l) => l.country == _v.country && l.type == t)
                          .firstOrNull
                          ?.items
                          .length ??
                      0;
                  final lit = AutocompleteHighlightedOption.of(context) == i;
                  return InkWell(
                    key: ValueKey('visa-type-option-$t'),
                    borderRadius: BorderRadius.circular(Dt.rSm),
                    onTap: () => onSelected(t),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: lit ? c.selectedBg : null,
                        borderRadius: BorderRadius.circular(Dt.rSm),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.checklist_rtl,
                            size: 17,
                            color: c.textSecondary,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              t,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Text(
                            n == 1 ? '1 document' : '$n documents',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: c.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }

  final _typeFocus = FocusNode(debugLabel: 'visa type');

  Widget _folderCard(ThemeData theme, Clarity c, TextStyle? muted) {
    final f = _v.folder;
    final state = _v.folderState;
    final Widget body;
    if (_v.client == null) {
      body = Text('Choose the client first.', style: muted);
    } else if (state == VisaFolderState.finding) {
      body = Row(
        children: [
          const SizedBox.square(
            dimension: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 10),
          Text('Looking in Google Drive…', style: muted),
        ],
      );
    } else if (state == VisaFolderState.offline) {
      body = Text(
        'Google Drive isn’t connected, so documents are ticked by hand. An '
        'admin connects it in Settings › Connections.',
        key: const ValueKey('visa-folder-offline'),
        style: muted,
      );
    } else if (f != null) {
      body = Row(
        children: [
          Icon(Icons.folder_outlined, size: 20, color: c.accent),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  f.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  f.pathText,
                  key: const ValueKey('visa-folder-path'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: muted,
                ),
              ],
            ),
          ),
        ],
      );
    } else {
      body = Text(
        _v.folderNote ??
            'No Drive folder is linked to ${_v.client!.name} yet. Paste its '
                'link, or open them in Student tracker to make one.',
        key: const ValueKey('visa-folder-none'),
        style: theme.textTheme.bodySmall?.copyWith(
          color: state == VisaFolderState.failed ? c.negativeFg : c.textMuted,
        ),
      );
    }
    final canPaste =
        _v.client != null &&
        state != VisaFolderState.finding &&
        state != VisaFolderState.offline &&
        widget.enabled;
    return Container(
      key: const ValueKey('visa-folder'),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: body),
              if (canPaste && !_pasting)
                TextButton(
                  key: const ValueKey('visa-folder-paste'),
                  onPressed: () => setState(() => _pasting = true),
                  child: Text(f == null ? 'Paste a link' : 'Change'),
                ),
            ],
          ),
          if (f != null && _v.folderNote != null) ...[
            const SizedBox(height: 6),
            Text(
              _v.folderNote!,
              style: theme.textTheme.bodySmall?.copyWith(color: c.negativeFg),
            ),
          ],
          if (_pasting && canPaste) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('visa-folder-link'),
                    controller: _link,
                    autofocus: true,
                    onSubmitted: (_) => _useLink(),
                    decoration: const InputDecoration(
                      isDense: true,
                      hintText: 'https://drive.google.com/drive/folders/…',
                      prefixIcon: Icon(Icons.link, size: 18),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  key: const ValueKey('visa-folder-use'),
                  onPressed: _useLink,
                  child: const Text('Use'),
                ),
                IconButton(
                  tooltip: 'Cancel',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(() {
                    _pasting = false;
                    _link.clear();
                  }),
                  icon: const Icon(Icons.close, size: 18),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _useLink() async {
    final text = _link.text.trim();
    if (text.isEmpty) return;
    final ok = await _v.useLink(ref, text);
    if (ok && mounted) {
      setState(() {
        _pasting = false;
        _link.clear();
      });
    }
  }

  Widget _listActions(
    ThemeData theme,
    Clarity c,
    TextStyle? muted,
    VisaList? saved,
  ) {
    final country = visaCountryName(_v.country!);
    final type = _v.type.trim();
    final same = saved != null && listEquals(saved.items, _v.listItems);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (saved != null && !same && _v.fromList?.id == saved.id)
            Text('Changed from the saved list.', style: muted),
          if (saved != null && !same && _v.fromList?.id != saved.id)
            TextButton.icon(
              key: const ValueKey('visa-list-use'),
              onPressed: widget.enabled ? () => _v.useList(saved) : null,
              icon: const Icon(Icons.playlist_add_check, size: 18),
              label: Text(
                'Use the saved list (${saved.items.length} documents)',
              ),
            ),
          if (!same)
            TextButton.icon(
              key: const ValueKey('visa-list-save'),
              onPressed: widget.enabled && !_savingList
                  ? () => _saveList(saved)
                  : null,
              icon: _savingList
                  ? const SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.bookmark_add_outlined, size: 18),
              label: Text(
                saved == null
                    ? 'Save as the $country $type list'
                    : 'Update the saved list',
              ),
            ),
          if (same)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.bookmark_outlined, size: 16, color: c.textMuted),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    'The saved $country $type list',
                    key: const ValueKey('visa-list-same'),
                    style: muted,
                  ),
                ),
              ],
            ),
          if (saved != null)
            TextButton(
              key: const ValueKey('visa-list-delete'),
              style: TextButton.styleFrom(foregroundColor: c.textMuted),
              onPressed: widget.enabled ? () => _deleteList(saved) : null,
              child: const Text('Delete list'),
            ),
          if (_listNote != null)
            Text(
              _listNote!,
              key: const ValueKey('visa-list-note'),
              style: muted,
            ),
        ],
      ),
    );
  }
}

/// Type a client's name; Student tracker's students show under it.
class _ClientField extends ConsumerStatefulWidget {
  const _ClientField({required this.enabled, required this.onPicked});

  final bool enabled;
  final ValueChanged<VisaClient> onPicked;

  @override
  ConsumerState<_ClientField> createState() => _ClientFieldState();
}

class _ClientFieldState extends ConsumerState<_ClientField> {
  final _text = TextEditingController();
  final _focus = FocusNode(debugLabel: 'visa client');
  bool _asked = false;

  /// Student tracker couldn't be read (asked again with Try again, never
  /// on its own).
  bool _failed = false;

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  List<VisaClient> _clients() {
    final data = ref.watch(studentsCacheProvider);
    if (data == null && !_asked) {
      _asked = true;
      final service = ref.read(studentsProvider);
      final cache = ref.read(studentsCacheProvider.notifier);
      Future(() async {
        try {
          cache.put(await service.read());
        } catch (_) {
          if (mounted) setState(() => _failed = true);
        }
      });
    }
    return [
      for (final s in data?.students ?? const <Student>[])
        if (s.name.trim().isNotEmpty)
          (rec: s.id, name: s.name.trim(), department: s.department),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    // Clients come from Student tracker: without it, say so.
    if (!ref.watch(availableAppTabsProvider).contains(AppTab.students)) {
      return Text(
        'Visa tasks are for clients in Student tracker, which this account '
        'can’t open. An admin can give access in Settings › Users.',
        key: const ValueKey('visa-client-no-access'),
        style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
      );
    }
    final clients = _clients();
    final loading = ref.watch(studentsCacheProvider) == null;
    if (loading && _failed) {
      return Row(
        key: const ValueKey('visa-client-failed'),
        children: [
          Expanded(
            child: Text(
              'Student tracker couldn’t be read. Check the connection.',
              style: theme.textTheme.bodySmall?.copyWith(color: c.negativeFg),
            ),
          ),
          TextButton(
            key: const ValueKey('visa-client-retry'),
            onPressed: () => setState(() {
              _failed = false;
              _asked = false;
            }),
            child: const Text('Try again'),
          ),
        ],
      );
    }
    return RawAutocomplete<VisaClient>(
      textEditingController: _text,
      focusNode: _focus,
      optionsViewOpenDirection: OptionsViewOpenDirection.mostSpace,
      displayStringForOption: (o) => o.name,
      optionsBuilder: (value) {
        final q = value.text.trim().toLowerCase();
        if (q.isEmpty) return const [];
        final starts = <VisaClient>[];
        final inside = <VisaClient>[];
        for (final s in clients) {
          final n = s.name.toLowerCase();
          if (n.startsWith(q) || n.split(' ').any((w) => w.startsWith(q))) {
            starts.add(s);
          } else if (n.contains(q)) {
            inside.add(s);
          }
        }
        return [...starts, ...inside].take(8);
      },
      onSelected: (s) {
        _text.clear();
        widget.onPicked(s);
      },
      fieldViewBuilder: (context, controller, focus, _) => TextField(
        key: const ValueKey('visa-client-field'),
        controller: controller,
        focusNode: focus,
        enabled: widget.enabled,
        textCapitalization: TextCapitalization.words,
        decoration: InputDecoration(
          isDense: true,
          hintText: loading
              ? 'Loading Student tracker…'
              : 'Type the client’s name (Student tracker)',
          prefixIcon: const Icon(Icons.person_search_outlined, size: 18),
        ),
      ),
      optionsViewBuilder: (context, onSelected, options) {
        final list = options.toList();
        return Align(
          alignment: Alignment.topLeft,
          child: Material(
            key: const ValueKey('visa-client-options'),
            color: c.surfaceRaised,
            elevation: 6,
            shadowColor: Colors.black.withValues(alpha: .25),
            shape: RoundedRectangleBorder(
              side: BorderSide(color: c.border),
              borderRadius: BorderRadius.circular(Dt.rMd),
            ),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280, maxWidth: 440),
              child: ListView.builder(
                padding: const EdgeInsets.all(4),
                shrinkWrap: true,
                itemCount: list.length,
                itemBuilder: (context, i) {
                  final o = list[i];
                  final lit = AutocompleteHighlightedOption.of(context) == i;
                  return InkWell(
                    key: ValueKey('visa-client-option-${o.rec}'),
                    borderRadius: BorderRadius.circular(Dt.rSm),
                    onTap: () => onSelected(o),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: lit ? c.selectedBg : null,
                        borderRadius: BorderRadius.circular(Dt.rSm),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            AppTab.students.icon,
                            size: 17,
                            color: c.textSecondary,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              o.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (o.department.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                o.department,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: c.textMuted,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}
