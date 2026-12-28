// The Control UI from an official gateway on this computer, pointed at the
// phone the way docs/connect.md says.
import { Page } from './browser.mjs';
import { check, scenario } from './lab.mjs';
import { startMockModel } from './mock_model.mjs';
import { RealGateway } from './real_gateway.mjs';
import { clearStage, setStage } from './stage.mjs';

let phone;
let recorder;
let ui;

await scenario(
  'Control UI of an OpenClaw gateway',
  {
    async 'signs in at the phone'() {
      await ui.shot('before');
      await ui.signIn(recorder.url, phone.token);
      await ui.waitFor('Approve this browser');
      await phone.pair();
      await ui.composer.waitFor({ timeout: 40_000 });
    },
    async 'chats with the agent of the phone'() {
      await ui.send('hello');
      await ui.waitFor('Mock reply to: hello');
      await ui.shot('chat');
      check(recorder.calls().some(({ method }) => method === 'chat.send'), 'It went somewhere else.');
    },
    async 'stays with the phone after a reload'() {
      await ui.page.reload({ waitUntil: 'load' });
      // Its gateway knows neither this browser nor the chat, and offers this instead.
      const login = ui.page.getByRole('link', { name: 'Log in' });
      await login.or(ui.composer).first().waitFor();
      if (await login.isVisible()) await login.click();
      await ui.waitFor('Mock reply to: hello');
    },
    async 'no errors in the page'() {
      check(!ui.problems.length, ui.problems.join('\n'));
    },
  },
  {
    async before(context) {
      context.gatewayModel = await startMockModel();
      context.gateway = await RealGateway.start({ model: context.gatewayModel, name: 'page-gateway' });
      const origin = `http://127.0.0.1:${context.gateway.port}`;
      await setStage(context, 'page', {
        settings: JSON.stringify({ gateway: { allowed_origins: [origin] } }),
      });
      ({ phone, recorder } = context);
      ui = await Page.open(origin, 'page');
      let failed = 0;
      context.onFailure = () => ui.shot(`failed-${++failed}`);
    },
    async after(context) {
      await ui?.close();
      await context.gateway?.close();
      context.gatewayModel?.close();
      await clearStage(context);
    },
  },
);
