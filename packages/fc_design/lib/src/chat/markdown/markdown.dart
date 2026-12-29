import 'package:flutter/widgets.dart';

import '../../foundation/theme.dart';
import '../reply_stream.dart';
import '../transcript/transcript.dart';
import 'parser.dart';
import 'scope.dart';
import 'view.dart';

export 'scope.dart' show FcLinks, FcWebPictures;

/// Shows Markdown as a page of text: CommonMark with the tables, task lists,
/// strikethrough and plain links of GitHub, and formulas in TeX.
///
/// A text that grows is cheap however long it is: blocks that are complete are
/// neither parsed nor built nor laid out again. While it grows, syntax that has
/// not been closed yet is completed or held back, so that no marker flashes up.
class FcMarkdown extends StatefulWidget {
  const FcMarkdown({
    required String this.text,
    this.streaming = false,
    this.onLink,
    this.pictures = const {},
    this.style,
    super.key,
  }) : stream = null;

  /// Follows a text that is still arriving. Nothing around it is built again.
  const FcMarkdown.live({
    required FcReplyStream this.stream,
    this.onLink,
    this.style,
    super.key,
  }) : text = null,
       pictures = const {},
       streaming = true;

  final String? text;
  final FcReplyStream? stream;

  /// More text will follow.
  final bool streaming;

  /// A tap on a link. Defaults to what the [FcLinks] around it do.
  final ValueChanged<Uri>? onLink;

  /// The pictures from the web that are loaded without asking. For the others
  /// the user is asked once.
  final Set<Uri> pictures;

  /// Merged into the style of running text.
  final TextStyle? style;

  @override
  State<FcMarkdown> createState() => _FcMarkdownState();
}

class _FcMarkdownState extends State<FcMarkdown> {
  final _document = MarkdownDocument();

  /// The blocks that are closed, and what they were built from.
  final _views = <Widget>[];
  List<ParsedBlock>? _built;

  /// The groups whose blocks are all closed.
  final _groups = <Widget>[];

  /// Blocks are laid out and painted in groups of this size. Only the last group
  /// changes while text arrives.
  static const _groupSize = 12;

  @override
  void initState() {
    super.initState();
    widget.stream?.addListener(_onStream);
    _read();
  }

  @override
  void didUpdateWidget(FcMarkdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.stream != widget.stream) {
      oldWidget.stream?.removeListener(_onStream);
      widget.stream?.addListener(_onStream);
    }
    if (oldWidget.stream != widget.stream ||
        oldWidget.text != widget.text ||
        oldWidget.streaming != widget.streaming) {
      _read();
    }
  }

  @override
  void dispose() {
    widget.stream?.removeListener(_onStream);
    super.dispose();
  }

  void _onStream() => setState(_read);

  void _read() {
    final stream = widget.stream;
    _document.update(
      _text,
      streaming: stream != null ? !stream.done : widget.streaming,
    );
    final closed = _document.closed;
    // The document makes a new list when a block that was closed did change.
    if (!identical(closed, _built)) {
      _views.clear();
      _groups.clear();
    }
    _built = closed;
    for (var i = _views.length; i < closed.length; i++) {
      _views.add(_view(closed[i], i, i == 0 ? null : closed[i - 1]));
      if (_views.length % _groupSize == 0) {
        _groups.add(
          _group(_groups.length, _views.sublist(_views.length - _groupSize)),
        );
      }
    }
  }

  /// The user wants to see all pictures of this text.
  late var _isAgreed = FcTranscript.memoryOf(context)?[_agreement] == true;

  Object get _agreement => ('pictures', _text);
  String get _text => widget.stream?.text ?? widget.text!;

  void _agree() {
    FcTranscript.memoryOf(context)?[_agreement] = true;
    setState(() => _isAgreed = true);
  }

  static Widget _group(int index, List<Widget> blocks) => RepaintBoundary(
    key: ValueKey(index),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: blocks,
    ),
  );

  Widget _view(ParsedBlock parsed, int index, ParsedBlock? before) =>
      MarkdownBlockView(key: ValueKey(index), parsed: parsed, before: before);

  @override
  Widget build(BuildContext context) {
    final tail = _document.tail;
    final style = DefaultTextStyle.of(context).style
        .merge(context.type.reading)
        .copyWith(color: context.colors.text)
        .merge(widget.style);
    final open = [..._views.skip(_groups.length * _groupSize)];
    var before = _document.closed.lastOrNull;
    for (final parsed in tail) {
      open.add(
        _view(parsed, _groups.length * _groupSize + open.length, before),
      );
      before = parsed;
    }
    return MarkdownScope(
      style: style,
      onLink: widget.onLink ?? FcLinks.read(context),
      child: PictureScope(
        free: widget.pictures,
        waiting: _document.webPictures.difference(widget.pictures).length,
        isAgreed: _isAgreed,
        isWritten: _document.isFinished,
        onAgree: _agree,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            ..._groups,
            for (var i = 0; i * _groupSize < open.length; i++)
              _group(
                _groups.length + i,
                open.skip(i * _groupSize).take(_groupSize).toList(),
              ),
          ],
        ),
      ),
    );
  }
}
