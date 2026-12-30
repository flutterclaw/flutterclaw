import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';

/// The model [text] names at each company of [menu], unless one of them lists
/// it: they have models that they do not list, or not yet. With the company in
/// front, as in `openai/some-model`, only there.
List<ModelOption> typedModels(ModelMenu menu, String text) {
  final typed = text.trim();
  if (typed.isEmpty || typed.contains(RegExp(r'\s'))) return const [];
  // Any model of a company shows how the machine writes its ids.
  final companies = <String, ModelOption>{};
  for (final option in menu.options) {
    companies.putIfAbsent(option.provider, () => option);
  }
  final slash = typed.indexOf('/');
  final named = slash < 0 ? null : companies[typed.substring(0, slash)];
  final model = named == null ? typed : typed.substring(slash + 1);
  if (model.isEmpty) return const [];
  final wanted = model.toLowerCase();
  final isListed = menu.options.any(
    (option) =>
        (named == null || option.provider == named.provider) &&
        {
          option.name.toLowerCase(),
          option.id.toLowerCase(),
        }.any((name) => name == wanted || name == '${option.provider}/$wanted'),
  );
  if (isListed) return const [];
  return [
    for (final like in named == null ? companies.values : [named])
      ModelOption(
        id: like.id.startsWith('${like.provider}/')
            ? '${like.provider}/$model'
            : model,
        name: model,
        provider: like.provider,
        providerName: like.providerName,
      ),
  ];
}

/// Offers a model by the name the user typed, since no list has it.
class TypedModelRow extends StatelessWidget {
  const TypedModelRow({
    required this.name,
    required this.company,
    required this.onTap,
    super.key,
  });

  final String name;
  final String company;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => FcRow(
    icon: FcIcon.model,
    title: context.words.pickModelTyped(name, company),
    subtitle: context.words.pickModelTypedMore(company),
    onTap: onTap,
  );
}
