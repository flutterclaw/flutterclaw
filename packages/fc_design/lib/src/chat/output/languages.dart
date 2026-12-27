import 'package:flutter/foundation.dart';

/// How the coloring of a language differs from the others.
enum CodeStyle {
  /// Keywords, calls and names of types.
  program,

  /// Commands with options and variables.
  shell,

  /// Keys and values: JSON, YAML, TOML.
  data,

  /// Tags and attributes.
  markup,

  /// Selectors and properties.
  sheet,

  /// Lines that were added and removed.
  patch,
}

/// What the lexer needs to know about a programming language. Good enough to
/// read code in a chat; an editor needs a real grammar.
@immutable
final class CodeLanguage {
  const CodeLanguage(
    this.label, {
    this.style = CodeStyle.program,
    this.keywords = '',
    this.lineComments = const ['//'],
    this.blockComment = const ('/*', '*/'),
    this.quotes = '"\'',
    this.longQuotes = const [],
    this.ignoresCase = false,
    this.capitalTypes = true,
  });

  /// The name of the language, which is the same in every language.
  final String label;
  final CodeStyle style;

  /// Separated by spaces.
  final String keywords;
  final List<String> lineComments;
  final (String, String)? blockComment;

  /// Characters that begin and end a text on one line.
  final String quotes;

  /// Marks around texts that go over several lines.
  final List<String> longQuotes;
  final bool ignoresCase;

  /// Whether a capital letter begins the name of a type.
  final bool capitalTypes;

  static final _keywordSets = Expando<Set<String>>();

  Set<String> get keywordSet =>
      _keywordSets[this] ??= keywords.split(' ').toSet();
}

/// The language a fence names, or null if it is unknown or none.
CodeLanguage? codeLanguage(String name) =>
    _languages[_aliases[name] ?? name.toLowerCase()];

const _aliases = {
  'js': 'javascript',
  'jsx': 'javascript',
  'mjs': 'javascript',
  'node': 'javascript',
  'ts': 'typescript',
  'tsx': 'typescript',
  'py': 'python',
  'python3': 'python',
  'kt': 'kotlin',
  'kts': 'kotlin',
  'rs': 'rust',
  'golang': 'go',
  'rb': 'ruby',
  'c++': 'cpp',
  'cc': 'cpp',
  'h': 'c',
  'hpp': 'cpp',
  'objc': 'objectivec',
  'objective-c': 'objectivec',
  'cs': 'csharp',
  'c#': 'csharp',
  'sh': 'shell',
  'bash': 'shell',
  'zsh': 'shell',
  'fish': 'shell',
  'console': 'shell',
  'shellscript': 'shell',
  'ps1': 'powershell',
  'yml': 'yaml',
  'jsonc': 'json',
  'json5': 'json',
  'jsonl': 'json',
  'htm': 'html',
  'svg': 'xml',
  'plist': 'xml',
  'vue': 'html',
  'scss': 'css',
  'sass': 'css',
  'less': 'css',
  'ini': 'toml',
  'conf': 'toml',
  'env': 'toml',
  'properties': 'toml',
  'patch': 'diff',
  'docker': 'dockerfile',
  'make': 'makefile',
  'postgresql': 'sql',
  'mysql': 'sql',
  'sqlite': 'sql',
  'md': 'markdown',
};

const _cFamily =
    'auto break case char const continue default do double else enum extern '
    'float for goto if inline int long register return short signed sizeof '
    'static struct switch typedef union unsigned void volatile while bool true '
    'false NULL';

const _script =
    'async await break case catch class const continue debugger default delete '
    'do else export extends false finally for from function get if import in '
    'instanceof let new null of return set static super switch this throw true '
    'try typeof undefined var void while with yield';

const _languages = {
  'dart': CodeLanguage(
    'Dart',
    keywords:
        'abstract as assert async await base bool break case catch class const '
        'continue covariant default deferred do double dynamic else enum export '
        'extends extension external factory false final finally for get if '
        'implements import in int interface is late library mixin new null num '
        'on operator part required rethrow return sealed set show static super '
        'switch sync this throw true try typedef var void when while with yield',
    longQuotes: ["'''", '"""'],
  ),
  'javascript': CodeLanguage(
    'JavaScript',
    keywords: _script,
    longQuotes: ['`'],
  ),
  'typescript': CodeLanguage(
    'TypeScript',
    keywords:
        '$_script abstract any as boolean declare enum implements infer '
        'interface is keyof namespace never number private protected public '
        'readonly satisfies string symbol type unknown',
    longQuotes: ['`'],
  ),
  'python': CodeLanguage(
    'Python',
    keywords:
        'False None True and as assert async await break case class continue def '
        'del elif else except finally for from global if import in is lambda '
        'match nonlocal not or pass raise return self try while with yield',
    lineComments: ['#'],
    blockComment: null,
    longQuotes: ['"""', "'''"],
  ),
  'java': CodeLanguage(
    'Java',
    keywords:
        'abstract assert boolean break byte case catch char class const continue '
        'default do double else enum extends false final finally float for if '
        'implements import instanceof int interface long native new null package '
        'permits private protected public record return sealed short static super '
        'switch synchronized this throw throws transient true try var void '
        'volatile while yield',
    longQuotes: ['"""'],
  ),
  'kotlin': CodeLanguage(
    'Kotlin',
    keywords:
        'abstract actual annotation as break by catch class companion const '
        'constructor continue crossinline data do else enum expect external false '
        'final finally for fun get if import in infix init inline inner interface '
        'internal is lateinit noinline null object open operator out override '
        'package private protected public reified return sealed set super suspend '
        'tailrec this throw true try typealias val value var vararg when where '
        'while',
    longQuotes: ['"""'],
  ),
  'swift': CodeLanguage(
    'Swift',
    keywords:
        'Any Self actor any as associatedtype async await break case catch class '
        'continue default defer deinit do else enum extension fallthrough false '
        'fileprivate final for func get guard if import in indirect init inout '
        'internal is isolated lazy let mutating nil nonisolated open operator '
        'override private protocol public repeat rethrows return self sending set '
        'some static struct subscript super switch throw throws true try '
        'typealias unowned var weak where while',
    quotes: '"',
    longQuotes: ['"""'],
  ),
  'c': CodeLanguage('C', keywords: _cFamily, capitalTypes: false),
  'cpp': CodeLanguage(
    'C++',
    keywords:
        '$_cFamily alignas and catch class co_await co_return co_yield concept '
        'consteval constexpr constinit decltype delete explicit export final '
        'friend mutable namespace new noexcept not nullptr operator or override '
        'private protected public requires static_cast template this throw try '
        'typename using virtual',
  ),
  'objectivec': CodeLanguage(
    'Objective-C',
    keywords:
        '$_cFamily BOOL NO YES id instancetype nil self strong super weak',
  ),
  'csharp': CodeLanguage(
    'C#',
    keywords:
        'abstract as async await base bool break byte case catch char class const '
        'continue decimal default delegate do double else enum event explicit '
        'extern false finally fixed float for foreach get if implicit in init int '
        'interface internal is lock long namespace new null object operator out '
        'override params private protected public readonly record ref required '
        'return sealed set short static string struct switch this throw true try '
        'typeof uint using var virtual void volatile when where while yield',
    longQuotes: ['"""'],
  ),
  'go': CodeLanguage(
    'Go',
    keywords:
        'any bool break byte case chan const continue default defer else error '
        'fallthrough false float64 for func go goto if import int int64 interface '
        'iota map nil package range return rune select string struct switch true '
        'type uint var',
    longQuotes: ['`'],
  ),
  'rust': CodeLanguage(
    'Rust',
    keywords:
        'Self as async await bool break const continue crate dyn else enum extern '
        'f32 f64 false fn for i32 i64 if impl in let loop match mod move mut pub '
        'ref return self static str struct super trait true type u32 u64 u8 '
        'unsafe use usize where while',
    // An apostrophe also begins a lifetime.
    quotes: '"',
  ),
  'ruby': CodeLanguage(
    'Ruby',
    keywords:
        'alias and begin break case class def defined? do else elsif end ensure '
        'false for if in module next nil not or redo require rescue retry return '
        'self super then true undef unless until when while yield',
    lineComments: ['#'],
    blockComment: null,
  ),
  'php': CodeLanguage(
    'PHP',
    keywords:
        'abstract and array as break case catch class clone const continue declare '
        'default do echo else elseif empty enum extends false final finally fn for '
        'foreach function global if implements include instanceof interface isset '
        'match namespace new null or print private protected public readonly '
        'require require_once return static switch this throw trait true try use '
        'var while yield',
    lineComments: ['//', '#'],
  ),
  'lua': CodeLanguage(
    'Lua',
    keywords:
        'and break do else elseif end false for function goto if in local nil not '
        'or repeat return then true until while',
    lineComments: ['--'],
    blockComment: ('--[[', ']]'),
    capitalTypes: false,
  ),
  'sql': CodeLanguage(
    'SQL',
    keywords:
        'add all alter and as asc between by case check column constraint create '
        'cross database default delete desc distinct drop else end exists false '
        'foreign from full group having if in index inner insert into is join key '
        'left like limit not null offset on or order outer primary references '
        'right select set table then true union unique update using values view '
        'when where with',
    lineComments: ['--'],
    ignoresCase: true,
    capitalTypes: false,
  ),
  'shell': CodeLanguage(
    'Shell',
    style: CodeStyle.shell,
    keywords:
        'case do done elif else esac exit export fi for function if in local '
        'read return select set shift source sudo then until while',
    lineComments: ['#'],
    blockComment: null,
  ),
  'powershell': CodeLanguage(
    'PowerShell',
    style: CodeStyle.shell,
    keywords:
        'begin break catch continue do else elseif end exit finally for foreach '
        'function if in param process return switch throw try until while',
    lineComments: ['#'],
    blockComment: ('<#', '#>'),
    ignoresCase: true,
  ),
  'dockerfile': CodeLanguage(
    'Dockerfile',
    keywords:
        'ADD ARG AS CMD COPY ENTRYPOINT ENV EXPOSE FROM HEALTHCHECK LABEL RUN '
        'SHELL STOPSIGNAL USER VOLUME WORKDIR',
    lineComments: ['#'],
    blockComment: null,
    capitalTypes: false,
  ),
  'makefile': CodeLanguage(
    'Makefile',
    style: CodeStyle.shell,
    lineComments: ['#'],
    blockComment: null,
  ),
  'json': CodeLanguage(
    'JSON',
    style: CodeStyle.data,
    keywords: 'true false null',
    quotes: '"',
  ),
  'yaml': CodeLanguage(
    'YAML',
    style: CodeStyle.data,
    keywords: 'true false null yes no on off',
    lineComments: ['#'],
    blockComment: null,
  ),
  'toml': CodeLanguage(
    'TOML',
    style: CodeStyle.data,
    keywords: 'true false',
    lineComments: ['#', ';'],
    blockComment: null,
    longQuotes: ['"""', "'''"],
  ),
  'html': CodeLanguage(
    'HTML',
    style: CodeStyle.markup,
    lineComments: [],
    blockComment: ('<!--', '-->'),
  ),
  'xml': CodeLanguage(
    'XML',
    style: CodeStyle.markup,
    lineComments: [],
    blockComment: ('<!--', '-->'),
  ),
  'css': CodeLanguage(
    'CSS',
    style: CodeStyle.sheet,
    lineComments: [],
    keywords: 'important inherit initial none unset auto',
  ),
  'markdown': CodeLanguage(
    'Markdown',
    lineComments: [],
    blockComment: null,
    quotes: '',
    capitalTypes: false,
  ),
  'diff': CodeLanguage('Diff', style: CodeStyle.patch),
};
