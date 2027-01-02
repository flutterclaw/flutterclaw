import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

/// What whoever picks [info] has to agree to first. Null for most models.
String? consentFor(ModelInfo info, Phrases say) => info.trainsOnChats
    ? say(
        'The company behind {model} may keep what you write here and train its '
        'models on it. That includes what your agents read for you, such as '
        'mails, messages and photos.',
        {'model': info.name ?? info.ref.model},
      )
    : null;
