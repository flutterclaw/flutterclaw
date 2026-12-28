/// Tokens and components of FlutterClaw for iOS and Android.
///
/// One set of components with one constructor each. What they are made of
/// depends on the platform: Liquid Glass and the Human Interface Guidelines on
/// iOS, Material 3 Expressive on Android. See docs/architecture/design.md.
library;

// App: root, navigation, pages, system dialogs.
export 'src/app/app.dart';
export 'src/app/bar_item.dart';
export 'src/app/bare_page.dart';
export 'src/app/first_ground.dart';
export 'src/app/layout.dart' show FcLayout, FcNavigation;
export 'src/app/native/glass_surface.dart';
export 'src/app/native/native_dialogs.dart';
export 'src/app/page.dart';
export 'src/app/panes.dart';
export 'src/app/route.dart';
export 'src/app/shell.dart';
export 'src/app/strings.dart';
// Chat: Markdown, messages, work, cards, composer, transcript, voice.
export 'src/chat/attachments/attachment.dart';
export 'src/chat/attachments/chip.dart';
export 'src/chat/attachments/file_card.dart';
export 'src/chat/attachments/grid.dart';
export 'src/chat/attachments/sound.dart';
export 'src/chat/attachments/viewer.dart';
export 'src/chat/attachments/voice_message.dart';
export 'src/chat/cards/approval_card.dart';
export 'src/chat/cards/button_row.dart' show ButtonRow, answerSize;
export 'src/chat/cards/card_frame.dart' show CardFrame;
export 'src/chat/cards/decision.dart';
export 'src/chat/cards/device_request_card.dart';
export 'src/chat/cards/more_options.dart'
    show FcApprovalOption, MoreOptionsButton;
export 'src/chat/cards/preview.dart';
export 'src/chat/cards/question.dart';
export 'src/chat/cards/question_card.dart';
export 'src/chat/composer/completion.dart';
export 'src/chat/composer/composer.dart';
export 'src/chat/composer/connection_strip.dart';
export 'src/chat/composer/controller.dart';
export 'src/chat/composer/dictation.dart' show FcDictation;
export 'src/chat/composer/helpers_dock.dart';
export 'src/chat/composer/pill.dart' show FcComposerPill;
export 'src/chat/composer/queue_strip.dart';
export 'src/chat/empty/chat_empty.dart';
export 'src/chat/empty/suggestions.dart';
export 'src/chat/markdown/markdown.dart';
export 'src/chat/messages/failure.dart';
export 'src/chat/messages/marks.dart';
export 'src/chat/messages/reply.dart';
export 'src/chat/messages/user_bubble.dart';
export 'src/chat/output/code_block.dart' show FcCodeBlock;
export 'src/chat/output/diff.dart';
export 'src/chat/output/table.dart' show FcTableView;
export 'src/chat/output/terminal.dart';
export 'src/chat/quiet.dart' show FlushText, arrowSize, quietTint;
export 'src/chat/reply_stream.dart';
export 'src/chat/selection.dart';
export 'src/chat/strings.dart';
export 'src/chat/transcript/transcript.dart';
export 'src/chat/voice/captions.dart' show FcCaption;
export 'src/chat/voice/voice_view.dart';
export 'src/chat/work/entry.dart';
export 'src/chat/work/live_work.dart';
export 'src/chat/work/step_view.dart' show FcWorkStep;
export 'src/chat/work/thought.dart' show FcThought;
export 'src/chat/work/work.dart' show FcWork;
// Controls: buttons, fields, lists, overlays, feedback, the orb.
export 'src/controls/action.dart';
export 'src/controls/announce.dart';
export 'src/controls/balanced_text.dart';
export 'src/controls/button.dart';
export 'src/controls/chip.dart';
export 'src/controls/choice.dart';
export 'src/controls/feedback/emblem.dart';
export 'src/controls/feedback/indicators.dart';
export 'src/controls/feedback/progress.dart';
export 'src/controls/feedback/skeleton.dart';
export 'src/controls/feedback/spinner.dart';
export 'src/controls/feedback/surfaces.dart';
export 'src/controls/fields/text_field.dart';
export 'src/controls/ground.dart' show InCard;
export 'src/controls/haptics.dart';
export 'src/controls/identity/agent_orb.dart';
export 'src/controls/identity/orb_light.dart';
export 'src/controls/lists/plain_row.dart';
export 'src/controls/lists/row.dart';
export 'src/controls/lists/row_arrow.dart';
export 'src/controls/lists/row_surface.dart';
export 'src/controls/lists/row_tile.dart' show FcTileRole;
export 'src/controls/lists/rows.dart';
export 'src/controls/lists/section.dart';
export 'src/controls/lists/swipe.dart';
export 'src/controls/one_line.dart';
export 'src/controls/overlays/dialogs.dart';
export 'src/controls/overlays/menu.dart';
export 'src/controls/overlays/notice.dart';
export 'src/controls/overlays/pickers.dart';
export 'src/controls/overlays/sheet.dart';
export 'src/controls/tappable.dart' show TappableSurface;
export 'src/controls/toggles.dart';
export 'src/foundation/colors.dart';
export 'src/foundation/direction.dart';
export 'src/foundation/icons.dart';
export 'src/foundation/large_text.dart';
export 'src/foundation/metrics.dart';
export 'src/foundation/motion.dart';
export 'src/foundation/palette.dart';
export 'src/foundation/platform_themes.dart';
export 'src/foundation/theme.dart';
export 'src/foundation/type.dart';
export 'src/foundation/whole_words.dart' show WholeWords;
// Motion shared by the components.
export 'src/material/motion.dart';
export 'src/material/soft_size.dart';
export 'src/material/spring_shape.dart';
export 'src/material/states.dart';
