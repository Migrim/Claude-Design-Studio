/** The one-auth.net endpoints the bridge uses (the same ones the Mac app talks to). */
export class ApiError extends Error {
  constructor(reason, status) { super(reason); this.reason = reason; this.status = status; }
}

export function client({ baseUrl, apiKey, token }) {
  async function call(method, route, body, { auth = true } = {}) {
    const headers = { Accept: "application/json", "X-License-Api-Key": apiKey };
    if (auth) headers.Authorization = `Bearer ${token}`;
    if (body !== undefined) headers["Content-Type"] = "application/json";
    let res;
    try {
      res = await fetch(baseUrl + route, { method, headers, body: body === undefined ? undefined : JSON.stringify(body), signal: AbortSignal.timeout(60_000) });
    } catch { throw new ApiError("network", 0); }
    const json = await res.json().catch(() => ({}));
    if (!res.ok) throw new ApiError(json.reason || json.error || `http_${res.status}`, res.status);
    return json;
  }
  return {
    call,
    poll: (hostname, busy) => call("POST", "/api/v1/remote/poll", { hostname, busy }),
    design: (id) => call("GET", `/api/v1/remote/jobs/${id}/design`),
    progress: (id, text) => call("POST", `/api/v1/remote/jobs/${id}/progress`, { text }),
    result: (id, body) => call("POST", `/api/v1/remote/jobs/${id}/result`, body),
    fail: (id, message) => call("POST", `/api/v1/remote/jobs/${id}`, { status: "failed", message }),
    offline: () => call("DELETE", "/api/v1/remote"),
  };
}
