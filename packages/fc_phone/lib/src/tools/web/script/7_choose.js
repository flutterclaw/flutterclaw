// Choosing an option of a list.

function choose(el, text) {
  const wanted = squeeze(text).toLowerCase();
  let found = null;
  for (let i = 0; i < el.options.length; i++) {
    const option = el.options[i];
    const name = squeeze(option.label || option.text);
    if (name.toLowerCase() === wanted || option.value === text) {
      if (option.disabled) return { problem: 'The option ' + quoted(name) + ' is not available.' };
      found = option;
      break;
    }
  }
  if (!found) return { problem: 'It has no option ' + quoted(cut(text, 60)) + '.' + othersThan(wanted, el) };
  el.focus({ preventScroll: true });
  if (!el.multiple) el.selectedIndex = found.index;
  else found.selected = !found.selected;
  typed(el, text);
  changed(el);
  return { value: cut(squeeze(found.label || found.text), 200) };
}

// The options that are most like the wanted one, or else the first ones.
function othersThan(wanted, el) {
  const most = 20;
  const words = wordsOf(wanted);
  let best = 0;
  let count = 0;
  let names = '';
  let all = 0;
  for (let i = 0; i < el.options.length; i++) {
    const name = squeeze(el.options[i].label || el.options[i].text);
    if (!name) continue;
    all++;
    const like = likeness(name.toLowerCase(), wanted, words);
    if (like < best) continue;
    if (like > best) {
      best = like;
      count = 0;
      names = '';
    }
    if (count++ < most) names += (names ? ', ' : '') + quoted(cut(name, 60));
  }
  if (!all) return '';
  const rest = all > Math.min(count, most) ? ' All ' + all + ' are in browser_snapshot with ref ' + refOf(el) + '.' : '';
  return rest + ' There are ' + names + '.';
}

// A number counts only as a whole: 9 is in 9:15, but not in 19.
function likeness(name, wanted, words) {
  if (!/^\d+$/.test(wanted) && name.indexOf(wanted) >= 0) return 1000;
  const own = wordsOf(name);
  let shared = 0;
  for (let i = 0; i < words.length; i++) {
    let at = 0;
    while (at < own.length && own[at] !== words[i]) at++;
    if (at < own.length) shared++;
  }
  return shared;
}

function wordsOf(text) {
  const words = text.match(/\d+|\p{L}[\p{L}\p{M}]*/gu) || [];
  for (let i = 0; i < words.length; i++) words[i] = words[i].replace(/^0+(?=\d)/, '');
  return words;
}
