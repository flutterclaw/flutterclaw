// The text of a page for reading, in Markdown and without what surrounds it.

const around = { nav: 1, footer: 1, aside: 1, button: 1, select: 1, input: 1, textarea: 1, dialog: 1, iframe: 1, svg: 1, canvas: 1, video: 1, audio: 1, form: 1, label: 1 };

function article() {
  const root = args.ref ? byRef(args.ref) : mainPart();
  if (args.ref && !root) return { stale: true };
  const out = { text: '', list: '', isWhole: root === document.body };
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

function block(out) {
  if (out.text && out.text.slice(-2) !== '\n\n') out.text += out.text.slice(-1) === '\n' ? '\n' : '\n\n';
}

function newLine(out) {
  if (out.text && out.text.slice(-1) !== '\n') out.text += '\n';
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
  if (silent[tag] || !isTop && around[tag] === 1 && !(tag === 'form' && out.isWhole)) return;
  if (tag === 'br') {
    newLine(out);
    return;
  }
  if (at.getAttribute('aria-hidden') === 'true') return;
  const style = styleOf(at);
  if (style.display === 'none' || style.visibility !== 'visible') return;
  const role = attribute(at, 'role');
  if (!isTop && (role === 'navigation' || role === 'button' || role === 'dialog' || role === 'complementary' || role === 'contentinfo')) return;
  const inside = () => eachChild(at, (child) => read(child, out, false));
  if (/^h[1-6]$/.test(tag)) {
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
  } else if (tag === 'tr') {
    newLine(out);
    let isFirst = true;
    for (let cell = at.firstElementChild; cell; cell = cell.nextElementSibling) {
      out.text += (isFirst ? '' : ' | ') + squeeze(cell.innerText || '');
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
}
