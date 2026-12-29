/// Why agents never see or touch an app, or null when the user may allow it.
///
/// The words complete "… is not for agents: ". The list holds apps with which
/// somebody could take over the phone or lift the limits of agents. It cannot
/// name every bank; for those, as for every other app, the user is asked.
///
/// The settings of the phone and its notifications are not among them. There the
/// native half refuses single pages, because only it can tell them apart.
String? reasonToProtect(String appId) {
  final id = appId.toLowerCase();
  if (id.startsWith('ai.flutterclaw')) {
    return 'an agent must not answer its own requests or change its limits';
  }
  for (final MapEntry(key: reason, value: ids) in _protected.entries) {
    if (ids.contains(id)) return reason;
  }
  for (final (pattern, reason) in _protectedNames) {
    if (pattern.hasMatch(id)) return reason;
  }
  return null;
}

const Map<String, Set<String>> _protected = {
  // What makers add to the settings. Its pages have no names that are known.
  'the settings decide what apps may do': {
    'com.android.settings.intelligence',
    'com.google.android.settings.intelligence',
    'com.miui.securitycenter',
    'com.huawei.systemmanager',
    'com.hihonor.systemmanager',
    'com.coloros.safecenter',
    'com.oplus.safecenter',
    'com.oplus.battery',
    'com.vivo.permissionmanager',
    'com.iqoo.secure',
    'com.samsung.android.lool',
    'com.samsung.android.sm',
  },
  'only the user gives permissions': {
    'com.android.permissioncontroller',
    'com.google.android.permissioncontroller',
    'com.android.managedprovisioning',
    'com.android.certinstaller',
    'com.android.vpndialogs',
    'com.google.android.gms',
  },
  'only the user installs and removes apps': {
    'com.android.packageinstaller',
    'com.google.android.packageinstaller',
    'com.samsung.android.packageinstaller',
    'com.miui.packageinstaller',
    'com.android.vending',
    'com.sec.android.app.samsungapps',
    'com.xiaomi.mipicks',
    'com.huawei.appmarket',
    'com.heytap.market',
    'com.amazon.venezia',
    'org.fdroid.fdroid',
    'com.aurora.store',
  },
  'the lock is only for the user': {'com.android.keyguard'},
  'it holds passwords or codes': {
    'com.google.android.apps.authenticator2',
    'com.azure.authenticator',
    'com.authy.authy',
    'com.duosecurity.duomobile',
    'com.beemdevelopment.aegis',
    'org.keepassdroid',
    'keepass2android.keepass2android',
    'com.x8bit.bitwarden',
    'com.bitwarden.authenticator',
    'com.agilebits.onepassword',
    'com.onepassword.android',
    'com.lastpass.lpandroid',
    'com.dashlane',
    'com.callpod.android_apps.keeper',
    'proton.android.pass',
    'com.samsung.android.samsungpass',
    'com.samsung.android.samsungpassautofill',
  },
  'it pays': {
    'com.google.android.apps.walletnfcrel',
    'com.google.android.apps.nbu.paisa.user',
    'com.samsung.android.spay',
    'com.samsung.android.spaymini',
    'com.paypal.android.p2pmobile',
    'com.revolut.revolut',
    'com.squareup.cash',
    'com.transferwise.android',
    'com.venmo',
  },
  'it runs commands outside of the sandbox': {
    'com.termux',
    'com.android.shell',
    'moe.shizuku.privileged.api',
    'com.topjohnwu.magisk',
    'io.github.vvb2060.magisk',
    'me.weishu.kernelsu',
    'me.bmax.apatch',
  },
};

/// Phones of many makers have their own versions of these.
final List<(RegExp, String)> _protectedNames = [
  (
    RegExp(r'\.(?:packageinstaller|permissioncontroller)$'),
    'only the user installs apps and gives permissions',
  ),
  (
    RegExp(r'(?<!^com\.android)\.settings(?:\.|$)'),
    'the settings decide what apps may do',
  ),
  (RegExp(r'\bkeepass|authenticator'), 'it holds passwords or codes'),
];
