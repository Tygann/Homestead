import assert from "node:assert/strict";
import test from "node:test";

import worker, { makeAPNSPayload, type Env } from "./index.ts";

const API_HOST = "api.homesteadcontrol.com";
const CONNECT_HOST = "connect.homesteadcontrol.com";
const SITE_HOST = "homesteadcontrol.com";

const env = {
  HOMESTEAD_PUSH_TOKENS: undefined as never,
  APNS_KEY_ID: "test-key-id",
  APNS_TEAM_ID: "test-team-id",
  APNS_BUNDLE_ID: "com.tyler.Homestead",
  APNS_PRIVATE_KEY: "test-private-key",
  HOMESTEAD_PUSH_ADMIN_TOKEN: "test-admin-token"
} satisfies Env;

function request(host: string, path: string, init?: RequestInit): Request {
  return new Request(`https://${host}${path}`, init);
}

async function json(response: Response): Promise<Record<string, unknown>> {
  const value = await response.json();
  assert.equal(typeof value, "object");
  assert.notEqual(value, null);
  assert.equal(Array.isArray(value), false);
  return value as Record<string, unknown>;
}

test("GET /health still works on the API host", async () => {
  const response = await worker.fetch(request(API_HOST, "/health"), env);
  const body = await json(response);

  assert.equal(response.status, 200);
  assert.equal(body.ok, true);
  assert.equal(body.service, "homestead-api");
});

test("GET / on the connect host returns the connect HTML", async () => {
  const response = await worker.fetch(request(CONNECT_HOST, "/"), env);
  const body = await response.text();

  assert.equal(response.status, 200);
  assert.equal(response.headers.get("content-type"), "text/html; charset=utf-8");
  assert.match(body, /<title>Homestead<\/title>/);
  assert.match(body, /<h1>Homestead<\/h1>/);
  assert.match(body, /A native Home Assistant client for iPhone\./);
  assert.match(body, /Open Homestead on your iPhone to continue setup\./);
});

test("connect HTML includes the Home Assistant redirect_uri metadata", async () => {
  const response = await worker.fetch(request(CONNECT_HOST, "/"), env);
  const body = await response.text();

  assert.match(body, /<link rel="redirect_uri" href="homestead:\/\/auth" \/>/);
});

test("push endpoints still route on the API host", async () => {
  const init: RequestInit = {
    method: "POST",
    body: "not-json",
    headers: {
      "content-type": "application/json"
    }
  };

  const registerResponse = await worker.fetch(
    request(API_HOST, "/mobile-app/register-push-token", init),
    env
  );
  const pushResponse = await worker.fetch(request(API_HOST, "/mobile-app/push", init), env);

  assert.equal(registerResponse.status, 400);
  assert.equal((await json(registerResponse)).error, "invalid_json");
  assert.equal(pushResponse.status, 400);
  assert.equal((await json(pushResponse)).error, "invalid_json");
});

test("push registration stores only delivery identifiers with a 90-day expiration", async () => {
  let storedKey: string | undefined;
  let storedValue: string | undefined;
  let storedExpiration: number | undefined;
  const tokenStore = {
    async put(key: string, value: string, options?: { expirationTtl?: number }) {
      storedKey = key;
      storedValue = value;
      storedExpiration = options?.expirationTtl;
    }
  } as unknown as KVNamespace;
  const registrationEnv = { ...env, HOMESTEAD_PUSH_TOKENS: tokenStore };
  const response = await worker.fetch(
    request(API_HOST, "/mobile-app/register-push-token", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        pushRelayToken: "relay-token-1234567890",
        apnsToken: "apns-token-1234567890",
        environment: "production",
        deviceName: "Unneeded Device Name",
        appVersion: "1.0"
      })
    }),
    registrationEnv
  );

  assert.equal(response.status, 201);
  assert.equal(storedKey, "relay-token-1234567890");
  assert.deepEqual(JSON.parse(storedValue ?? "null"), {
    apnsToken: "apns-token-1234567890",
    environment: "production"
  });
  assert.equal(storedExpiration, 90 * 24 * 60 * 60);
});

test("the registration rate limit returns 429 with a retry window and does not write KV", async () => {
  let writes = 0;
  const observedKeys: string[] = [];
  const registrationEnv = {
    ...env,
    HOMESTEAD_PUSH_TOKENS: { async put() { writes += 1; } } as unknown as KVNamespace,
    PUSH_REGISTRATION_RATE_LIMITER: {
      async limit({ key }: { key: string }) {
        observedKeys.push(key);
        return { success: observedKeys.length === 1 };
      }
    }
  };
  const requestRegistration = () => {
    const incoming = request(API_HOST, "/mobile-app/register-push-token", {
      method: "POST",
      headers: {
        "content-type": "application/json",
        "cf-connecting-ip": "2001:0db8::2",
        "x-forwarded-for": "192.0.2.2"
      },
      body: JSON.stringify({
        pushRelayToken: "relay-token-1234567890",
        apnsToken: "apns-token-1234567890",
        environment: "production"
      })
    });
    return Object.assign(incoming, { cf: { colo: "DFW" } });
  };

  const allowed = await worker.fetch(requestRegistration(), registrationEnv);
  assert.equal(allowed.status, 201);
  const blocked = await worker.fetch(requestRegistration(), registrationEnv);
  assert.equal(blocked.status, 429);
  assert.equal(blocked.headers.get("retry-after"), "60");
  assert.equal((await json(blocked)).error, "rate_limited");
  assert.deepEqual(observedKeys, ["2001:db8::2", "2001:db8::2"]);
  assert.equal(writes, 1);
});

test("registration still works without a binding or trusted ingress metadata", async () => {
  let writes = 0;
  let limitCalls = 0;
  const registrationEnv = {
    ...env,
    HOMESTEAD_PUSH_TOKENS: { async put() { writes += 1; } } as unknown as KVNamespace,
    PUSH_REGISTRATION_RATE_LIMITER: {
      async limit() { limitCalls += 1; return { success: false }; }
    }
  };
  const incoming = (ip: string) => request(API_HOST, "/mobile-app/register-push-token", {
    method: "POST",
    headers: { "content-type": "application/json", "cf-connecting-ip": ip },
    body: JSON.stringify({
      pushRelayToken: "relay-token-1234567890",
      apnsToken: "apns-token-1234567890",
      environment: "sandbox"
    })
  });
  const local = await worker.fetch(incoming("192.0.2.1"), registrationEnv);
  assert.equal(local.status, 201);
  const direct = Object.assign(incoming("192.0.2.1"), { cf: { colo: "DFW" } });
  const notConfigured = await worker.fetch(direct, { ...registrationEnv, PUSH_REGISTRATION_RATE_LIMITER: undefined });
  assert.equal(notConfigured.status, 201);
  const proxy = Object.assign(incoming("2a06:98c0:3600::103"), { cf: { colo: "DFW" } });
  const noVisitorIP = await worker.fetch(proxy, registrationEnv);
  assert.equal(noVisitorIP.status, 201);
  const health = await worker.fetch(request(API_HOST, "/health"), registrationEnv);
  assert.equal(health.status, 200);
  assert.equal(limitCalls, 0);
  assert.equal(writes, 3);
});

test("JSON input accepts the exact byte limit and rejects larger requests", async () => {
  const base = JSON.stringify({ note: "café" });
  const limit = 64 * 1024;
  const body = base.padEnd(base.length + limit - new TextEncoder().encode(base).length);
  const path = "/mobile-app/register-push-token";

  // A schema error confirms the valid JSON was decoded at the size boundary.
  const boundary = await worker.fetch(request(API_HOST, path, { method: "POST", body }), env);
  assert.equal(boundary.status, 400);
  assert.equal((await json(boundary)).error, "invalid_push_relay_token");

  const tooLarge = await worker.fetch(request(API_HOST, path, { method: "POST", body: body + " " }), env);
  assert.equal(tooLarge.status, 413);
  assert.equal((await json(tooLarge)).error, "payload_too_large");
});

test("empty and non-object JSON retain the 400 error contract", async () => {
  for (const body of [undefined, "[]", "null", "42"]) {
    const response = await worker.fetch(
      request(API_HOST, "/mobile-app/register-push-token", { method: "POST", body }),
      env
    );
    assert.equal(response.status, 400);
    assert.equal((await json(response)).error, "invalid_json");
  }
});

test("connect host does not expose admin or push API routes", async () => {
  const init: RequestInit = {
    method: "POST",
    body: "{}",
    headers: {
      "authorization": "Bearer test-admin-token",
      "content-type": "application/json"
    }
  };

  const adminResponse = await worker.fetch(request(CONNECT_HOST, "/admin/test-push", init), env);
  const pushResponse = await worker.fetch(request(CONNECT_HOST, "/mobile-app/push", init), env);

  assert.equal(adminResponse.status, 404);
  assert.equal(await adminResponse.text(), "Not found.");
  assert.equal(pushResponse.status, 404);
  assert.equal(await pushResponse.text(), "Not found.");
});

test("unknown connect paths return a clean 404", async () => {
  const response = await worker.fetch(request(CONNECT_HOST, "/anything-else"), env);

  assert.equal(response.status, 404);
  assert.equal(response.headers.get("content-type"), "text/plain; charset=utf-8");
  assert.equal(await response.text(), "Not found.");
});

test("marketing hosts no longer serve legacy pages or backend endpoints", async () => {
  for (const host of [SITE_HOST, "www.homesteadcontrol.com"]) {
    for (const path of ["/", "/support", "/privacy", "/health", "/og.png"]) {
      const response = await worker.fetch(request(host, path), env);
      assert.equal(response.status, 404);
    }
  }
});


test("mobile push retains originating webhook, URL, actions, and ordinary delivery", () => {
  const data = { url: "/lovelace/home", actions: [{action: "REPLY", title: "Reply"}], action_data: {key: "value"} };
  const payload = makeAPNSPayload({title: "Title", message: "Message", data, webhookID: "origin-webhook"});
  assert.equal(payload.webhook_id, "origin-webhook");
  assert.deepEqual(payload.data, data);
  assert.deepEqual(payload.aps, {alert: {title: "Title", body: "Message"}, sound: "default", category: "HomesteadDynamic"});
  const ordinary = makeAPNSPayload({message: "Message"});
  assert.deepEqual(ordinary, {aps: {alert: {body: "Message"}, sound: "default"}});
});
