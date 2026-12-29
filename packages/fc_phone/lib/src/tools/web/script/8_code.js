// What stands behind the page: its code, and what it has loaded.

// The code of the page or of one element, without what is in secret fields.
function html() {
  const root = args.ref ? byRef(args.ref) : document.documentElement;
  if (!root) return { stale: true };
  const copy = root.cloneNode(true);
  const real = root.querySelectorAll('*');
  const copied = copy.querySelectorAll('*');
  for (let i = -1; i < real.length; i++) {
    const at = i < 0 ? root : real[i];
    const to = i < 0 ? copy : copied[i];
    if (isField(at) && isSecret(at) && to.hasAttribute('value')) to.setAttribute('value', '');
  }
  return {
    text: copy.outerHTML,
    title: cut(squeeze(document.title), 200),
    address: location.href,
    next: state.next,
  };
}

function requests() {
  const out = { text: '', count: 0 };
  addRequests(window, out);
  return { text: out.text, title: cut(squeeze(document.title), 200), address: location.href, next: state.next };
}

function addRequests(win, out) {
  const kinds = { navigation: 1, resource: 1 };
  for (const kind in kinds) {
    const found = win.performance.getEntriesByType(kind);
    for (let i = 0; i < found.length; i++) {
      const it = found[i];
      const size = it.transferSize || it.encodedBodySize || 0;
      out.text += (kind === 'navigation' ? 'page' : it.initiatorType || 'other') +
        (it.responseStatus ? ' ' + it.responseStatus : '') + (size ? ' ' + Math.ceil(size / 1024) + ' KB' : '') +
        ' ' + Math.round(it.duration) + ' ms ' + squeeze(it.name) + '\n';
    }
  }
  const frames = win.document.querySelectorAll('iframe');
  for (let i = 0; i < frames.length; i++) {
    const doc = documentOf(frames[i]);
    if (doc) addRequests(doc.defaultView, out);
  }
}

// All words of the page, for whoever waits for some. They are compared outside:
// the page must not learn what is waited for.
async function words() {
  if (args.pause) {
    // Not with `Promise`, which a page can have replaced.
    await { then: (done) => void setTimeout(done, args.pause) };
  }
  const out = { text: '' };
  addWords(document.body, out);
  const seen = snapshot();
  return { text: out.text + '\n' + (seen.text || ''), isThere: !!args.held && !!byRef(args.held), next: state.next };
}

function addWords(root, out) {
  if (!root) return;
  out.text += (root.innerText === undefined ? root.textContent : root.innerText) + '\n';
  const all = root.querySelectorAll('*');
  for (let i = 0; i < all.length; i++) {
    const el = all[i];
    if (el.shadowRoot) {
      for (let child = el.shadowRoot.firstElementChild; child; child = child.nextElementSibling) {
        if (child.localName !== 'style') addWords(child, out);
      }
    } else if (el.localName === 'iframe') {
      const doc = documentOf(el);
      if (doc) addWords(doc.body, out);
    }
  }
}

// Brings the element into view. Returns the part of it that can be seen.
function place() {
  const el = byRef(args.ref);
  if (!el) return { stale: true };
  if (!el.getClientRects().length) return { isHidden: true };
  el.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' });
  const box = el.getBoundingClientRect();
  if (box.top < 0) el.scrollIntoView({ block: 'start', inline: 'center', behavior: 'instant' });
  const now = el.getBoundingClientRect();
  let left = now.left;
  let top = now.top;
  for (let win = el.ownerDocument.defaultView; win !== window;) {
    const frame = win.frameElement;
    const outer = frame.getBoundingClientRect();
    left += outer.left + frame.clientLeft;
    top += outer.top + frame.clientTop;
    win = frame.ownerDocument.defaultView;
  }
  const right = Math.min(left + now.width, window.innerWidth);
  const bottom = Math.min(top + now.height, window.innerHeight);
  left = Math.max(left, 0);
  top = Math.max(top, 0);
  return right - left < 1 || bottom - top < 1 ? { isHidden: true } :
    { left: left, top: top, width: right - left, height: bottom - top };
}

// What the site keeps in the page. Only for what the user has allowed.
function storage() {
  const held = args.where === 'session' ? window.sessionStorage : window.localStorage;
  if (args.isAll) {
    const items = [];
    for (let i = 0; i < held.length; i++) items.push([held.key(i), held.getItem(held.key(i))]);
    return { origin: location.origin, items: items };
  }
  if (args.name && args.value !== undefined) {
    held.setItem(args.name, args.value);
    return { count: 1 };
  }
  if (args.isRemoved) {
    const count = args.name ? held.getItem(args.name) === null ? 0 : 1 : held.length;
    if (args.name) held.removeItem(args.name);
    else held.clear();
    return { count: count };
  }
  let text = '';
  let count = 0;
  for (let i = 0; i < held.length; i++) {
    const name = held.key(i);
    if (args.name && name !== args.name) continue;
    text += name + ' = ' + String(held.getItem(name)).replace(/\r?\n/g, '\\n') + '\n';
    count++;
  }
  return { text: text, count: count };
}
