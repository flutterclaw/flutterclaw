// A phone, a model and a recorder between the phone and its clients.
import { forgetClients } from './lab.mjs';
import { startMockModel } from './mock_model.mjs';
import { Phone } from './phone.mjs';
import { startRecorder } from './recorder.mjs';

export async function setStage(context, name, { settings } = {}) {
  forgetClients(name);
  context.model = await startMockModel();
  context.phone = await Phone.start({ model: context.model, name, settings });
  context.recorder = await startRecorder(context.phone.url, name);
  context.token = context.phone.token;
}

export async function clearStage({ phone, model, recorder }) {
  recorder?.close();
  await phone?.close();
  model?.close();
}
