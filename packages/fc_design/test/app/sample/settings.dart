import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    FcRow row(FcIcon icon, String title, [String? value]) =>
        FcRow(icon: icon, title: title, value: value, onTap: () {});
    return FcPage(
      title: 'Settings',
      largeTitle: true,
      grouped: true,
      slivers: [
        SliverList.list(
          children: [
            FcSection(
              children: [
                row(FcIcon.model, 'Models and accounts', '2'),
                row(FcIcon.computer, 'Machines', 'Studio Mac'),
                row(FcIcon.phone, 'This phone', 'Always available'),
                row(FcIcon.lock, 'What agents can use'),
              ],
            ),
            FcSection(
              children: [
                row(FcIcon.notifications, 'Notifications', 'On'),
                row(FcIcon.talk, 'Voice'),
                row(FcIcon.appearance, 'Appearance', 'Automatic'),
              ],
            ),
            FcSection(
              children: [
                row(FcIcon.privacy, 'Privacy'),
                row(FcIcon.storage, 'Storage and backup', '1.2 GB'),
                row(FcIcon.help, 'Help'),
                row(FcIcon.advanced, 'Advanced'),
              ],
            ),
          ],
        ),
      ],
    );
  }
}
