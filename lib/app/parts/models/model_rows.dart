import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';
import '../mark.dart';
import 'model_shelf.dart';
import 'model_words.dart';
import 'search_text.dart';

/// One model that can be chosen: its name and one line of plain words.
class ModelRow extends StatelessWidget {
  const ModelRow({
    required this.model,
    required this.isChosen,
    required this.onTap,
    this.onAbout,
    this.saysReason = true,
    this.saysCompany = false,
    this.isOneOfMany = false,
    this.hasMark = true,
    this.saysWarning = true,
    super.key,
  });

  final ShelfModel model;
  final bool isChosen;
  final VoidCallback onTap;

  /// Shows the facts. Null where a list is only there to choose quickly.
  final VoidCallback? onAbout;
  final bool saysReason;

  /// Says through whom it is used: there are several accounts.
  final bool saysCompany;

  /// The best ones of several accounts stand next to each other.
  final bool isOneOfMany;

  /// Whether the sign of its maker is of use here.
  final bool hasMark;

  /// Not where the list says it once for all models of the account.
  final bool saysWarning;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final option = model.option;
    final facts = option.isListed
        ? words.factsOf(
            model,
            saysReason: saysReason,
            saysCompany: saysCompany,
            isOneOfMany: isOneOfMany,
          )
        : null;
    final problem =
        (saysWarning ? words.problemOf(option) : null) ??
        (model.trains
            ? words.pickModelTrains
            : option.isListed
            ? null
            : words.pickModelUnlisted(companyOf(option)));
    final onAbout = this.onAbout;
    return FcCheckRow.single(
      leading: hasMark ? MakerMark(model) : null,
      title: option.name,
      subtitle: problem ?? facts?.shown,
      subtitleTone: problem == null ? null : FcTone.needsYou,
      semanticLabel: facts == null || problem != null
          ? null
          : '${option.name}, ${facts.spoken}',
      selected: isChosen,
      onTap: onTap,
      detail: onAbout == null
          ? null
          : FcIconButton(
              icon: FcIcon.info,
              label: words.pickModelAbout(option.name),
              size: FcButtonSize.small,
              quiet: true,
              onPressed: onAbout,
            ),
    );
  }
}

/// The sign of who made a model, or of the provider where nobody says it.
class MakerMark extends StatelessWidget {
  const MakerMark(this.model, {super.key});

  final ShelfModel model;

  @override
  Widget build(BuildContext context) => switch (model.maker) {
    final maker? => MarkOfMaker(maker),
    null => Mark.provider(
      model.option.provider,
      name: companyOf(model.option),
      size: FcSpace.x8,
    ),
  };
}

/// The sign of the maker with this name for people.
class MarkOfMaker extends StatelessWidget {
  const MarkOfMaker(this.maker, {super.key});

  final String maker;

  @override
  Widget build(BuildContext context) => Mark.provider(
    // The files are named like the providers.
    squashed(maker),
    name: maker,
    size: FcSpace.x8,
  );
}

/// A row that leads to a list of models, or unfolds it, with how many there are.
class ModelsRow extends StatelessWidget {
  const ModelsRow({
    required this.title,
    required this.count,
    required this.onTap,
    this.leading,
    this.isOpen,
    this.countsMakers = false,
    super.key,
  });

  final String title;
  final int count;
  final VoidCallback onTap;
  final Widget? leading;

  /// Null for one that leads to another list.
  final bool? isOpen;

  /// [count] is of companies.
  final bool countsMakers;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return FcRow(
      leading: leading,
      title: title,
      value: words.number(count),
      semanticLabel: countsMakers
          ? null
          : '$title, ${words.pickModelCount(count)}',
      trailing: switch (isOpen) {
        final isOpen? => FcRowArrow.fold(isOpen: isOpen),
        null => null,
      },
      disclosure: isOpen == null ? null : false,
      onTap: onTap,
    );
  }
}
