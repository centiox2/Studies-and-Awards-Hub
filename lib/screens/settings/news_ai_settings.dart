import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/cloud/cloud_api.dart';
import '../../services/news_service.dart';
import '../../widgets/motion.dart';
import '../../widgets/clarity.dart';
import '../../widgets/panels.dart';

/// Admin: which AI researches the news (Gemini, or a model on OpenRouter
/// such as Perplexity's Sonar), its key, model and the daily research.
/// Each provider's key goes to the server's vault and is never shown again.
class NewsAiSettings extends ConsumerStatefulWidget {
  const NewsAiSettings({super.key});
  @override
  ConsumerState<NewsAiSettings> createState() => _NewsAiSettingsState();
}

class _NewsAiSettingsState extends ConsumerState<NewsAiSettings> {
  final _key = TextEditingController();
  final _geminiModel = TextEditingController();
  final _openRouterModel = TextEditingController();
  String _provider = 'gemini';
  bool _seeded = false, _enabled = false, _busy = false, _replacing = false;
  bool _error = false;
  String? _message;

  bool get _openRouter => _provider == 'openrouter';
  String get _providerName => _openRouter ? 'OpenRouter' : 'Gemini';
  TextEditingController get _model =>
      _openRouter ? _openRouterModel : _geminiModel;

  @override
  void dispose() {
    _key.dispose();
    _geminiModel.dispose();
    _openRouterModel.dispose();
    super.dispose();
  }

  static bool _keySaved(Map<String, dynamic> data, String provider) =>
      provider == 'openrouter'
      ? data['openrouter_configured'] == true
      : (data['gemini_configured'] ?? data['configured']) == true;

  Future<void> _save({required bool configured}) async {
    if (_busy) return;
    final replacement = _key.text.trim();
    final provider = _provider;
    setState(() {
      _busy = true;
      _message = null;
      _error = false;
    });
    try {
      await ref
          .read(newsServiceProvider)
          .configureAi(
            enabled: _enabled,
            model: _model.text,
            key: replacement,
            provider: provider,
          );
      if (!mounted) return;
      _key.clear();
      final confirmed = await ref.refresh(newsAiSettingsProvider.future);
      ref.invalidate(newsTodayProvider);
      if (!mounted) return;
      final missing =
          (configured || replacement.isNotEmpty) &&
          !_keySaved(confirmed, provider);
      setState(() {
        _replacing = false;
        _error = missing;
        _message = missing
            ? 'Settings saved, but the server reports no '
                  '${provider == 'openrouter' ? 'OpenRouter' : 'Gemini'} key.'
            : 'News AI settings saved.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = true;
        _message = switch (error) {
          CloudException(code: 'news_ai_key_required') =>
            'Add an $_providerName API key to turn on the daily research.',
          CloudException(code: 'invalid_key') =>
            'Check the $_providerName API key and try again.',
          CloudException(code: 'invalid_model') =>
            _openRouter
                ? 'Enter the model id as OpenRouter shows it, for example '
                      'perplexity/sonar.'
                : 'Enter a valid Gemini model name.',
          CloudException(code: 'invalid_provider') =>
            'Choose Gemini or OpenRouter.',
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
      icon: Icons.newspaper_outlined,
      trailing: switch (ref.watch(newsAiSettingsProvider).value) {
        null => null,
        final d => d['enabled'] == true ? 'On, twice a day' : 'Off',
      },
      child: Material(
        color: Colors.transparent,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: ref
              .watch(newsAiSettingsProvider)
              .when(
                loading: () => const Skeleton(lines: 4),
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
                  if (!_seeded) {
                    _enabled = data['enabled'] == true;
                    _provider = data['provider'] == 'openrouter'
                        ? 'openrouter'
                        : 'gemini';
                    _geminiModel.text = '${data['model'] ?? ''}';
                    _openRouterModel.text = '${data['openrouter_model'] ?? ''}';
                    _seeded = true;
                  }
                  final configured = _keySaved(data, _provider);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'The AI for the News page, with its own key. It '
                        'searches the web at 6:40 am and 1:40 pm (Nairobi) '
                        'for news that could help or hurt the agency, '
                        'checks each link and date, and writes the Today '
                        'brief.',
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
                      Text('Provider', style: theme.textTheme.titleSmall),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: SegmentedButton<String>(
                          key: const ValueKey('news-ai-provider'),
                          segments: const [
                            ButtonSegment(
                              value: 'gemini',
                              label: Text('Gemini'),
                            ),
                            ButtonSegment(
                              value: 'openrouter',
                              label: Text('OpenRouter'),
                            ),
                          ],
                          selected: {_provider},
                          onSelectionChanged: _busy
                              ? null
                              : (v) => setState(() {
                                  _provider = v.first;
                                  _replacing = false;
                                  _key.clear();
                                  _message = null;
                                }),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _openRouter
                            ? 'Runs the model you name on OpenRouter. '
                                  'Perplexity models (such as '
                                  'perplexity/sonar) search the web and '
                                  'list their sources; with other models '
                                  'the brief sorts only the collected '
                                  'articles. Free models have tight daily '
                                  'limits.'
                            : 'Gemini with Google Search. If the key\'s '
                                  'plan doesn\'t allow Google Search, the '
                                  'brief sorts only the collected articles.',
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            '$_providerName API key',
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
                          decoration: InputDecoration(
                            labelText: 'New API key',
                            helperText: _openRouter
                                ? 'From openrouter.ai/keys. It is kept on the '
                                      'server and never shown again.'
                                : 'Use a key with Google Search grounding. '
                                      'It is kept on the server and never '
                                      'shown again.',
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      TextField(
                        key: ValueKey('news-ai-model-$_provider'),
                        controller: _model,
                        enabled: !_busy,
                        decoration: InputDecoration(
                          labelText: '$_providerName model',
                          hintText: _openRouter
                              ? 'perplexity/sonar'
                              : 'gemini-3.5-flash-lite',
                          helperText: _openRouter
                              ? 'The model id as OpenRouter shows it, '
                                    'including any :free ending.'
                              : null,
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
