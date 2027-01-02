// The text of a page for reading, in Markdown and without what surrounds it.

// What has 2 is left out of the cells of a table too.
const around = { nav: 1, footer: 1, aside: 1, button: 1, select: 2, input: 2, textarea: 2, dialog: 1, iframe: 2, svg: 2, canvas: 2, video: 2, audio: 2, form: 1, label: 1 };

function article() {
  const root = args.ref ? byRef(args.ref) : mainPart();
  if (args.ref && !root) return { stale: true };
  const out = { text: '', list: '', lastLink: '', isFlat: false, isWhole: root === document.body };
  if (root) read(root, out, true);
  return {
    text: out.text.replace(/[ \t]+\n/g, '\n').replace(/\n{3,}/g, '\n\n').trim(),
    title: cut(squeeze(document.title), 200),
    address: location.href,
    next: state.next,
  };
}

// The element with the text people come for.
function mainPart() {
  const found = document.querySelectorAll('article,main,[role=main],[itemprop=articleBody]');
  const all = document.body ? document.body.innerText.length : 0;
  let best = null;
  let length = 0;
  for (let i = 0; i < found.length; i++) {
    const size = found[i].innerText.length;
    // The outer one wins unless the inner one is almost all of it.
    if (size > length && !(best && contains(found[i], best) && length > size * 0.8) ||
        best && contains(best, found[i]) && size > length * 0.8) {
      best = found[i];
      length = size;
    }
  }
  return best && length > 200 && length > all * 0.15 ? best : document.body;
}

// The address [el] leads to, or nothing when it stays on the page or is of no
// use in text.
function addressOf(el) {
  if (el.localName !== 'a' || !el.hasAttribute('href')) return '';
  const address = '' + el.href;
  if (!/^https?:/.test(address) || address.length > 300) return '';
  try {
    new URL(address);
  } catch (_) {
    return '';
  }
  // After the # of one page can stand another one, which then begins with / or !.
  const mark = address.indexOf('#');
  if (mark >= 0 && !/^#[!/]/.test(address.slice(mark)) &&
      address.slice(0, mark) === ('' + el.ownerDocument.URL).split('#')[0]) return '';
  return address.replace(/\(/g, '%28').replace(/\)/g, '%29');
}

// Puts the address of a link to its words, which are what was read since
// [start]. Cards link the same page from their picture, name and price, and the
// first one is enough. Returns whether an address was written.
function link(at, out, start) {
  const all = out.text.slice(start);
  const words = all.trim();
  const address = words && addressOf(at);
  if (!address || address === out.lastLink) return false;
  out.lastLink = address;
  if (words === address) return false;
  const end = start + all.replace(/\s+$/, '').length;
  // Brackets do not go around several blocks.
  const isOneLine = words.indexOf('\n') < 0 && !/^(#+|-) /.test(words);
  out.text = isOneLine
    ? out.text.slice(0, end - words.length) + '[' + words + '](' + address + ')' + out.text.slice(end)
    : out.text.slice(0, end) + ' <' + address + '>' + out.text.slice(end);
  return true;
}

// What a cell says, on one line.
function cellText(cell, out) {
  const words = squeeze(cell.innerText || '');
  if (!words || !cell.querySelector('a[href]')) return words;
  const inside = { text: '', list: '', lastLink: out.lastLink, isFlat: true, isWhole: false };
  eachChild(cell, (child) => read(child, inside, false));
  out.lastLink = inside.lastLink;
  return squeeze(inside.text);
}

function space(out) {
  if (out.text && !/\s$/.test(out.text)) out.text += ' ';
}

function block(out) {
  if (out.isFlat) space(out);
  else if (out.text && out.text.slice(-2) !== '\n\n') out.text += out.text.slice(-1) === '\n' ? '\n' : '\n\n';
}

function newLine(out) {
  if (out.isFlat) space(out);
  else if (out.text && out.text.slice(-1) !== '\n') out.text += '\n';
}

function read(at, out, isTop) {
  if (at.nodeType === 3) {
    let text = at.data.replace(/[\s\u00a0]+/g, ' ');
    if (!out.text || /\s$/.test(out.text)) text = text.replace(/^ /, '');
    out.text += text;
    return;
  }
  if (at.nodeType !== 1) return;
  const tag = at.localName;
  if (silent[tag] || !isTop && around[tag] >= (out.isFlat ? 2 : 1) && !(tag === 'form' && out.isWhole)) return;
  if (tag === 'br') {
    newLine(out);
    return;
  }
  if (at.getAttribute('aria-hidden') === 'true') return;
  const style = styleOf(at);
  if (style.display === 'none' || style.visibility !== 'visible') return;
  const role = attribute(at, 'role');
  if (!isTop && !out.isFlat && (role === 'navigation' || role === 'button' || role === 'dialog' || role === 'complementary' || role === 'contentinfo')) return;
  const start = out.text.length;
  const inside = () => eachChild(at, (child) => read(child, out, false));
  if (out.isFlat && tag !== 'img') {
    const isApart = !/^(inline|contents)/.test(style.display);
    if (isApart) space(out);
    inside();
    if (isApart) space(out);
  } else if (/^h[1-6]$/.test(tag)) {
    block(out);
    out.text += '######'.slice(0, +tag.charAt(1)) + ' ';
    inside();
    block(out);
  } else if (tag === 'li') {
    newLine(out);
    const outer = out.list;
    out.text += outer + '- ';
    out.list = outer + '  ';
    inside();
    out.list = outer;
    newLine(out);
  } else if (tag === 'pre') {
    block(out);
    out.text += '```\n' + at.innerText.replace(/\n+$/, '') + '\n```';
    block(out);
    // A list of files has its links here. Those in code lead to explanations.
    if (!at.querySelector('code')) {
      const links = at.querySelectorAll('a[href]');
      for (let i = 0; i < links.length; i++) {
        const before = out.text.length;
        out.text += squeeze(links[i].innerText || '');
        if (link(links[i], out, before)) newLine(out); else out.text = out.text.slice(0, before);
      }
      block(out);
    }
  } else if (tag === 'tr') {
    newLine(out);
    let isFirst = true;
    for (let cell = at.firstElementChild; cell; cell = cell.nextElementSibling) {
      out.text += (isFirst ? '' : ' | ') + cellText(cell, out);
      isFirst = false;
    }
    newLine(out);
  } else if (tag === 'img') {
    const name = squeeze(attribute(at, 'alt'));
    if (name) out.text += '[picture: ' + cut(name, 200) + ']';
  } else if (tag === 'p' || tag === 'blockquote' || tag === 'table' || tag === 'ul' || tag === 'ol' || tag === 'figure') {
    if (out.list) newLine(out); else block(out);
    inside();
    if (out.list) newLine(out); else block(out);
  } else {
    const isBlock = style.display !== 'inline' && style.display !== 'contents' && style.display !== 'inline-block';
    if (isBlock) newLine(out);
    inside();
    if (isBlock) newLine(out);
  }
  if (tag === 'a') link(at, out, start);
}
