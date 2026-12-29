/// Runs before the scripts of the page, in every frame, in the world of the
/// page.
///
/// It takes away what goes around the proxy (WebRTC, WebTransport), and what
/// would act on the phone of the user without a question of ours: the place, the
/// clipboard and the share sheet. A page reaches fresh copies of all that
/// through a frame it has just made, or a window it has just made, so those
/// are cleaned when it looks into them. What is left open: `window[0]` of an empty frame in the moment before
/// the system has run this script there.
const String guardScript = r'''
(() => {
  const define = Object.defineProperty;
  const has = Object.prototype.hasOwnProperty;
  const done = new WeakSet();
  const refuse = (win) => () => win.Promise.reject(new win.DOMException('Not allowed', 'NotAllowedError'));
  const put = (target, name, value) => {
    if (!target || !(name in target)) return;
    try { define(target, name, { value: value, configurable: false, writable: false }); } catch (_) {}
  };
  const clean = (win) => {
    if (!win || done.has(win)) return;
    done.add(win);
    for (const name of ['RTCPeerConnection', 'webkitRTCPeerConnection', 'RTCDataChannel', 'RTCIceTransport', 'WebTransport']) {
      try { delete win[name]; } catch (_) {}
      put(win, name, undefined);
    }
    const place = win.Geolocation && win.Geolocation.prototype;
    const noPlace = (_, failed) => {
      if (typeof failed === 'function') {
        win.setTimeout(() => failed({ code: 1, message: 'Not allowed', PERMISSION_DENIED: 1, POSITION_UNAVAILABLE: 2, TIMEOUT: 3 }));
      }
    };
    put(place, 'getCurrentPosition', noPlace);
    put(place, 'watchPosition', (done, failed) => { noPlace(done, failed); return 0; });
    const clipboard = win.Clipboard && win.Clipboard.prototype;
    for (const name of ['read', 'readText', 'write', 'writeText']) put(clipboard, name, refuse(win));
    put(win.Navigator && win.Navigator.prototype, 'share', refuse(win));
    const open = win.open;
    put(win, 'open', (...more) => {
      const made = open.apply(win, more);
      try { if (made) clean(made); } catch (_) {}
      return made;
    });
    const documents = win.Document && win.Document.prototype;
    if (documents && documents.execCommand) {
      const run = documents.execCommand;
      put(documents, 'execCommand', function (name, ...more) {
        return /^\s*(copy|cut|paste)\s*$/i.test(String(name)) ? false : run.call(this, name, ...more);
      });
    }
    for (const name of ['HTMLIFrameElement', 'HTMLFrameElement', 'HTMLObjectElement', 'HTMLEmbedElement']) {
      const frame = win[name] && win[name].prototype;
      for (const look of ['contentWindow', 'contentDocument', 'getSVGDocument']) {
        if (!frame || !has.call(frame, look)) continue;
        const old = Object.getOwnPropertyDescriptor(frame, look);
        const seen = (value) => {
          // Of a frame from another site nothing can be read, nor cleaned.
          try { if (value) clean(value.defaultView || (value.document && value)); } catch (_) {}
          return value;
        };
        try {
          if (old.get) define(frame, look, { get() { return seen(old.get.call(this)); }, configurable: false, enumerable: old.enumerable });
          else define(frame, look, { value(...more) { return seen(old.value.apply(this, more)); }, configurable: false });
        } catch (_) {}
      }
    }
  };
  clean(window);
  // The agent can ask what a page has loaded, and 250 is not much.
  try { performance.setResourceTimingBufferSize(1500); } catch (_) {}
})();
''';

/// Keeps a click that nobody's finger made from opening the picker for files.
/// iOS shows it even for a page that nobody sees, and says nothing before. Runs
/// in a world of its own, before the listeners of the page.
const String filePickerScript = r'''
window.addEventListener('click', (event) => {
  if (event.isTrusted) return;
  for (const target of event.composedPath()) {
    if (target.localName === 'input' && target.type === 'file') return event.preventDefault();
    if (target.localName === 'label' && target.control && target.control.type === 'file') return event.preventDefault();
  }
}, true);
''';

/// Completes when nothing was added, changed or loaded for `quiet`
/// milliseconds, or after `most`.
const String settleScript = r'''
return await new Promise((resolve) => {
  let quietly;
  const finish = () => {
    clearTimeout(quietly);
    clearTimeout(end);
    changes.disconnect();
    if (loads) loads.disconnect();
    resolve(true);
  };
  const again = () => {
    clearTimeout(quietly);
    quietly = setTimeout(finish, quiet);
  };
  const end = setTimeout(finish, most);
  const changes = new MutationObserver(again);
  changes.observe(document, { subtree: true, childList: true, attributes: true, characterData: true });
  let loads;
  try {
    loads = new PerformanceObserver(again);
    loads.observe({ type: 'resource' });
  } catch (_) {}
  again();
});
''';

/// Taps for the systems that let no app make a real touch. The page sees that
/// they are not real (`isTrusted`), and most do not look.
const String tapScript = r'''
let doc = document;
let left = x;
let top = y;
let hit = doc.elementFromPoint(left, top);
for (let depth = 0; hit && depth < 20; depth++) {
  let inside = null;
  if (hit.shadowRoot) {
    inside = hit.shadowRoot.elementFromPoint(left, top);
  } else if (hit.localName === 'iframe' || hit.localName === 'frame') {
    let inner = null;
    try { inner = hit.contentDocument; } catch (_) {}
    if (!inner) return 'foreign';
    const box = hit.getBoundingClientRect();
    left -= box.left + hit.clientLeft;
    top -= box.top + hit.clientTop;
    doc = inner;
    inside = doc.elementFromPoint(left, top);
  }
  if (!inside || inside === hit) break;
  hit = inside;
}
if (!hit) return 'nothing';
const win = doc.defaultView;
const base = { bubbles: true, cancelable: true, composed: true, view: win, clientX: left, clientY: top, screenX: left, screenY: top };
const pointer = (type, more) => hit.dispatchEvent(new win.PointerEvent(type, {
  ...base, pointerId: 2, pointerType: 'touch', isPrimary: true, width: 20, height: 20, ...more,
}));
const touch = (type, isDown) => {
  if (!win.Touch || !win.TouchEvent) return true;
  let list = [];
  try {
    list = [new win.Touch({ identifier: 1, target: hit, clientX: left, clientY: top, screenX: left, screenY: top })];
  } catch (_) {}
  return hit.dispatchEvent(new win.TouchEvent(type, {
    ...base, touches: isDown ? list : [], targetTouches: isDown ? list : [], changedTouches: list,
  }));
};
const mouse = (type, more) => hit.dispatchEvent(new win.MouseEvent(type, { ...base, button: 0, detail: 1, ...more }));
pointer('pointerover');
pointer('pointerenter', { bubbles: false });
pointer('pointerdown', { buttons: 1, pressure: 0.5 });
const down = touch('touchstart', true);
pointer('pointerup', { buttons: 0 });
const up = touch('touchend', false);
pointer('pointerout');
// As after a real touch: whoever handles that one hears of no mouse.
if (!down || !up) return 'done';
mouse('mousemove');
if (mouse('mousedown', { buttons: 1 })) {
  const field = hit.closest('input, textarea, select, button, a[href], [tabindex], [contenteditable]');
  if (field) field.focus({ preventScroll: true });
}
mouse('mouseup');
if (typeof hit.click === 'function') hit.click();
else mouse('click');
return 'done';
''';
