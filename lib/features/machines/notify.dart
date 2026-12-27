import '../../app/state/preferences.dart';

/// Whether this phone shows notifications about the machine with [machineId].
/// Whoever shows them asks here.
Preference<bool> notifiesAbout(Preferences preferences, String machineId) =>
    preferences.flag('machines.notify.$machineId', or: true);
