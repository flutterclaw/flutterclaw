// The Control UI in front of the phone.
import { check, scenario, serveControlUi, sleep, until } from './lab.mjs';
import { Page } from './browser.mjs';
import { clearStage, setStage } from './stage.mjs';

let phone;
let recorder;
let site;
let ui;

await scenario(
  'Control UI',
  {
    async 'an address that is not allowed'() {
      const stranger = await serveControlUi();
      const other = await Page.open(stranger.origin, 'stranger');
      await other.signIn(recorder.url, phone.token);
      await sleep(3000);
      await other.shot('refused');
      const text = await other.text();
      await other.close();
      stranger.close();
      return text.slice(0, 500);
    },
    async 'pairing by request'() {
      ui = await Page.open(site.origin, 'control');
      await ui.shot('login');
      await ui.signIn(recorder.url, phone.token);
      await sleep(4000);
      await ui.shot('pairing');
      const text = await ui.text();
      return text.slice(0, 900);
    },
  },
  {
    async before(context) {
      site = await serveControlUi();
      await setStage(context, 'control_ui', {
        settings: JSON.stringify({ gateway: { allowed_origins: [site.origin] } }),
      });
      ({ phone, recorder } = context);
    },
    async after(context) {
      await ui?.close();
      site?.close();
      await clearStage(context);
    },
  },
);
