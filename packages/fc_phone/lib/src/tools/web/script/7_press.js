// Keys and the mouse, for pages that listen to them.

const keyCodes = {
  Enter: 13, Tab: 9, Escape: 27, Backspace: 8, Delete: 46, ' ': 32, ArrowLeft: 37, ArrowUp: 38, ArrowRight: 39,
  ArrowDown: 40, Home: 36, End: 35, PageUp: 33, PageDown: 34,
};

// Presses one key and does what a browser does with it, unless a script of the
// page took it.
function press() {
  let el = args.ref ? byRef(args.ref) : document.activeElement || document.body;
  if (!el) return args.ref ? { stale: true } : {};
  const isPlain = !args.ctrl && !args.alt && !args.meta;
  if (args.ref && typeof el.focus === 'function') el.focus({ preventScroll: true });
  if (args.key === 'Enter' && isPlain && !args.shift && el.localName === 'input') return submit(el);
  const win = el.ownerDocument.defaultView;
  const key = args.key;
  const number = keyCodes[key] || (/^F\d+$/.test(key) ? 111 + +key.slice(1) : key.toUpperCase().charCodeAt(0));
  const code = key === ' ' ? 'Space' : key.length > 1 ? key : /[a-z]/i.test(key) ? 'Key' + key.toUpperCase() : /\d/.test(key) ? 'Digit' + key : '';
  const send = (type) => el.dispatchEvent(new win.KeyboardEvent(type, {
    key: key, code: code, keyCode: number, which: number, bubbles: true, cancelable: true, composed: true,
    ctrlKey: !!args.ctrl, shiftKey: !!args.shift, altKey: !!args.alt, metaKey: !!args.meta,
  }));
  const isLeft = send('keydown') && (key.length > 1 && key !== 'Enter' || !isPlain || send('keypress'));
  if (isLeft && el.isConnected) {
    if (isPlain) pressed(el, key);
    else if ((args.ctrl || args.meta) && /^a$/i.test(key)) selectAll(el);
  }
  if (el.isConnected) send('keyup');
  return {};
}

function takesText(el) {
  return el.isContentEditable || el.localName === 'textarea' ||
    el.localName === 'input' && !/^(checkbox|radio|button|submit|reset|image|file|range|color)$/.test(el.type);
}

function pressed(el, key) {
  const isText = takesText(el) && el.readOnly !== true;
  const doc = el.ownerDocument;
  if (key === 'Tab') moveFocus(el, args.shift ? -1 : 1);
  else if (key === 'Escape') closeTop();
  else if (isText) {
    if (isSecret(el)) return;
    if (key === 'Backspace') doc.execCommand('delete');
    else if (key === 'Delete') doc.execCommand('forwardDelete');
    else if (key === 'Enter') doc.execCommand(el.localName === 'textarea' ? 'insertLineBreak' : 'insertParagraph');
    else if (key.length === 1) doc.execCommand('insertText', false, args.shift ? key.toUpperCase() : key);
  } else if ((key === 'Enter' || key === ' ') && el !== doc.body && (isFocusable(el) || controls[roleOf(el)] === 1)) {
    if (key === 'Enter' || el.localName !== 'a') el.click();
  } else {
    const way = { PageDown: 'down', PageUp: 'up', ' ': 'down', Home: 'top', End: 'bottom', ArrowDown: 'line down', ArrowUp: 'line up' }[key];
    if (way) scrollPage(way);
  }
}

function selectAll(el) {
  if (typeof el.select === 'function') el.select();
  else el.ownerDocument.defaultView.getSelection().selectAllChildren(el.isContentEditable ? el : el.ownerDocument.body);
}

function moveFocus(el, step) {
  const all = el.ownerDocument.querySelectorAll('a[href],button,input,select,textarea,summary,iframe,[tabindex],[contenteditable=""],[contenteditable=true]');
  let first = null;
  let before = null;
  let isPast = false;
  let next = null;
  for (let i = 0; i < all.length; i++) {
    const other = all[i];
    if (other === el) {
      isPast = true;
      if (step < 0 && before) break;
      continue;
    }
    if (other.tabIndex < 0 || other.disabled || !other.getClientRects().length) continue;
    if (!first) first = other;
    if (step > 0 && isPast) {
      next = other;
      break;
    }
    before = other;
  }
  next = step < 0 ? before : next || first;
  if (next) next.focus();
}

// What lies on top closes, when it is one that the browser itself has opened.
function closeTop() {
  const dialogs = document.querySelectorAll('dialog[open]');
  for (let i = dialogs.length - 1; i >= 0; i--) {
    if (!isModal(dialogs[i])) continue;
    if (dialogs[i].dispatchEvent(new Event('cancel', { cancelable: true }))) dialogs[i].close();
    return;
  }
  try {
    const open = document.querySelectorAll('[popover]:popover-open');
    if (open.length) open[open.length - 1].hidePopover();
  } catch (_) {} // Not every system knows them.
}

function scrollPage(way) {
  const el = document.scrollingElement || document.documentElement;
  const step = way.slice(0, 4) === 'line' ? 40 : window.innerHeight * 0.85;
  const to = way === 'top' ? 0 : way === 'bottom' ? el.scrollHeight : el.scrollTop + (way.slice(-2) === 'up' ? -step : step);
  el.scrollTo({ top: to, behavior: 'instant' });
}

// A mouse that comes to rest on the element. What only the style of the page
// does then cannot be brought about by a script.
function hover() {
  const el = byRef(args.ref);
  if (!el) return { stale: true };
  if (!el.getClientRects().length) return { isHidden: true };
  el.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' });
  const box = el.getBoundingClientRect();
  const win = el.ownerDocument.defaultView;
  const at = { clientX: box.left + box.width / 2, clientY: box.top + box.height / 2, view: win, composed: true };
  const send = (target, type, bubbles) => {
    const isMouse = type.slice(0, 5) === 'mouse';
    const made = isMouse ? new win.MouseEvent(type, { ...at, bubbles: bubbles, cancelable: bubbles }) :
      new win.PointerEvent(type, { ...at, bubbles: bubbles, cancelable: bubbles, pointerType: 'mouse', pointerId: 1, isPrimary: true });
    target.dispatchEvent(made);
  };
  const enter = (target) => {
    const outer = parentOf(target);
    if (outer && outer.nodeType === 1) enter(outer);
    send(target, 'pointerenter', false);
    send(target, 'mouseenter', false);
  };
  send(el, 'pointerover', true);
  send(el, 'mouseover', true);
  enter(el);
  send(el, 'pointermove', true);
  send(el, 'mousemove', true);
  return {};
}
