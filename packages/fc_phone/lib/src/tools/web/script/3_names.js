// The name of an element after https://www.w3.org/TR/accname-1.2/.

const inline = {
  a: 1, abbr: 1, b: 1, bdi: 1, bdo: 1, cite: 1, code: 1, data: 1, dfn: 1, em: 1, font: 1, i: 1, kbd: 1,
  mark: 1, q: 1, s: 1, samp: 1, small: 1, span: 1, strong: 1, sub: 1, sup: 1, time: 1, u: 1, var: 1, slot: 1,
};
const silent = { script: 1, style: 1, noscript: 1, template: 1, head: 1, link: 1, meta: 1, title: 1, wbr: 1, desc: 1 };

function nameOf(el, role) {
  return squeeze(textFor(el, { role: role, isTop: true, isLabelled: false, seen: new Set(), mayBeHidden: false }));
}

function textFor(node, how) {
  if (node.nodeType === 3) return node.data;
  if (node.nodeType !== 1 || how.seen.has(node)) return '';
  const el = node;
  const tag = el.localName;
  if (silent[tag] && !(how.isTop && tag === 'title')) return '';
  if (!how.isTop && !how.mayBeHidden) {
    if (el.getAttribute('aria-hidden') === 'true') return '';
    const style = styleOf(el);
    if (style.display === 'none' || style.visibility !== 'visible') return '';
  }
  how.seen.add(el);
  const inside = { isTop: false, isLabelled: how.isLabelled, seen: how.seen, mayBeHidden: how.mayBeHidden };

  if (!how.isLabelled) {
    const labelled = labelsById(el);
    if (labelled) return labelled;
  }
  const role = how.isTop && how.role !== undefined ? how.role : roleOf(el);
  if (!how.isTop) {
    // A control inside a label stands for its value.
    if (isSecret(el)) return '';
    if (role === 'textbox' || role === 'searchbox') return valueOf(el);
    if (role === 'combobox' || role === 'listbox') return chosenOf(el);
    if (role === 'slider' || role === 'spinbutton') return attribute(el, 'aria-valuetext') || valueOf(el);
  }
  const label = attribute(el, 'aria-label');
  if (label.trim()) return label;
  const native = nativeName(el, inside);
  if (native.trim()) return native;
  if (!how.isTop || nameFromContent[role] || how.fromContent) {
    const text = contentOf(el, inside);
    if (text.trim()) return text;
  }
  return attribute(el, 'title') || attribute(el, 'placeholder') || attribute(el, 'aria-placeholder');
}

// Calls `visit` for the elements `aria-labelledby` names.
function eachLabel(el, visit) {
  const ids = squeeze(attribute(el, 'aria-labelledby'));
  if (!ids) return;
  const root = el.getRootNode();
  let from = 0;
  for (let at = 0; at <= ids.length; at++) {
    if (at < ids.length && ids.charAt(at) !== ' ') continue;
    const target = root.getElementById(ids.slice(from, at));
    from = at + 1;
    if (target) visit(target);
  }
}

function labelsById(el) {
  let text = '';
  eachLabel(el, (target) => {
    const isHidden = styleOf(target).display === 'none' || styleOf(target).visibility !== 'visible';
    text += ' ' + textFor(target, {
      isTop: true, fromContent: true, isLabelled: true, seen: new Set(), mayBeHidden: isHidden,
    });
  });
  return text.trim();
}

function nativeName(el, inside) {
  switch (el.localName) {
    case 'input':
      switch (el.type) {
        case 'submit': return attribute(el, 'value') || 'Submit';
        case 'reset': return attribute(el, 'value') || 'Reset';
        case 'button': return attribute(el, 'value');
        case 'image': return labelText(el, inside) || attribute(el, 'alt') || attribute(el, 'title') || 'Submit';
      }
      return labelText(el, inside);
    case 'textarea':
    case 'select':
    case 'button':
    case 'meter':
    case 'progress':
    case 'output':
      return labelText(el, inside);
    case 'img':
    case 'area':
      return attribute(el, 'alt');
    case 'svg':
      return firstText(el, 'title', inside);
    case 'fieldset':
      return firstText(el, 'legend', inside);
    case 'table':
      return firstText(el, 'caption', inside);
    case 'figure':
      return firstText(el, 'figcaption', inside);
    case 'details':
      return firstText(el, 'summary', inside);
  }
  return '';
}

function labelText(el, inside) {
  const labels = el.labels;
  let text = '';
  for (let i = 0; labels && i < labels.length; i++) {
    text += ' ' + textFor(labels[i], {
      isTop: true, fromContent: true, isLabelled: inside.isLabelled, seen: inside.seen, mayBeHidden: false,
    });
  }
  return text.trim();
}

function firstText(el, tag, inside) {
  for (let child = el.firstElementChild; child; child = child.nextElementSibling) {
    if (child.localName === tag) {
      return textFor(child, {
        isTop: true, fromContent: true, isLabelled: true, seen: inside.seen, mayBeHidden: false,
      });
    }
  }
  return '';
}

function contentOf(el, inside) {
  let text = '';
  eachChild(el, (child) => {
    const part = textFor(child, inside);
    if (!part) return;
    text += child.nodeType === 1 && !inline[child.localName] ? ' ' + part + ' ' : part;
  });
  // Icons made of letters by a style sheet have no name, words do.
  if (!text.trim()) text = generated(el, '::before') + ' ' + generated(el, '::after');
  return text;
}

function generated(el, which) {
  const content = el.ownerDocument.defaultView.getComputedStyle(el, which).content;
  const match = /^"((?:[^"\\]|\\.)*)"$/.exec(content);
  return match && /[\p{L}\p{N}]/u.test(match[1]) ? match[1].replace(/\\(.)/g, '$1') : '';
}

function valueOf(el) {
  if (el.localName === 'input' || el.localName === 'textarea') return el.value;
  if (el.isContentEditable) return el.innerText;
  return attribute(el, 'aria-valuetext') || attribute(el, 'aria-valuenow') || el.textContent;
}

function chosenOf(el) {
  if (el.localName === 'select') {
    let text = '';
    for (let i = 0; i < el.options.length; i++) {
      const option = el.options[i];
      if (option.selected) text += (text ? ', ' : '') + (option.label || option.text);
    }
    return text;
  }
  if (el.localName === 'input') return el.value;
  const chosen = el.querySelector('[role=option][aria-selected=true]');
  return chosen ? squeeze(chosen.textContent) : el.getAttribute('role') === 'combobox' ? squeeze(el.textContent) : '';
}
