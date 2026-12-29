import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/services/app_services.dart';
import '../../app/services/speech.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import '../talk/talk_desk.dart';
import 'choice_sheet.dart';
import 'language_names.dart';
import 'live_calls_section.dart';
import 'voice_preferences.dart';

/// How the app listens and speaks.
class VoicePage extends ConsumerStatefulWidget {
  const VoicePage({super.key});

  @override
  ConsumerState<VoicePage> createState() => _VoicePageState();
}

class _VoicePageState extends ConsumerState<VoicePage> {
  late final Speech _speech = ref.read(speechProvider);
  late final TalkDesk _talks;
  late final Future<List<Voice>> _voices;

  /// Where the slider is while it is dragged.
  double? _dragging;

  @override
  void initState() {
    super.initState();
    _talks = ref.read(talkDeskProvider);
    _voices = _speech.voices();
    _voices.ignore();
  }

  @override
  void dispose() {
    // What an agent says in a talk goes on.
    if (_talks.now.value == null) unawaited(_speech.hush());
    super.dispose();
  }

  VoicePreferences get _choices =>
      VoicePreferences(ref.read(preferencesProvider));

  Future<void> _say() async {
    if (_talks.now.value != null) {
      return showFcNotice(context, context.words.chatSoundBusy);
    }
    final sample = context.words.settingsVoiceSample;
    try {
      await _speech.hush();
      await _speech.say(sample);
    } on SpeechUnavailable catch (error) {
      if (!mounted) return;
      final words = context.words;
      showFcNotice(
        context,
        error.obstacle == SpeechObstacle.offline
            ? words.settingsVoiceOffline
            : words.settingsVoiceCannot,
      );
    }
  }

  Future<void> _chooseVoice() async {
    final words = context.words;
    var voices = const <Voice>[];
    if (!await attempt(context, () async => voices = await _voices)) return;
    if (!mounted) return;
    voices = _sorted(voices);
    final picked = await showChoiceSheet<Voice?>(
      context,
      title: words.settingsVoiceVoice,
      chosen: voices.where((v) => v.id == _choices.voiceId.value).firstOrNull,
      choices: [
        (value: null, title: words.settingsVoiceSystem, subtitle: null),
        for (final voice in voices)
          (
            value: voice,
            title: voice.name,
            subtitle: languageName(voice.language),
          ),
      ],
    );
    if (picked == null || !mounted) return;
    _choices.voiceId.value = picked.value?.id;
    _choices.voiceName.value = picked.value?.name;
    unawaited(_say());
  }

  /// A phone has voices for dozens of languages. Those for the language of the
  /// user come first. Within one the phone tells the best first.
  List<Voice> _sorted(List<Voice> voices) {
    String base(String tag) => tag.split(RegExp('[-_]')).first.toLowerCase();
    final own = base(
      _choices.language.value ?? Localizations.localeOf(context).languageCode,
    );
    int rank(Voice voice) => own == base(voice.language) ? 0 : 1;
    return [
      for (final (_, voice)
          in [...voices.indexed]..sort((a, b) {
            final byRank = rank(a.$2).compareTo(rank(b.$2));
            if (byRank != 0) return byRank;
            final byLanguage = languageName(a.$2.language)
                .compareTo(languageName(b.$2.language));
            return byLanguage != 0 ? byLanguage : a.$1.compareTo(b.$1);
          }))
        voice,
    ];
  }

  Future<void> _chooseLanguage() async {
    final words = context.words;
    var known = const <String>[];
    if (!await attempt(
      context,
      () async => known = await _speech.languages(),
    )) {
      return;
    }
    if (!mounted) return;
    final tags = known.toSet().toList()
      ..sort((a, b) => languageName(a).compareTo(languageName(b)));
    final picked = await showChoiceSheet<String?>(
      context,
      title: words.settingsVoiceLanguage,
      chosen: _choices.language.value,
      choices: [
        (value: null, title: words.settingsVoiceSameAsPhone, subtitle: null),
        for (final tag in tags)
          (value: tag, title: languageName(tag), subtitle: null),
      ],
    );
    if (picked != null) _choices.language.value = picked.value;
  }

  String _rate(double speed) {
    final rounded = (speed * 100).round() / 100;
    final text = rounded == rounded.roundToDouble()
        ? rounded.round().toString()
        : rounded.toString();
    return context.words.settingsVoiceRate(text);
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final choices = VoicePreferences(ref.watch(preferencesProvider));
    choices.speedText.watch(context);
    final speed = _dragging ?? choices.speed;
    final language = choices.language.watch(context);
    final sendsDictated = choices.sendsDictated(
      isFromBefore: ref
          .watch(thisPhoneProvider)
          .state
          .watch(context)
          .isFromVersion1,
    );
    return FcPage(
      title: words.settingsVoice,
      grouped: true,
      slivers: [
        SliverToBoxAdapter(
          child: _Sample(speech: _speech, onPlay: _say),
        ),
        SliverToBoxAdapter(
          child: FcSection(
            header: words.settingsVoiceSpeaking,
            footer: words.settingsVoiceReadNote,
            children: [
              FcRow(
                icon: FcIcon.speaker,
                title: words.settingsVoiceVoice,
                value:
                    choices.voiceName.watch(context) ??
                    words.settingsVoiceSystem,
                onTap: _chooseVoice,
              ),
              FcRowSurface(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ExcludeSemantics(
                      child: Row(
                        children: [
                          Expanded(
                            child: WholeWords(
                              words.settingsVoiceSpeed,
                              style: context.type.body,
                            ),
                          ),
                          WholeWords(
                            _rate(speed),
                            style: context.type.body.copyWith(
                              color: context.colors.textSecondary,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    FcSlider(
                      value: speed,
                      min: 0.5,
                      max: 2,
                      divisions: 6,
                      label: words.settingsVoiceSpeed,
                      format: _rate,
                      onChanged: (value) => setState(() => _dragging = value),
                      onChangeEnd: (value) {
                        _choices.speed = value;
                        setState(() => _dragging = null);
                        unawaited(_say());
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        SliverToBoxAdapter(
          child: FcSection(
            header: words.settingsVoiceListening,
            children: [
              FcRow(
                icon: FcIcon.mic,
                title: words.settingsVoiceLanguage,
                value: language == null
                    ? words.settingsVoiceSameAsPhone
                    : languageName(language),
                onTap: _chooseLanguage,
              ),
              FcSwitchRow(
                icon: FcIcon.send,
                title: words.settingsVoiceSendDictated,
                subtitle: words.settingsVoiceSendDictatedNote,
                value: sendsDictated.watch(context),
                onChanged: (value) => sendsDictated.value = value,
              ),
            ],
          ),
        ),
        const SliverToBoxAdapter(child: LiveCallsSection()),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    );
  }
}

/// The agent that speaks, and the button that makes it.
class _Sample extends StatelessWidget {
  const _Sample({required this.speech, required this.onPlay});

  final Speech speech;
  final Future<void> Function() onPlay;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final speaking = speech.isSpeaking.watch(context);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: FcSpace.x4,
        vertical: FcSpace.x6,
      ),
      child: Column(
        spacing: FcSpace.x4,
        children: [
          AgentOrb(
            hue: AgentHue.wing,
            size: FcSpace.x12 * 2,
            state: speaking ? OrbState.listening : OrbState.idle,
            level: speech.voiceLevel,
          ),
          FcButton(
            label: speaking ? words.settingsVoiceStop : words.settingsVoicePlay,
            icon: speaking ? FcIcon.stop : FcIcon.play,
            kind: FcButtonKind.secondary,
            onPressed: speaking
                ? () => unawaited(speech.hush())
                : () => unawaited(onPlay()),
          ),
        ],
      ),
    );
  }
}
