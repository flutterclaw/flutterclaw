switch (op) {
  case 'snapshot': return snapshot();
  case 'article': return article();
  case 'look': return look();
  case 'aim': return aim();
  case 'release': return release();
  case 'fill': return fill();
  case 'file': return giveFile();
  case 'veil': return veil();
  case 'unveil': return unveil();
  case 'submit': return submit(byRef(args.ref));
  case 'scroll': return scroll();
  case 'press': return press();
  case 'hover': return hover();
  case 'html': return html();
  case 'requests': return requests();
  case 'words': return await words();
  case 'place': return place();
  case 'beside': return beside();
  case 'storage': return storage();
}
