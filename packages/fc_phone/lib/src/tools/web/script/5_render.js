// The outline as lines of text.

// Quotes inside of a text become single ones, and there are no line breaks:
// nothing a page says can look like the end of a text or like another line.
function quoted(text) {
  return '"' + text.replace(/["\u201c\u201d]/g, "'") + '"';
}

function isEmpty(made) {
  if (made.role === 'text') {
    made.name = squeeze(made.name);
    return !made.name;
  }
  if (made.ref || made.name || made.state || made.role === 'canvas' || made.role === 'video') return false;
  for (let i = 0; i < made.kids.length; i++) if (!isEmpty(made.kids[i])) return false;
  return true;
}

function render(made, indent, prefix, lines) {
  if (isEmpty(made)) return;
  if (made.role === 'text') {
    line(lines, indent + prefix + quoted(cut(made.name, 300)));
    return;
  }
  if (made.role === 'more') {
    line(lines, indent + '… ' + made.name + ', see browser_snapshot with ref ' + made.ref);
    return;
  }
  const head = prefix + (made.ref ? '[' + made.ref + '] ' : '') + made.role +
    (made.name ? ' ' + quoted(cut(made.name, 160)) : '') + made.state;
  const kids = { list: [] };
  for (let i = 0; i < made.kids.length; i++) if (!isEmpty(made.kids[i])) push(kids.list, made.kids[i]);
  const count = kids.list.length;
  if (count === 0) {
    line(lines, indent + head);
  } else if (count === 1 && head.length < 200) {
    // One thing in another needs no line of its own.
    render(kids.list[0], indent, head + ': ', lines);
  } else if (made.role !== 'row' || !renderRow(kids.list, indent, head, lines)) {
    line(lines, indent + head);
    for (let i = 0; i < count; i++) render(kids.list[i], indent + ' ', '', lines);
  }
}

// A row whose cells hold one thing each takes one line.
function renderRow(cells, indent, head, lines) {
  let text = '';
  for (let i = 0; i < cells.length; i++) {
    const cell = { text: '', count: 0 };
    render(cells[i], '', '', cell);
    if (cell.count !== 1) return false;
    const inside = cell.text.replace(/\n$/, '').replace(/^cell(: | (?=["[]))/, '');
    text += (i ? ' | ' : '') + inside;
  }
  line(lines, indent + head + ': ' + text);
  return true;
}

function line(lines, text) {
  lines.text += text + '\n';
  lines.count++;
}
