import '../../phone/everyday.dart' show AppCare;
import '../../phone/screen_control.dart';
import '../web/page_judge.dart' show asRead;
import 'screen_picture.dart';

/// Whether a touch of [element] may install or remove something, give a right or
/// uncover a secret, in an app whose user decides about it by name.
///
/// Where rights are given everything that can be switched counts, because no
/// words tell what a button of any phone maker does. What only leads away never
/// does.
bool changesOn(ScreenElement element, ScreenView view) {
  if (!element.isUsable || element.isEditable) return false;
  final care = view.careOf(element);
  if (care == null || care == AppCare.commands) {
    return view.appOf(element).id == _settings && _says(element, _changes);
  }
  final isSwitch = element.isChecked != null || switchIn(element, view) != null;
  // Nothing else may stand on it: "Back up now" is another thing than "Back".
  if (!isSwitch && _leaves.hasMatch(asRead(element.label))) return false;
  return _says(element, _changes) ||
      switch (care) {
        AppCare.rights => isSwitch || element.isButton || view.isDialog,
        AppCare.installs => _says(element, _installs) || view.isDialog,
        AppCare.secrets =>
          isSwitch || element.label.isEmpty || _says(element, _uncovers),
        AppCare.money || AppCare.commands => false,
      };
}

/// Whether a bare point of [view] can be something [changesOn] would name.
bool hidesChanges(ScreenView view) => view.cares.values.any(
  const {AppCare.rights, AppCare.installs, AppCare.secrets}.contains,
);

/// The switch in the row [element], which a tap on the row turns over.
ScreenElement? switchIn(ScreenElement element, ScreenView view) {
  if (element.width == 0) return null;
  return view.elements
      .where(
        (it) =>
            it != element &&
            it.isChecked != null &&
            it.layer == element.layer &&
            it.x >= element.left &&
            it.x <= element.left + element.width &&
            it.y >= element.top &&
            it.y <= element.top + element.height,
      )
      .firstOrNull;
}

const String _settings = 'com.android.settings';

/// A long text is no button. A name in the code counts where nothing is written.
bool _says(ScreenElement element, RegExp words) => [
  element.text,
  element.description,
  ...element.inside,
  if (element.label.isEmpty) element.resource?.replaceAll('_', ' '),
].nonNulls.any((it) => it.length <= 60 && words.hasMatch(asRead(it)));

RegExp _beginning(String words, String signs) =>
    RegExp('^(?:$words)(?![\\p{L}\\p{N}])|^(?:$signs)', unicode: true);

/// All that a button says that does nothing, in the languages of the app.
final RegExp _leaves = RegExp(
  r"^(?:cancel|close|back|deny|don['’]t allow|not now|no|no thanks|navigate up|"
  'abbrechen|schließen|zurück|ablehnen|nicht zulassen|nicht jetzt|nein|'
  'cancelar|cerrar|atrás|no permitir|ahora no|fechar|voltar|não permitir|'
  'agora não|não|annuler|fermer|retour|refuser|ne pas autoriser|non|'
  'annulla|chiudi|indietro|non consentire|annuleren|sluiten|terug|weigeren|'
  'nee|anuluj|zamknij|wstecz|nie|nie zezwalaj|iptal|kapat|geri|hayır|'
  'отмена|закрыть|назад|нет|запретить|скасувати|закрити|ні|'
  'キャンセル|閉じる|戻る|許可しない|いいえ|取消|关闭|關閉|返回|不允许|不允許|拒绝|拒絕|취소|닫기|뒤로|'
  r'허용 안함|아니요|إلغاء|إغلاق|رجوع|عدم السماح|रद्द करें|ยกเลิก|ปิด)$',
  unicode: true,
);

/// The same for the beginning of what others say.
final RegExp _changes = _beginning(
  r'uninstall|remove|delete|erase|reset|disable|force stop|allow|grant|enable|'
      r'activate|clear|transfer|deinstallier\p{L}*|entfern\p{L}*|lösch\p{L}*|'
      r'zurücksetz\p{L}*|deaktivier\p{L}*|zulassen|erlauben|aktivier\p{L}*|'
      'desinstalar|eliminar|borrar|quitar|restablecer|inhabilitar|desactivar|'
      'permitir|activar|excluir|apagar|remover|redefinir|desativar|ativar|'
      'désinstaller|supprimer|effacer|réinitialiser|désactiver|autoriser|activer|'
      'disinstalla|elimina|rimuovi|cancella|ripristina|disattiva|consenti|attiva|'
      'verwijderen|wissen|resetten|uitschakelen|toestaan|inschakelen|odinstaluj|'
      'usuń|wyczyść|zresetuj|wyłącz|zezwól|włącz|kaldır|sil|sıfırla|devre dışı|'
      'izin ver|etkinleştir|удалить|стереть|сбросить|отключить|разрешить|включить|'
      'видалити|стерти|скинути|вимкнути|дозволити|увімкнути|hapus|izinkan|xóa',
  'アンインストール|削除|消去|リセット|無効|許可|有効|卸载|解除安裝|删除|刪除|清除|重置|停用|允许|允許|启用|'
      '啟用|제거|삭제|초기화|사용 중지|허용|사용|إزالة|حذف|مسح|إعادة|تعطيل|السماح|تفعيل|हटाएं|'
      'अनुमति|ถอนการติดตั้ง|ลบ|รีเซ็ต|อนุญาต',
);

final RegExp _installs = _beginning(
  r'install|update|get|open anyway|install anyway|continue|ok|'
      r'installier\p{L}*|aktualisier\p{L}*|weiter|trotzdem \p{L}+|instalar|'
      'actualizar|obtener|continuar|atualizar|obter|installer|mettre à jour|'
      'obtenir|continuer|installa|aggiorna|ottieni|continua|installeren|updaten|'
      'bijwerken|doorgaan|zainstaluj|aktualizuj|zaktualizuj|pobierz|yükle|'
      'güncelle|al|devam|установить|обновить|скачать|продолжить|встановити|'
      'оновити|pasang|instal|cài đặt|cập nhật',
  'インストール|更新|入手|続行|安装|安裝|获取|取得|继续|繼續|설치|업데이트|받기|계속|تثبيت|تحديث|'
      'इंस्टॉल|अपडेट|ติดตั้ง|อัปเดต',
);

final RegExp _uncovers = _beginning(
  r'show|reveal|copy|view|unmask|export|share|unlock|'
      r'anzeig\p{L}*|einblend\p{L}*|kopier\p{L}*|exportier\p{L}*|teilen|'
      r'entsperr\p{L}*|(?:passwort|code|password|passkey) \p{L}+|mostrar|ver|'
      'revelar|copiar|exportar|compartir|desbloquear|exibir|compartilhar|'
      'afficher|voir|révéler|copier|exporter|partager|déverrouiller|mostra|'
      'visualizza|copia|esporta|condividi|sblocca|tonen|weergeven|kopiëren|'
      'exporteren|delen|ontgrendelen|pokaż|kopiuj|skopiuj|eksportuj|udostępnij|'
      'odblokuj|göster|kopyala|dışa aktar|paylaş|показать|скопировать|копировать|'
      'экспорт|поделиться|показати|копіювати|скопіювати|tampilkan|salin|hiển thị',
  '表示|コピー|共有|エクスポート|显示|顯示|查看|复制|複製|导出|匯出|分享|표시|보기|복사|내보내기|공유|'
      'إظهار|عرض|نسخ|تصدير|مشاركة|दिखाएं|कॉपी|แสดง|คัดลอก',
);
