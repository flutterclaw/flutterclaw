import 'package:fc_core/fc_core.dart';

/// The look a gateway suggests to its clients. The phone has no wishes about
/// colours: without any, each client keeps its own theme.
const JsonMap skin = {
  'name': 'default',
  'description': '',
  'colors': <String, String>{},
  'light_colors': <String, String>{},
  'dark_colors': <String, String>{},
  'branding': {'agent_name': 'FlutterClaw'},
  'banner_logo': '',
  'banner_hero': '',
};

/// Changes when [skin] does.
const String skinEtag = 'flutterclaw-1';
