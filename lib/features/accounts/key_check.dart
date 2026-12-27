import '../../local/this_phone.dart';
import 'companies.dart';

/// Why a text cannot be a key, found before it is sent anywhere.
sealed class KeyProblem {
  const KeyProblem();
}

/// Keys have no spaces, line breaks or typographic characters.
final class KeyHasSpaces extends KeyProblem {
  const KeyHasSpaces();
}

/// A web address was pasted instead of a key.
final class KeyIsAddress extends KeyProblem {
  const KeyIsAddress();
}

/// It is the key of another company.
final class KeyOfAnother extends KeyProblem {
  const KeyOfAnother(this.companyId);

  final String companyId;
}

/// Every key of this company starts with [start].
final class KeyStartsOtherwise extends KeyProblem {
  const KeyStartsOtherwise(this.start);

  final String start;
}

/// Starts that only one company uses.
const _ownStarts = {
  'sk-or-': 'openrouter',
  'sk-ant-': 'anthropic',
  'gsk_': 'groq',
  'xai-': 'xai',
  'AIza': 'gemini',
};

/// What is wrong with [text] as a key of [provider]. Null when it
/// may be one, which only the company can tell.
KeyProblem? checkKey(ProviderView provider, String text) {
  final key = text.trim();
  if (key.isEmpty) return null;
  if (key.contains('://') || key.startsWith('www.')) {
    return const KeyIsAddress();
  }
  if (key.contains(RegExp(r'[^\x21-\x7e]'))) return const KeyHasSpaces();
  final company = companyOf(provider.id);
  // Amazon hands out two values, and a server of one's own makes up its keys.
  if (company.isAws) return null;
  for (final MapEntry(key: start, value: owner) in _ownStarts.entries) {
    if (key.startsWith(start) && owner != company.id) {
      return KeyOfAnother(owner);
    }
  }
  final start = keyStartOf(provider);
  // Somebody who is typing has not finished the start yet.
  if (start == null || start.startsWith(key) || key.startsWith(start)) {
    return null;
  }
  return KeyStartsOtherwise(start);
}

/// Whether [text] is worth sending to the company.
bool mayBeKey(ProviderView provider, String text) {
  final key = text.trim();
  return key.length >= 8 && checkKey(provider, key) == null;
}
