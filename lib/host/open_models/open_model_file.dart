import 'dart:math' show max;

/// An open model as it lies at Hugging Face, for LiteRT-LM.
final class OpenModelFile {
  const OpenModelFile({
    required this.id,
    required this.name,
    required this.maker,
    required this.repository,
    required this.revision,
    required this.file,
    required this.bytes,
    required this.sha256,
    required this.windows,
    required this.topK,
    required this.topP,
    required this.temperature,
    this.origin = 'https://huggingface.co',
    this.looksAheadOnApple = false,
    this.looksAheadOnAndroid = false,
    this.seesImages = false,
  });

  final String id;
  final String name;
  final String maker;
  final String origin;
  final String repository;

  /// Pinned, so what is there cannot change.
  final String revision;
  final String file;
  final int bytes;
  final String sha256;

  /// How many tokens it can read at a time on a phone with at least so much
  /// memory in all. What it has read takes memory beside the model. A phone tells
  /// somewhat less than it is sold with.
  final Map<int, int> windows;

  /// How it chooses its words, as its maker recommends.
  final int topK;
  final double topP;
  final double temperature;

  /// Whether it is faster with the small model in its file that guesses the next
  /// words.
  final bool looksAheadOnApple;
  final bool looksAheadOnAndroid;

  /// Whether its file has the part that looks at pictures. Those of Qwen3.5
  /// that we use have the part for text alone.
  final bool seesImages;

  /// The largest window that a phone with [memory] bytes has room for.
  int windowFor(int memory) => [
    for (final MapEntry(key: needed, value: window) in windows.entries)
      if (needed <= memory) window,
  ].fold(0, max);

  Uri get uri => Uri.parse('$origin/$repository/resolve/$revision/$file');

  /// The engine prepares the model for the graphics chip of the phone and keeps
  /// that, so it does not have to do it at each start.
  int get prepared => bytes;
}

const int _gigabyte = 1000 * 1000 * 1000;

/// The cleverest first.
const List<OpenModelFile> openModelFiles = [
  OpenModelFile(
    id: 'qwen3.5-4b',
    name: 'Qwen3.5 4B',
    maker: 'Alibaba',
    repository: 'litert-community/Qwen3.5-4B',
    revision: '598393e9548d831df216fe6b528be305769f1119',
    file: 'Qwen3.5-4B_mixed_int4_fp16_gpu_composite_v0200.litertlm',
    bytes: 2399256576,
    sha256: 'f691016e145a00610a0b640e2402c0cce7286aa5a46dacc47c260108e80a9845',
    // Its file has room for no more, and that of the next one neither.
    windows: {10 * _gigabyte: 4096},
    topK: 20,
    topP: 0.8,
    temperature: 0.7,
  ),
  OpenModelFile(
    id: 'qwen3.5-2b',
    name: 'Qwen3.5 2B',
    maker: 'Alibaba',
    repository: 'litert-community/Qwen3.5-2B',
    revision: 'a0a176e9559e056d6a0bef35ddba0c6db4e8194d',
    // The others there tell the model nothing of the tools.
    file: 'Qwen3.5-2B_int8_gpu_lookahead_v0210.litertlm',
    bytes: 2012420592,
    sha256: 'e7b0ca5a8592579d40d18dbb673439f2f56d6d191152445530d57c1b52bf747b',
    windows: {7 * _gigabyte: 4032},
    topK: 20,
    topP: 0.8,
    temperature: 0.7,
    looksAheadOnApple: true,
    looksAheadOnAndroid: true,
  ),
  OpenModelFile(
    id: 'gemma-4-e4b',
    name: 'Gemma 4 E4B',
    maker: 'Google',
    repository: 'litert-community/gemma-4-E4B-it-litert-lm',
    revision: 'b36a48015f01c40eb6f973fc4dd3b7e67d1f734e',
    file: 'gemma-4-E4B-it.litertlm',
    bytes: 3486040064,
    sha256: '5fe10535721076d52470ace26f54952b1648fbbaf5e56f707e5432a74dc5bd1d',
    // Its weights take twice the memory of those of E2B, so it reads half as
    // much at a time.
    windows: {11 * _gigabyte: 16384},
    topK: 64,
    topP: 0.95,
    temperature: 1,
    seesImages: true,
  ),
  OpenModelFile(
    id: 'gemma-4-e2b',
    name: 'Gemma 4 E2B',
    maker: 'Google',
    repository: 'litert-community/gemma-4-E2B-it-litert-lm',
    revision: 'c6a1202a829ddd234650c1adaebfa7215c935c8b',
    file: 'gemma-4-E2B-it.litertlm',
    bytes: 2481831936,
    sha256: '3bbd6af6e175fec302cf1a0ebbbf13a0dd15a446215e20abec980042d9f27415',
    // 32,768 is the most that its maker names for this file.
    windows: {
      7 * _gigabyte: 8192,
      10 * _gigabyte: 16384,
      11 * _gigabyte: 32768,
    },
    topK: 64,
    topP: 0.95,
    temperature: 1,
    looksAheadOnAndroid: true,
    seesImages: true,
  ),
];
