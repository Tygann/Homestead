# Homestead API

Cloudflare Worker backend foundation for Homestead push notification relay and Home Assistant connect/auth client metadata.

The Worker project name is `homestead-api`. The repo folder is `api/`; when this is connected to Cloudflare Workers Builds, set the Git root directory to `api` so Cloudflare finds `wrangler.jsonc` and `package.json`.

## Domains

`homestead-api` owns only these custom domains:

- `api.homesteadcontrol.com`: push notification API
- `connect.homesteadcontrol.com`: Home Assistant OAuth client metadata

The public marketing, support, privacy, and legal pages are owned by `homestead-site`
from `Tygann/Portfolio`, using the `portfolio-site` Pages project as their content source.
Do not add `homesteadcontrol.com` or `www.homesteadcontrol.com` to this API Worker.
The retired website handler and sharing image are recoverable from Git history.

## API Routes

`api.homesteadcontrol.com` serves the push/API surface:

- `GET /health`
- `POST /mobile-app/register-push-token`
- `POST /mobile-app/push`
- `POST /admin/test-push`

```text
https://api.homesteadcontrol.com
```

The Home Assistant mobile app `push_url` is:

```text
https://api.homesteadcontrol.com/mobile-app/push
```

## Connect/Auth Route

`connect.homesteadcontrol.com` serves the Home Assistant OAuth/connect client page:

- `GET /`

The connect page includes:

```html
<link rel="redirect_uri" href="homestead://auth" />
```

The app's OAuth/client identifier should remain `connect.homesteadcontrol.com`. Do not move it to the API hostname.

Unknown paths on the connect hostname return a plain 404. API and admin routes are intentionally not exposed from `connect.homesteadcontrol.com`.

## Local Development

Install dependencies:

```sh
npm install
```

Run a type check:

```sh
npm run typecheck
```

Run tests:

```sh
npm test
```

Run Wrangler locally:

```sh
npm run dev
```

Use `.dev.vars` for local secrets only. Do not commit `.dev.vars`, `.env`, APNs `.p8` files, or copied private keys.

## Cloudflare Setup

1. Create a Cloudflare Worker named `homestead-api`.
2. Connect the Worker to the GitHub repo.
3. Set the Worker root/build directory to `api`.
4. Add only `api.homesteadcontrol.com` and `connect.homesteadcontrol.com` as custom domains.
5. Create a KV namespace for push token mappings.
6. Bind that namespace as `HOMESTEAD_PUSH_TOKENS`.
7. Replace the placeholder KV namespace ID in `wrangler.jsonc`.
8. Add these Worker secrets:

```text
APNS_KEY_ID
APNS_TEAM_ID
APNS_BUNDLE_ID
APNS_PRIVATE_KEY
HOMESTEAD_PUSH_ADMIN_TOKEN
```

Set secrets with Wrangler from this folder:

```sh
npx wrangler secret put APNS_KEY_ID
npx wrangler secret put APNS_TEAM_ID
npx wrangler secret put APNS_BUNDLE_ID
npx wrangler secret put APNS_PRIVATE_KEY
npx wrangler secret put HOMESTEAD_PUSH_ADMIN_TOKEN
```

`APNS_PRIVATE_KEY` should be the contents of the Apple `.p8` private key, supplied only as a Worker secret. The `.p8` file itself must never be committed to the repo.

## Push Token Registration

The iOS app will register an app-generated relay token and the current APNs device token:

```http
POST /mobile-app/register-push-token
Content-Type: application/json
```

```json
{
  "pushRelayToken": "random app-generated relay token",
  "apnsToken": "ios apns device token",
  "environment": "sandbox"
}
```

`environment` must be `sandbox` or `production`. Local Xcode builds use APNs sandbox; TestFlight and App Store builds use production APNs.

The Worker stores only the APNs token and APNs environment in `HOMESTEAD_PUSH_TOKENS`, keyed by the pseudonymous relay token. Each successful registration refreshes a 90-day expiration; inactive mappings are deleted automatically.

## Home Assistant Relay

Home Assistant sends notifications to:

```text
POST /mobile-app/push
```

The Worker expects Home Assistant's native-app cloud push payload, including:

```json
{
  "message": "Hello World",
  "title": "Test message sent via mobile_app.notify",
  "push_token": "registered relay token",
  "registration_info": {
    "app_id": "com.tyler.Homestead",
    "app_version": "1.0",
    "webhook_id": "webhook_id_from_registration"
  },
  "data": {
    "key": "value"
  }
}
```

The Worker looks up `push_token`, sends the alert to APNs using the stored APNs token and environment, and returns `201` when APNs accepts the notification.

## Admin Test Push

`POST /admin/test-push` is protected by:

```http
Authorization: Bearer <HOMESTEAD_PUSH_ADMIN_TOKEN>
```

Example body:

```json
{
  "pushRelayToken": "registered relay token",
  "title": "Homestead",
  "message": "Test notification"
}
```

If `HOMESTEAD_PUSH_ADMIN_TOKEN` is not configured, the endpoint rejects all requests.


## Notification interaction payloads

The local relay forwards Home Assistant's official `registration_info.webhook_id` to APNs top-level `webhook_id`, preserving `data` (including `url`, `actions`, and `action_data`). Notifications with actions use the `HomesteadDynamic` content-extension category. Ordinary alerts keep their existing payload shape. This source update requires an authorized Worker deployment before background URL/action acceptance; local implementation does not change the deployed Worker. Never infer a notification's server from the app's active profile.


### Push registration traffic guard

`/mobile-app/register-push-token` uses an approximate 60 requests per minute per
Cloudflare location and visitor address. It uses only Cloudflare-provided
`CF-Connecting-IP` on platform-ingress requests and returns `429` with a
`Retry-After` header when throttled. Home Assistant delivery and admin testing
are unchanged. The guard does not replace authenticated enrollment and allows
registration when the binding or a usable platform-provided visitor identity
is unavailable. The namespace in `wrangler.jsonc` must remain unique to this
limiter within the Cloudflare account.
