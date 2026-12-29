// What stands around one element, for the user who decides about pressing it.

// Each line of the answer is a short text of the page as it is seen: its place
// in the page, how many steps up from the element the two have something in
// common, how many pixels lie between them, and the words. Fields and buttons
// are left out.
function beside() {
  const el = byRef(args.ref);
  if (!el) return { stale: true };
  const how = { el: el, levels: new WeakMap(), text: '', count: 0, at: 0 };
  let level = 0;
  for (let at = el; at;) {
    how.levels.set(at, level++);
    const isTop = at.nodeType === 9;
    at = isTop ? at !== document && at.defaultView ? at.defaultView.frameElement : null : parentOf(at);
  }
  const rest = gather(document.body, how, level);
  if (rest) tellBeside(rest, how, level);
  return { text: how.text, next: state.next };
}

// The words in `node` when they are few, for whoever is around it to join. With
// more, or with the element or a field among them, they are told, and it is null.
function gather(node, how, level) {
  const at = how.at++;
  if (node.nodeType === 3) {
    const words = squeeze(node.data);
    if (!words) return { text: '', box: null, doc: null, at: 0 };
    const range = node.ownerDocument.createRange();
    range.selectNodeContents(node);
    return { text: node.data, box: range.getBoundingClientRect(), doc: node.ownerDocument, at: at };
  }
  const nothing = { text: '', box: null, doc: null, at: 0 };
  if (node.nodeType !== 1 || silent[node.localName]) return nothing;
  const style = styleOf(node);
  if (style.display === 'none' || style.opacity === '0') return nothing;
  if (node === how.el || isField(node) || node.localName === 'select' || roleOf(node) === 'button') return null;
  const own = how.levels.get(node);
  if (own !== undefined) level = own;
  if (node.localName === 'iframe' || node.localName === 'frame') {
    const doc = documentOf(node);
    return doc ? gather(doc.body, how, level) : nothing;
  }

  const kids = [];
  let isWhole = own === undefined;
  eachChild(node, (child) => {
    if (child.nodeType === 3 && style.visibility !== 'visible') return;
    const part = gather(child, how, level);
    if (part === null) isWhole = false;
    push(kids, part);
  });
  let text = generated(node, '::before');
  for (let i = 0; i < kids.length; i++) if (kids[i]) text += kids[i].text;
  text += generated(node, '::after');
  // "45" and a small "99" are not "4599".
  if (!inline[node.localName] || node.localName === 'sup' || node.localName === 'sub' ||
    style.display !== 'inline') text = ' ' + text + ' ';
  if (isWhole && squeeze(text).length <= 120) {
    return { text: text, box: node.getBoundingClientRect(), doc: node.ownerDocument, at: at };
  }

  // What is on one line belongs together, such as "Total" and its sum.
  let line = null;
  for (let i = 0; i < kids.length; i++) {
    const kid = kids[i];
    if (kid && !squeeze(kid.text)) continue;
    if (kid && line && isBeside(line.box, kid.box) && squeeze(line.text + ' ' + kid.text).length <= 120) {
      line = { text: line.text + ' ' + kid.text, box: kid.box, doc: kid.doc, at: line.at };
      continue;
    }
    if (line) tellBeside(line, how, level);
    line = kid;
  }
  if (line) tellBeside(line, how, level);
  return null;
}

function isBeside(one, other) {
  const middle = (other.top + other.bottom) / 2;
  return middle > one.top && middle < one.bottom;
}

function tellBeside(part, how, level) {
  const words = squeeze(part.text);
  if (!words || !part.box || !part.box.width || !part.box.height || how.count >= 5000) return;
  let gap = 0;
  if (part.doc === how.el.ownerDocument) {
    const from = how.el.getBoundingClientRect();
    gap = Math.max(0, part.box.top - from.bottom, from.top - part.box.bottom) +
      Math.max(0, part.box.left - from.right, from.left - part.box.right);
  }
  // Long texts end somewhere, and the sum can be in any of their sentences.
  const pieces = words.length > 240 ? words.replace(/([.;:!?。！？])\s/g, '$1\n').split('\n') : [words];
  for (let i = 0; i < pieces.length; i++) {
    how.count++;
    how.text += part.at + ' ' + level + ' ' + Math.round(gap) + ' ' + cut(pieces[i], 240) + '\n';
  }
}
