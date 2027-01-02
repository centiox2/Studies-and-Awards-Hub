part of 'app_insights_screen.dart';

String _memory(int mb) => '${(mb / 1024).round()} GB';
String _seconds(int ms) => '${(ms / 1000).toStringAsFixed(1)} s';

enum _DeviceFilter { all, slow, old }

/// The devices the app runs on, and how well: what a slow one has that the
/// others don't.
class _Devices extends ConsumerStatefulWidget {
  const _Devices();

  @override
  ConsumerState<_Devices> createState() => _DevicesState();
}

class _DevicesState extends ConsumerState<_Devices> {
  _DeviceFilter _only = _DeviceFilter.all;

  @override
  Widget build(BuildContext context) {
    final asked = ref.watch(appDevicesProvider);
    final all = asked.value;
    if (all == null) {
      return asked.hasError
          ? _Failed(asked.error!, () => ref.refresh(appDevicesProvider.future))
          : const _Loading();
    }
    if (all.isEmpty) {
      return const ClarityCard(
        child: EmptyMessage(
          icon: Icons.devices_outlined,
          title: 'No devices yet',
          text:
              'Each shows once someone signs in on it with this version, and '
              'says how the app runs a few minutes later.',
        ),
      );
    }
    final known = [
      for (final d in all)
        if (d.factsAt != null) d,
    ];
    final slow = [
      for (final d in all)
        if (d.struggles) d,
    ]..sort((a, b) => b.strain.compareTo(a.strain));
    final old = [
      for (final d in all)
        if (d.factsAt != null && d.version != AppInfo.version) d,
    ];
    final shown = switch (_only) {
      _DeviceFilter.all => all,
      _DeviceFilter.slow => slow,
      _DeviceFilter.old => old,
    };
    final starts = [for (final d in known) ?d.startMs]..sort();
    final memory = [for (final d in known) ?d.appMb]..sort();
    String middle(List<int> of, String Function(int) says) =>
        of.isEmpty ? '–' : says(of[of.length ~/ 2]);
    return LayoutBuilder(
      builder: (context, box) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          KpiGrid(
            minWidth: box.maxWidth >= 860 ? 200 : 150,
            children: [
              KpiCard(
                label: 'Devices',
                value: count(all.length),
                caption: many(
                  {for (final d in all) d.who}.length,
                  'person',
                  'people',
                ),
              ),
              KpiCard(
                label: 'Time to open',
                value: middle(starts, _seconds),
                caption: starts.isEmpty
                    ? 'Not known yet'
                    : 'Half are faster, half slower',
              ),
              KpiCard(
                label: 'Memory the app uses',
                value: middle(memory, (m) => '$m MB'),
                caption: memory.isEmpty
                    ? 'Not known yet'
                    : 'In the middle; ${memory.last} MB at most',
              ),
              KpiCard(
                label: 'Little memory',
                value: count(known.where((d) => d.littleMemory).length),
                caption: 'Less than 8 GB in all',
              ),
            ],
          ),
          const SizedBox(height: Dt.s16),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: AppSegments<_DeviceFilter>(
              options: [
                (
                  _DeviceFilter.all,
                  'All (${all.length})',
                  const ValueKey('devices-all'),
                ),
                (
                  _DeviceFilter.slow,
                  'Slow (${slow.length})',
                  const ValueKey('devices-slow'),
                ),
                (
                  _DeviceFilter.old,
                  'Older version (${old.length})',
                  const ValueKey('devices-old'),
                ),
              ],
              selected: _only,
              onChanged: (v) => setState(() => _only = v),
            ),
          ),
          const SizedBox(height: Dt.s16),
          if (shown.isEmpty)
            ClarityCard(
              child: EmptyMessage(
                icon: Icons.check,
                title: _only == _DeviceFilter.slow
                    ? 'None are slow'
                    : 'All on the newest version',
                text: _only == _DeviceFilter.slow
                    ? 'The app opens within six seconds and moves smoothly '
                          'on every device that said how it runs.'
                    : 'Every device that said how it runs has '
                          '${AppInfo.version}.',
              ),
            )
          else
            AppRows(
              children: [
                for (final d in shown)
                  AppListRow(
                    key: ValueKey('device-${d.id}'),
                    leading: Icon(
                      _platformIcon(
                        d.platform.isNotEmpty
                            ? d.platform
                            : d.name.contains('phone')
                            ? 'android'
                            : '',
                      ),
                      size: 20,
                      color: context.clarity.textMuted,
                    ),
                    title: '${d.who} · ${_deviceName(d)}',
                    second: [
                      if (d.model.isNotEmpty) d.model,
                      if (d.memoryMb != null) _memory(d.memoryMb!),
                      if (d.startMs != null) 'opens in ${_seconds(d.startMs!)}',
                      if (d.factsAt == null) 'hasn’t said how it runs',
                    ].join(' · '),
                    trailing: [
                      if (d.state == 'waiting')
                        const AppTag('Waits to be let in', tone: Tone.amber)
                      else if (d.state == 'refused')
                        const AppTag('Turned away', tone: Tone.red),
                      if (d.struggles) const AppTag('Slow', tone: Tone.amber),
                      if (d.version.isNotEmpty)
                        StatusWord(
                          d.version,
                          tone: d.version == AppInfo.version
                              ? Tone.neutral
                              : Tone.amber,
                        ),
                      Text(
                        'Seen ${_whenSeen(d.last)}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                    onTap: () => showAppWindow<void>(
                      context: context,
                      builder: (_) => _DeviceWindow(d),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

/// "OFFICE-PC" of "Windows PC · OFFICE-PC".
String _deviceName(AppDevice d) =>
    d.name.isEmpty ? 'Unknown device' : d.name.split(' · ').last;

class _DeviceWindow extends ConsumerWidget {
  const _DeviceWindow(this.d);

  final AppDevice d;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final facts = <(String, String)>[
      ('Person', d.who),
      if (d.model.isNotEmpty) ('Model', d.model),
      if (d.system.isNotEmpty) ('System', d.system),
      if (d.processor.isNotEmpty)
        (
          'Processor',
          '${d.processor}${d.cores == null ? '' : ', ${d.cores} cores'}',
        ),
      if (d.memoryMb != null) ('Memory', _memory(d.memoryMb!)),
      if (d.screen.isNotEmpty) ('Screen', d.screen),
      if (d.version.isNotEmpty) ('App version', d.version),
      if (d.startMs != null) ('Time to open', _seconds(d.startMs!)),
      if (d.appMb != null)
        (
          'App’s memory',
          '${d.appMb} MB${d.appPeakMb == null ? '' : ', ${d.appPeakMb} MB at most'}',
        ),
      if (d.lateFrames != null)
        (
          'Stutter',
          d.lateFrames! == 0
              ? 'None'
              : '${(d.lateFrames! / 10).toStringAsFixed(1)}% of what was drawn '
                    'came late',
        ),
      if (d.first != null)
        ('First seen', DateFormat('d MMMM y').format(d.first!)),
      (
        'Last seen',
        '${_whenSeen(d.last)}${d.signedIn ? '' : ', signed out since'}',
      ),
    ];
    final why = [
      if (d.slowStart)
        'The app takes ${_seconds(d.startMs!)} to open here. '
            '${d.littleMemory ? 'The little memory is a likely reason.' : 'An old hard disk or many programs starting with the computer are the usual reasons.'}',
      if (d.stutters)
        'Moving and scrolling stutter here. Settings › You › Theme has “Less '
            'movement”, which helps on a slow device.',
    ];
    return AppWindow(
      key: const ValueKey('device-window'),
      title: _deviceName(d),
      cancel: 'Close',
      main: d.state == 'waiting'
          ? AppButton(
              'Let in, or turn away',
              key: const ValueKey('device-rules'),
              kind: ButtonKind.main,
              onPressed: () {
                Navigator.of(context).pop();
                _openSetting(ref, 'sign-in-rules');
              },
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (why.isNotEmpty) ...[
            AppNote(
              tone: Tone.amber,
              icon: Icons.speed_outlined,
              title: 'The app is slow here',
              text: why.join(' '),
            ),
            const SizedBox(height: Dt.s12),
          ],
          for (final (name, value) in facts) _Fact(name, value),
          if (d.factsAt == null)
            const Padding(
              padding: EdgeInsets.only(top: Dt.s12),
              child: AppNote(
                tone: Tone.neutral,
                title: 'It hasn’t said how it runs yet',
                text:
                    'It does so a few minutes after the app is opened, from '
                    'version 4.0 on.',
              ),
            ),
        ],
      ),
    );
  }
}

/// "Memory    8 GB".
class _Fact extends StatelessWidget {
  const _Fact(this.name, this.value);

  final String name;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Dt.s4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: MediaQuery.textScalerOf(context).scale(112),
            child: TrText(name, style: theme.textTheme.bodySmall),
          ),
          Expanded(
            child: Text(
              value,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: context.clarity.text,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Opens Settings at [id] (settingPlaces).
void _openSetting(WidgetRef ref, String id) {
  ref
      .read(settingsCategoryRequestProvider.notifier)
      .open('${settingPlaces[id]!.part}/$id');
  ref.read(navTabProvider.notifier).set(AppTab.settings);
}
