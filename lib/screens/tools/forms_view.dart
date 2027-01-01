import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart' show LaunchMode;

import '../../design/app_theme.dart';
import '../../services/client_files.dart';
import '../../services/converter/converter_files.dart';
import '../../services/converter/converter_jobs.dart' show ConvertedFile;
import '../../services/converter/converter_problem.dart';
import '../../services/form_previews.dart';
import '../../services/office_forms.dart';
import '../../state/app_state.dart' show uiPrefProvider;
import '../../widgets/launch_or_copy.dart';
import '../../widgets/parts/parts.dart';
import '../../widgets/phone_bits.dart';
import '../converter/converter_preview.dart';
import '../templates/message_client.dart' show whatsAppUri;
import 'form_editor.dart';
import 'form_picture.dart';
import 'tool_library.dart';

/// Tools › Forms: the forms the office sends to clients, looked at here and
/// sent on WhatsApp.
class FormsView extends ConsumerStatefulWidget {
  const FormsView({super.key});

  @override
  ConsumerState<FormsView> createState() => _FormsViewState();
}

/// How the forms are shown.
enum FormsLook { preview, list }

class _FormsViewState extends ConsumerState<FormsView> {
  final _query = TextEditingController();
  String? _topic;

  static const _lookKey = 'forms.look';
  late FormsLook _shown = ref
      .read(uiPrefProvider)
      .pick(_lookKey, FormsLook.values, FormsLook.preview);

  /// Files read already while this is open: sending one after looking at it
  /// doesn't read it again. Only the last one, so it stays light.
  (OfficeForm, Uint8List)? _read;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _say(String text) =>
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(text)));

  /// Does [what] with [f]'s file once it's read.
  Future<void> _with(
    OfficeForm f,
    Future<void> Function(String name, Uint8List bytes) what,
  ) async {
    final name = f.fileName!;
    try {
      var bytes = switch (_read) {
        // (Another file may have taken its place, of the same name.)
        (final was, final b)
            when was.id == f.id &&
                was.fileName == name &&
                was.changed == f.changed =>
          b,
        _ => null,
      };
      if (bytes == null) {
        bytes = await whileWorking<Uint8List>(
          context,
          title: 'Getting the form',
          work: (_) => ref.read(officeFormsServiceProvider).file(f.id),
        );
        _read = (f, bytes);
      }
      if (mounted) await what(name, bytes);
    } on ConverterProblem catch (e) {
      if (mounted) _say(e.message);
    } catch (e) {
      if (mounted) _say(describeFormError(e));
    }
  }

  Future<void> _save(String name, Uint8List bytes) async {
    if (await saveConverted(ConvertedFile(name, bytes)) != null && mounted) {
      _say('Saved $name.');
    }
  }

  Future<void> _send(OfficeForm f) async {
    final link = f.link;
    if (link == null) {
      return _with(f, (name, bytes) => sendToClient(context, name, bytes));
    }
    final words = '${f.name}\n$link';
    await openOrCopy(
      context,
      whatsAppUri(null, words),
      words,
      what: 'the link',
      mode: LaunchMode.externalApplication,
    );
  }

  Future<void> _look(OfficeForm f) async {
    if (f.link case final link?) {
      await openOrCopy(
        context,
        Uri.parse(link),
        link,
        mode: LaunchMode.externalApplication,
      );
      return;
    }
    await _with(
      f,
      (name, bytes) => showConverterPreview(
        context,
        ConvertedFile(name, bytes),
        actions: (_) => [
          if (opensFiles)
            AppButton(
              'Open',
              onPressed: () => _with(f, (name, bytes) async {
                if (!await openConverted(ConvertedFile(name, bytes))) {
                  _say('It couldn’t be opened. Save it first.');
                }
              }),
            ),
          AppButton(
            'Save a copy',
            key: const ValueKey('form-preview-save'),
            onPressed: () => _with(f, _save),
          ),
          AppButton(
            'Send on WhatsApp',
            key: const ValueKey('form-preview-send'),
            kind: ButtonKind.main,
            onPressed: () => _send(f),
          ),
        ],
      ),
    );
  }

  Future<void> _delete(OfficeForm f) async {
    final sure = await askToDelete(
      context,
      title: 'Delete “${f.name}”?',
      what: 'Nobody in the office can send it any more. This can’t be undone.',
      action: 'Delete form',
      actionKey: const ValueKey('form-delete-sure'),
    );
    if (!sure || !mounted) return;
    final previews = ref.read(formPreviewsProvider);
    try {
      await ref
          .read(officeFormsProvider.notifier)
          .change((s) => s.delete(f.id));
      previews.forget(f.id);
    } catch (e) {
      if (mounted) _say(describeFormError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final read = ref.watch(officeFormsProvider);
    final all = read.value;
    final topics = all?.topics ?? const <String>[];
    final topic = topics.contains(_topic) ? _topic : null;
    final found = [
      for (final f in all?.find(_query.text) ?? const <OfficeForm>[])
        if (topic == null || f.topic == topic) f,
    ];
    final mayEdit = all?.mayEdit ?? false;
    final add = AppButton(
      'Add a form',
      key: const ValueKey('forms-new'),
      kind: ButtonKind.main,
      icon: AppIcons.add,
      onPressed: () => showFormEditor(context, topic: topic),
    );
    return ToolLibrary(
      key: const ValueKey('forms-view'),
      search: _query,
      hint: 'Find a form',
      onSearch: () => setState(() {}),
      topics: topics,
      topic: topic,
      onTopic: (t) => setState(() => _topic = t),
      actions: [
        if (all != null && all.all.isNotEmpty)
          AppSegments<FormsLook>(
            key: const ValueKey('forms-look'),
            options: const [
              (FormsLook.preview, 'Preview', ValueKey('forms-look-preview')),
              (FormsLook.list, 'List', ValueKey('forms-look-list')),
            ],
            icons: const {
              FormsLook.preview: Icons.grid_view_outlined,
              FormsLook.list: Icons.view_agenda_outlined,
            },
            selected: _shown,
            onChanged: (look) {
              ref.read(uiPrefProvider).set(_lookKey, look.name);
              setState(() => _shown = look);
            },
          ),
        if (mayEdit) add,
      ],
      groups: [
        for (final (name, own) in inGroups(found, topics, (f) => f.topic))
          (name, [for (final f in own) _card(f, mayEdit)]),
      ],
      instead: all == null
          ? read.hasError
                ? LoadFailed(
                    describeFormError(read.error!),
                    centered: true,
                    onRetry: () async {
                      ref.invalidate(officeFormsProvider);
                      try {
                        await ref.read(officeFormsProvider.future);
                      } catch (_) {}
                    },
                  )
                : const AppLoading()
          : found.isNotEmpty
          ? null
          : EmptyMessage(
              icon: AppIcons.document,
              title: all.all.isEmpty ? 'No forms yet' : 'Nothing found',
              text: all.all.isNotEmpty
                  ? 'Try fewer letters, or another group.'
                  : mayEdit
                  ? 'Add the forms you send clients, as files or links.'
                  : 'An admin or a head of department adds them.',
            ),
    );
  }

  Widget _card(OfficeForm f, bool mayEdit) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final file = f.link == null;
    final facts = file
        ? '${f.kind} · ${sizeInWords(f.size)}'
        : Uri.tryParse(f.link!)?.host ?? f.link!;
    return ToolCard(
      key: ValueKey('form-card-${f.id}'),
      onTap: () => _look(f),
      top: _shown == FormsLook.preview
          ? FormPicture(f, face: FormFace(f, large: true))
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(top: Dt.s4, end: Dt.s8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_shown == FormsLook.list) ...[
                  FormFace(f),
                  const SizedBox(width: Dt.s12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        f.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall,
                      ),
                      Text(
                        facts,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Dt.tab(theme.textTheme.bodySmall!)
                            .copyWith(color: c.textMuted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (f.note.isNotEmpty)
            Padding(
              padding: const EdgeInsetsDirectional.only(top: Dt.s8, end: Dt.s8),
              child: Text(
                f.note,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: c.textSecondary,
                ),
              ),
            ),
          const SizedBox(height: Dt.s8),
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: AppButton(
                    'Send on WhatsApp',
                    key: ValueKey('form-send-${f.id}'),
                    size: ButtonSize.small,
                    icon: Icons.chat_outlined,
                    onPressed: () => _send(f),
                  ),
                ),
              ),
              PhoneMoreMenu(
                key: ValueKey('form-more-${f.id}'),
                items: [
                  if (file)
                    (
                      key: const ValueKey('form-save'),
                      icon: AppIcons.download,
                      label: 'Save a copy',
                      onTap: () => _with(f, _save),
                    )
                  else
                    (
                      key: const ValueKey('form-copy-link'),
                      icon: AppIcons.copyLink,
                      label: 'Copy the link',
                      onTap: () async {
                        await Clipboard.setData(ClipboardData(text: f.link!));
                        if (mounted) _say('Copied the link');
                      },
                    ),
                  if (mayEdit) ...[
                    (
                      key: const ValueKey('form-change'),
                      icon: AppIcons.change,
                      label: 'Change',
                      onTap: () => showFormEditor(context, now: f),
                    ),
                    (
                      key: const ValueKey('form-remove'),
                      icon: AppIcons.delete,
                      label: 'Delete',
                      onTap: () => _delete(f),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// What kind of form it is: a sheet of paper, a table, a picture or a page
/// online.
class FormFace extends StatelessWidget {
  const FormFace(this.form, {super.key, this.large = false});

  final OfficeForm form;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final (icon, tone) = switch (form.kind) {
      'Link' => (AppIcons.copyLink, Tone.blue),
      'PDF' => (Icons.picture_as_pdf_outlined, Tone.red),
      'XLSX' || 'XLS' || 'CSV' => (AppIcons.table, Tone.green),
      'JPG' || 'JPEG' || 'PNG' => (Icons.image_outlined, Tone.purple),
      _ => (AppIcons.document, Tone.blue),
    };
    final look = context.clarity.tone(tone);
    return Container(
      width: large ? 56 : 40,
      height: large ? 56 : 40,
      decoration: BoxDecoration(
        color: look.bg,
        borderRadius: BorderRadius.circular(large ? Dt.rMd : Dt.rSm),
      ),
      child: Icon(icon, size: large ? 28 : 20, color: look.fg),
    );
  }
}
