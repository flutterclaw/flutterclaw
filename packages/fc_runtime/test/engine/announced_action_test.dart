import 'package:fc_runtime/src/engine/announced_action.dart';
import 'package:test/test.dart';

void main() {
  group('an announcement:', () {
    for (final text in const [
      "I'll check your calendar. Let me now read the events.",
      'I’ll now look up the weather:',
      "Okay, I'll read the file now.",
      "The folder has three files.\n\nNow I'll open the first one…",
      'Now let me **search** for it.',
      'Voy a revisar tu calendario ahora.',
      'Ahora voy a buscar los vuelos.',
      'Encontré el archivo. Déjame leerlo ahora mismo.',
      'Agora vou verificar a sua agenda.',
      'Vou abrir o arquivo agora.',
      'Je vais maintenant lire le fichier.',
      'Ich schaue jetzt in deinen Kalender.',
      'Ich werde jetzt die Datei öffnen.',
      'Ora controllo il calendario.',
      "I'll go ahead and create the file now.",
      'Let me go ahead and check that now.',
      'Vou procurar no seu calendário agora.',
      'Agora vou procurar no Google.',
    ]) {
      test(text, () => expect(announcesAction(text), isTrue));
    }
  });

  group('no announcement:', () {
    final texts = [
      '',
      'Two meetings today.',
      "I'll remember that.",
      "I'll remember that now.",
      "I'll let you know.",
      "Done. I'll remind you tomorrow at nine.",
      "From now on I'll answer in Spanish.",
      "Now I'll always start with the weather.",
      "Okay, I'll stop now.",
      "I'll wait now.",
      'Let me know what you think.',
      "If you want, I'll read the other files now.",
      "Once you confirm, I'll send it now.",
      "I'll send it now. Is that all right?",
      'Shall I read the events now?',
      'I will not send anything now.',
      'I will delete nothing now.',
      "I'm going to hold off on sending it for now.",
      "The price has not changed. I'll skip the message for now.",
      "The shop is closed. I'll pause here for now.",
      "Please approve the message above. I'll send it now.",
      "I'll send it now, just say the word.",
      "Is that all right? I'll delete them now.",
      'Ich werde jetzt nichts löschen.',
      'Soll ich? Ich werde jetzt alles löschen.',
      '¿Te parece bien? Voy a borrarlo ahora.',
      'No voy a enviar nada ahora.',
      'No voy a borrarlo ahora.',
      "Say go ahead and I'll send it now.",
      'Voy a dejarlo así por ahora.',
      'Não vou enviar agora.',
      'Je ne vais rien envoyer maintenant.',
      'Je vais maintenant ne rien envoyer.',
      'Adesso non controllo il calendario.',
      "I'll read the file now. It says that the shop is closed.",
      "Now I'll sum it up: you have two meetings.",
      'It is raining now.',
      'The file is ready now.',
      'Here is the list:',
      'Mañana te voy a recordar.',
      'Te voy a recordar ahora cada mañana.',
      'Voy a recordarlo.',
      'Ahora tienes dos reuniones.',
      'Ahora está todo listo.',
      'Si quieres, voy a buscarlo ahora.',
      'Cuando me digas, voy a enviarlo ahora.',
      'Avísame y voy a enviarlo ahora.',
      'Vou lembrar disso.',
      'Je vais bien.',
      'Ich erinnere dich jetzt jeden Morgen daran.',
      'Wenn du willst, suche ich jetzt danach.',
      'Ora hai due riunioni.',
      '${'All of this was found. ' * 20}Let me now read the events.',
    ];
    for (final text in texts) {
      test(
        text.length > 60 ? '${text.substring(0, 60)}…' : text,
        () => expect(announcesAction(text), isFalse),
      );
    }
  });
}
