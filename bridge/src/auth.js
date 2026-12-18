import os from "node:os";
import { client, ApiError } from "./api.js";

export function deviceName() { return `${os.hostname().replace(/\.local$/, "")} bridge`; }

/** Sign in without a password: show a code, the user approves it in the browser (the same flow as the Mac app). */
export async function login({ baseUrl, apiKey }, say = console.log) {
  const api = client({ baseUrl, apiKey, token: "" });
  const start = await api.call("POST", "/api/v1/licenses/device/start", { product: "design-studio" }, { auth: false });
  say(`\nOpen ${start.verification_uri_complete}\nand check that the code is ${start.user_code}\n`);
  const give = Date.now() + start.expires_in * 1000;
  let wait = (start.interval || 5) * 1000;
  while (Date.now() < give) {
    await new Promise((r) => setTimeout(r, wait));
    try {
      const done = await api.call("POST", "/api/v1/licenses/device/token", {
        device_code: start.device_code,
        device: { hostname: deviceName(), os: `${os.platform()} ${os.release()}`, app_version: "bridge" },
      }, { auth: false });
      if (done.account_token) return { token: done.account_token, user: done.user?.email || done.user?.name || "" };
    } catch (e) {
      if (!(e instanceof ApiError)) throw e;
      if (e.reason === "authorization_pending") continue;
      if (e.reason === "slow_down") { wait += 5000; continue; }
      throw e;
    }
  }
  throw new ApiError("expired_token", 400);
}
