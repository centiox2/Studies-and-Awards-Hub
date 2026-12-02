import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/cloud/cloud_api.dart';
import '../../services/news_service.dart';
import '../../widgets/clarity.dart';
import '../../widgets/panels.dart';

/// Admin: the News AI's own Gemini key, model and daily research. The key
/// goes to the server's vault and is never shown again.
class NewsAiSettings extends ConsumerStatefulWidget {
  const NewsAiSettings({super.key});
  @override
  ConsumerState<NewsAiSettings> createState() => _NewsAiSettingsState();
}

class _NewsAiSettingsState extends ConsumerState<NewsAiSettings> {
  final _key = TextEditingController();
  final _model = TextEditingController();
  bool _seeded = false, _enabled = false, _busy = false, _replacing = false;
  bool _error = false;
  String? _message;

  @override
  void dispose() {
    _key.dispose();
    _model.dispose();
    super.dispose();
  }

  Future<void> _save({required bool configured}) async {
    if (_busy) return;
    final replacement = _key.text.trim();
    setState(() {
      _busy = true;
      _message = null;
      _error = false;
    });
    try {
      await ref
          .read(newsServiceProvider)
          .configureAi(enabled: _enabled, model: _model.text, key: replacement);
      if (!mounted) return;
      _key.clear();
      final confirmed = await ref.refresh(newsAiSettingsProvider.future);
      ref.invalidate(newsTodayProvider);
      if (!mounted) return;
      final missing =
          (configured || replacement.isNotEmpty) &&
          confirmed['configured'] != true;
      setState(() {
        _replacing = false;
        _error = missing;
        _message = missing
            ? 'Settings saved, but the server reports no News AI key.'
            : 'News AI settings saved.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = true;
        _message = switch (error) {
          CloudException(code: 'news_ai_key_required') =>
            'Add a Gemini API key to turn on the daily research.',
          CloudException(code: 'invalid_key') =>
            'Check the Gemini API key and try again.',
          CloudException(code: 'invalid_model') =>
            'Enter a valid Gemini model name.',
          _ => newsErrorMessage(error),
        };
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return AppPanel(
      key: const ValueKey('news-ai-settings'),
      title: 'News AI',
      child: Material(
        color: Colors.transparent,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: ref
              .watch(newsAiSettingsProvider)
              .when(
                loading: () => const LinearProgressIndicator(),
                error: (error, _) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(newsErrorMessage(error)),
                    TextButton(
                      onPressed: () => ref.invalidate(newsAiSettingsProvider),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
                data: (data) {
                  final configured = data['configured'] == true;
                  if (!_seeded) {
                    _enabled = data['enabled'] == true;
                    _model.text = '${data['model'] ?? ''}';
                    _seeded = true;
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'A separate Gemini key for the News page. It searches '
                        'the web at 6:40 am and 1:40 pm (Nairobi) for news '
                        'that could help or hurt the agency, checks each '
                        'link and date, and writes the Today brief.',
                      ),
                      const SizedBox(height: 12),
                      SwitchListTile(
                        key: const ValueKey('news-ai-enabled'),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Research the news twice a day'),
                        value: _enabled,
                        onChanged: _busy
                            ? null
                            : (v) => setState(() => _enabled = v),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            'Gemini API key',
                            style: theme.textTheme.titleSmall,
                          ),
                          StatusPill(
                            configured ? 'Key saved' : 'Key required',
                            tone: configured
                                ? PillTone.positive
                                : PillTone.warning,
                          ),
                          if (configured)
                            TextButton(
                              onPressed: _busy
                                  ? null
                                  : () => setState(() {
                                      _replacing = !_replacing;
                                      if (!_replacing) _key.clear();
                                    }),
                              child: Text(
                                _replacing
                                    ? 'Cancel replacement'
                                    : 'Replace key',
                              ),
                            ),
                        ],
                      ),
                      if (!configured || _replacing) ...[
                        const SizedBox(height: 8),
                        TextField(
                          key: const ValueKey('news-ai-key'),
                          controller: _key,
                          enabled: !_busy,
                          obscureText: true,
                          enableSuggestions: false,
                          autocorrect: false,
                          decoration: const InputDecoration(
                            labelText: 'New API key',
                            helperText:
                                'Use a key with Google Search grounding. It is '
                                'kept on the server and never shown again.',
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      TextField(
                        key: const ValueKey('news-ai-model'),
                        controller: _model,
                        enabled: !_busy,
                        decoration: const InputDecoration(
                          labelText: 'Gemini model',
                        ),
                      ),
                      const SizedBox(height: 16),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: FilledButton(
                          key: const ValueKey('news-ai-save'),
                          onPressed: _busy
                              ? null
                              : () => _save(configured: configured),
                          child: Text(
                            _busy ? 'Saving…' : 'Save News AI settings',
                          ),
                        ),
                      ),
                      if (_message != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              _message!,
                              style: TextStyle(
                                color: _error ? c.negativeFg : c.positiveFg,
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
        ),
      ),
    );
  }
}
