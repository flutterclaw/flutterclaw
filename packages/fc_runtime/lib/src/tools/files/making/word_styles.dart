import 'made_file.dart';

const String wordSpace =
    'http://schemas.openxmlformats.org/wordprocessingml/2006/main';

/// The space from the edge to the text of a list, for each level, in the unit
/// of Word: a twentieth of a point.
const int listStep = 720;

/// The deepest level of a list that Word knows, counted from 0.
const int deepestLevel = 8;

const String _bullets = '•◦▪';

/// The looks that a document made here uses. The names are those Word has in
/// every language, so its navigation and its table of contents find the
/// headings.
final String wordStyles = [
  '$xmlHead<w:styles xmlns:w="$wordSpace"><w:docDefaults><w:rPrDefault><w:rPr>',
  '<w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:cs="Calibri"/>',
  '<w:sz w:val="22"/><w:szCs w:val="22"/></w:rPr></w:rPrDefault>',
  '<w:pPrDefault><w:pPr><w:spacing w:after="160" w:line="259" ',
  'w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>',
  '<w:style w:type="paragraph" w:default="1" w:styleId="Normal">',
  '<w:name w:val="Normal"/><w:qFormat/></w:style>',
  for (final (index, size) in const [36, 30, 26, 24, 22, 22].indexed)
    '<w:style w:type="paragraph" w:styleId="Heading${index + 1}">'
        '<w:name w:val="heading ${index + 1}"/><w:basedOn w:val="Normal"/>'
        '<w:next w:val="Normal"/><w:qFormat/><w:pPr><w:keepNext/>'
        '<w:spacing w:before="${index == 0 ? 360 : 240}" w:after="120"/>'
        '<w:outlineLvl w:val="$index"/></w:pPr><w:rPr><w:b/><w:bCs/>'
        '<w:sz w:val="$size"/><w:szCs w:val="$size"/></w:rPr></w:style>',
  '<w:style w:type="paragraph" w:styleId="ListParagraph">',
  '<w:name w:val="List Paragraph"/><w:basedOn w:val="Normal"/><w:qFormat/>',
  '<w:pPr><w:spacing w:after="60"/></w:pPr></w:style>',
  '<w:style w:type="paragraph" w:styleId="Quote"><w:name w:val="Quote"/>',
  '<w:basedOn w:val="Normal"/><w:qFormat/><w:rPr><w:i/><w:iCs/></w:rPr>',
  '</w:style>',
  '<w:style w:type="paragraph" w:styleId="Code"><w:name w:val="Code"/>',
  '<w:basedOn w:val="Normal"/><w:pPr><w:shd w:val="clear" w:color="auto" ',
  'w:fill="F2F2F2"/><w:spacing w:line="240" w:lineRule="auto"/></w:pPr>',
  '<w:rPr>$codeFont<w:sz w:val="20"/><w:szCs w:val="20"/></w:rPr></w:style>',
  '<w:style w:type="character" w:styleId="Hyperlink">',
  '<w:name w:val="Hyperlink"/><w:rPr><w:color w:val="0563C1"/>',
  '<w:u w:val="single"/></w:rPr></w:style>',
  '<w:style w:type="table" w:default="1" w:styleId="TableNormal">',
  '<w:name w:val="Normal Table"/><w:tblPr><w:tblInd w:w="0" w:type="dxa"/>',
  '<w:tblCellMar><w:left w:w="108" w:type="dxa"/>',
  '<w:right w:w="108" w:type="dxa"/></w:tblCellMar></w:tblPr></w:style>',
  '<w:style w:type="table" w:styleId="TableGrid">',
  '<w:name w:val="Table Grid"/><w:basedOn w:val="TableNormal"/>',
  '<w:pPr><w:spacing w:after="0" w:line="240" w:lineRule="auto"/></w:pPr>',
  '<w:tblPr><w:tblBorders>',
  for (final side in const [
    'top', 'left', 'bottom', 'right', 'insideH', 'insideV', //
  ])
    '<w:$side w:val="single" w:sz="4" w:space="0" w:color="auto"/>',
  '</w:tblBorders></w:tblPr></w:style></w:styles>',
].join();

const String codeFont =
    '<w:rFonts w:ascii="Courier New" w:hAnsi="Courier New" '
    'w:cs="Courier New"/>';

/// The number of the list with dots. Lists with numbers follow, one for each,
/// because each counts by itself.
const int bulletList = 1;

/// The lists of a document, [numbered] with the level and the first number of
/// each.
String wordLists(List<({int level, int start})> numbered) => [
  '$xmlHead<w:numbering xmlns:w="$wordSpace">',
  for (final isNumbered in const [false, true]) ...[
    '<w:abstractNum w:abstractNumId="${isNumbered ? 1 : 0}">',
    '<w:multiLevelType w:val="hybridMultilevel"/>',
    for (var level = 0; level <= deepestLevel; level++)
      '<w:lvl w:ilvl="$level"><w:start w:val="1"/>'
          '<w:numFmt w:val="${isNumbered ? 'decimal' : 'bullet'}"/>'
          '<w:lvlText w:val='
          '"${isNumbered ? '%${level + 1}.' : _bullets[level % _bullets.length]}"/>'
          '<w:lvlJc w:val="left"/><w:pPr>'
          '<w:ind w:left="${listStep * (level + 1)}" w:hanging="360"/>'
          '</w:pPr></w:lvl>',
    '</w:abstractNum>',
  ],
  '<w:num w:numId="$bulletList"><w:abstractNumId w:val="0"/></w:num>',
  for (final (index, (:level, :start)) in numbered.indexed)
    '<w:num w:numId="${bulletList + 1 + index}"><w:abstractNumId w:val="1"/>'
        '<w:lvlOverride w:ilvl="$level"><w:startOverride w:val="$start"/>'
        '</w:lvlOverride></w:num>',
  '</w:numbering>',
].join();
