import '../../local/this_phone.dart';
import '../../words/words.dart';

extension MediaWords on Words {
  String mediaTitle(MediaTask task) => switch (task) {
    MediaTask.transcribe => accountsVoiceNotes,
    MediaTask.makeImages => accountsPictures,
  };

  /// [company] is the name of the account of [choice].
  String mediaChoice(MediaTask task, MediaChoice choice, String company) =>
      switch (choice) {
        MediaChoice.automatic => accountsMediaAuto,
        MediaChoice.thisPhone => accountsMediaPhone,
        MediaChoice.never =>
          task == MediaTask.transcribe
              ? accountsVoiceNever
              : accountsPicturesNever,
        _ => company,
      };
}
