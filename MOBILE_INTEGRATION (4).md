# ChatWBee API: Mobile Integration Guide

This guide covers everything the mobile app needs to work with the ChatWBee API: signing in, end-to-end encryption, messaging, groups, calls, push notifications and realtime updates.

> **Interactive reference:** open `https://api.chatwbee.bcqr.lk/docs` for Swagger UI. It lists every request and response field and lets you try requests directly.

---

## Contents

1. [Basics](#1-basics)
2. [Integration checklist](#2-integration-checklist)
3. [Sign-in](#3-sign-in), including [Account approval](#account-approval) and the [App PIN](#app-pin)
4. [Devices, linking and push tokens](#4-devices-linking-and-push-tokens)
5. [End-to-end encryption](#5-end-to-end-encryption), including [Message history and recovery](#59-message-history-and-recovery)
6. [Profile and contacts](#6-profile-and-contacts)
7. [Chats](#7-chats)
8. [Messages](#8-messages)
9. [Attachments](#9-attachments)
10. [Groups](#10-groups)
11. [Calls](#11-calls)
12. [Push notifications](#12-push-notifications)
13. [Realtime with Firestore](#13-realtime-with-firestore)
14. [Limits](#14-limits)
15. [Errors](#15-errors)

---

## 1. Basics

| | |
|---|---|
| Base URL | `https://api.chatwbee.bcqr.lk/api` |
| Format | JSON (`Content-Type: application/json`), except uploads, which use `multipart/form-data` |
| Auth | `Authorization: Bearer <token>` on every request except `POST /auth/verify` |
| User id | The phone number in E.164 format, e.g. `+94771234567`. There is no other user id. |
| Phone numbers in URLs | URL-encode the `+` as `%2B`, e.g. `/users/%2B94771234567` |
| Chat, message, group and call ids | UUID strings |
| Timestamps | ISO 8601 strings |

Every response has a `success` boolean. Failed requests look like this:

```json
{ "success": false, "error": "Human-readable reason" }
```

**Multi-device:** one phone number can be signed in on many devices at once (phone, tablet, and so on). Each device has its own session token, push tokens and encryption keys. The server identifies a device by two values:

- **`deviceId`**: a stable id **your app generates** for each installation.
- **`signalDeviceId`**: a small number (1–127) **the server assigns**. Together with the phone number, it forms the device's Signal protocol address `(userId, signalDeviceId)`.

**Primary and linked devices**, like WhatsApp's "Linked devices": every account has one **primary** device, normally the first phone it signed in on. Any other device that signs in with the same number is **pending**: it gets no chats, messages or calls until the primary links it by scanning a QR code ([§4](#4-devices-linking-and-push-tokens)). It is then **linked**. Each device's role is `device.role`: `primary`, `linked` or `pending`.

**Message history:** a linked device, or a new phone restored with the user's **recovery code**, can read all past messages ([§5.9](#59-message-history-and-recovery)).

---

## 2. Integration checklist

The app must do all of the following:

- [ ] Generate a `deviceId` (e.g. a UUID) on first launch and **store it permanently**. Reuse it on every sign-in on that installation.
- [ ] Sign in with Firebase Phone Auth, then `POST /auth/verify` ([§3](#3-sign-in)).
- [ ] Store the session `token` securely (Keychain / Keystore). It lasts 30 days.
- [ ] Send the FCM token with `PUT /devices/me/fcm-token` after sign-in **and whenever FCM rotates it**.
- [ ] iOS: send the PushKit VoIP token with `PUT /devices/me/voip-token`.
- [ ] Follow `device.pinStatus`: enter the one-time PIN, create the device PIN, and send the PIN with `POST /auth/unlock` **every time the app opens** ([App PIN](#app-pin)).
- [ ] Call `POST /auth/lock` when the app goes to the background.
- [ ] Treat a `403` with `code` `pin_required`, `pin_setup_required` or `one_time_pin_required` anywhere as "show the PIN screen", and a `429` with `code` `pin_temporarily_blocked` as "show the blocked screen with a countdown".
- [ ] If `device.role` is `pending`, show the **link screen** (QR code), with "restore with recovery code" and "start over" as alternatives ([§4](#4-devices-linking-and-push-tokens)). Treat a `403` with `code` `device_link_required` anywhere as "go to the link screen".
- [ ] Once unlocked, if `device.hasKeys` is `false`, generate Signal keys and upload them with `PUT /keys` before doing anything else ([§5](#5-end-to-end-encryption)).
- [ ] Then check `GET /history` and follow it: set up history and show the recovery code on a new primary, restore with the code, rotate the key when asked ([§5.9](#59-message-history-and-recovery)).
- [ ] On the primary: **keep the history keyring through a logout**, so signing in again on the same phone doesn't ask for the recovery code ([Logout](#keep-the-history-keyring-on-the-primary)).
- [ ] On the primary: scan link QR codes and approve them with the history keyring sealed to the new device.
- [ ] Add a **history copy** to every message you send, edit or forward, and handle `409 history_key_mismatch` ([§5.4](#54-send-a-message)).
- [ ] When a message has no `envelope`, decrypt its `history` copy instead ([§5.6](#56-receive-messages)).
- [ ] Decrypt each envelope **once** and save the text (shared with the notification handler), never two messages from the same sender in parallel, and fall back to the `history` copy if decryption fails ([§5.6](#decrypt-each-envelope-only-once)).
- [ ] Check `GET /keys/count` on app start. If `needsRefill` is `true`, upload more one-time prekeys.
- [ ] Rotate the signed prekey periodically (e.g. weekly).
- [ ] Encrypt every message once per recipient device, and handle `409 device_mismatch` ([§5](#5-end-to-end-encryption)).
- [ ] Encrypt attachments locally before uploading them ([§9](#9-attachments)).
- [ ] Handle push notifications by `msg_type` and `action` ([§12](#12-push-notifications)).
  - Android: build the message notification yourself.
  - iOS: decrypt in a Notification Service Extension.
- [ ] Handle incoming calls through CallKit (iOS) and ConnectionService or a full-screen notification (Android) ([§11](#11-calls)).
- [ ] **New:** once unlocked and linked, sign in to Firebase with the token from `GET /auth/firebase-token`, and sign out of Firebase when the app signs out ([§13](#13-realtime-with-firestore)). Without it, no live updates arrive.
- [ ] Listen to Firestore for typing indicators, presence and call signals ([§13](#13-realtime-with-firestore)).
- [ ] Send presence: `PUT /users/me/status` on coming to the foreground, **every 60 seconds** while there, and `false` on leaving ([Presence](#presence)).
- [ ] Statuses: post, list, view and delete 24-hour text and image updates, and remove them from the phone when they expire ([Statuses](#statuses)).
- [ ] Show messages with WhatsApp-style text formatting ([Text formatting](#text-formatting)).
- [ ] Link previews: fetch one while typing, send it inside the encrypted message, and show it from the message ([Link previews](#link-previews)).
- [ ] Missed and unanswered calls: show them as "Missed call" for the person called, and "No answer" for the caller ([Missed calls and unanswered calls](#missed-calls-and-unanswered-calls)).
- [ ] Replying to a status: send a text message to the poster's chat with `statusReply` inside the encrypted payload, and show it as a quote ([Replying to a status](#replying-to-a-status)).
- [ ] App notices: show maintenance and update banners above the chat list, and keep them in step with `appLive/notices` ([App notices](#app-notices-maintenance-and-update-banners)).
- [ ] Sent / delivered / read ticks ([Delivery and read ticks](#delivery-and-read-ticks))
- [ ] Favourite chats and the chat list filters ([Favourites](#favourites))
- [ ] On any `401`, clear the session and send the user back to sign-in.

---

## 3. Sign-in

Registration and sign-in are the same step.

### Step 1: Verify the phone number with Firebase

Use the Firebase Auth SDK with your app's Firebase config. Flutter example:

```dart
final auth = FirebaseAuth.instance;
String? verificationId;

// 1a. User enters a number and taps "Send code"
await auth.verifyPhoneNumber(
  phoneNumber: '+94771234567',
  codeSent: (id, resendToken) => verificationId = id,      // show the code screen
  verificationCompleted: (credential) async {               // Android auto-read
    final cred = await auth.signInWithCredential(credential);
    await signInToChatWBee(cred);
  },
  verificationFailed: (e) => print(e.code),
  codeAutoRetrievalTimeout: (id) => verificationId = id,
);

// 1b. User types the 6-digit code from the SMS
final cred = await auth.signInWithCredential(
  PhoneAuthProvider.credential(verificationId: verificationId!, smsCode: code),
);
await signInToChatWBee(cred);
```

`verificationId` comes from the `codeSent` callback. `smsCode` is what the user types. Firebase test phone numbers (set in the Firebase console) skip the real SMS and use a fixed code.

### Step 1b: When the admin switches to own-SMS codes

Before signing in, call `GET /api/auth/otp-method`. If it returns `"firebase"`, do the Firebase flow above. If it returns `"sms"` (admins switch to it when Firebase is down), skip the Firebase SDK:

1. `POST /api/auth/request-code` `{"phoneNumber": "+94771234567"}`. A 6-digit code is texted. One per 60 s, valid 5 minutes.
2. `POST /api/auth/verify-code` `{"phoneNumber": "...", "code": "123456"}` returns `{"firebaseIdToken": "<proof>"}`.
3. Send that value as `firebaseIdToken` in Step 2. `POST /api/auth/verify` is otherwise identical.

A `409` from either endpoint means the admin switched back to Firebase; re-read `otp-method`.

A `429` from `request-code` means "not yet": either the 60-second wait, or the hourly limit for this number or network (set by admins). Show `error` and count down `retryAfterSeconds`; don't retry before then.

### Step 2: Exchange the Firebase token for a ChatWBee session

```http
POST /api/auth/verify
```

```json
{
  "firebaseIdToken": "<await cred.user!.getIdToken()>",
  "deviceId": "3f2a9c1e-6b7d-4e8f-9a0b-1c2d3e4f5a6b",
  "platform": "android",
  "deviceName": "Pixel 8",
  "name": "Kasun"
}
```

| Field | Required | Notes |
|---|---|---|
| `firebaseIdToken` | yes | Fresh token from `getIdToken()`. It expires after about 1 hour. |
| `deviceId` | yes | 8–128 characters: letters, digits, `.` `_` `:` `-`. Must stay the same on each installation. |
| `platform` | no | `android`, `ios` or `web` |
| `deviceName` | no | Shown in the user's device list. Max 100 characters. |
| `name` | no | Display name. Only used if the user has no name yet. |
| `intent` | recommended | `"login"` from the Log in screen, `"signup"` from the Sign up screen. With `"login"`, a number that has no account is **not** registered: you get `404` with `code: "account_not_found"` and nothing is saved, so it never appears in the admin portal's sign-up requests. Leave it out and an unknown number is registered as a new sign-up (the old behaviour). |

The phone number is read from the Firebase token. The app never sends it.

**Response:**

```json
{
  "success": true,
  "token": "<session token>",
  "expiresAt": "2026-12-17T10:00:00Z",
  "isNewUser": true,
  "user": { "userId": "+94771234567", "name": "Kasun", "about": null, "profileImageUrl": null, ... },
  "accountStatus": "approved",
  "device": { "deviceId": "3f2a…", "signalDeviceId": 1, "platform": "android", "hasKeys": false, "role": "primary", "pinStatus": "one_time_pin_required" }
}
```

- Save `token` and `device.signalDeviceId`.
- If `isNewUser` is `true`, show the profile setup screen (name, photo).
- Then decide the first screen in this order:

| Check | Screen |
|---|---|
| `accountStatus` isn't `approved` | Waiting / rejected screen ([Account approval](#account-approval)) |
| `device.role` is `pending` | Link screen ([§4](#linking-a-new-device)) |
| `device.pinStatus` isn't `unlocked` | The matching PIN screen ([App PIN](#app-pin)) |
| `device.hasKeys` is `false` | Upload Signal keys ([§5.1](#51-upload-keys-right-after-first-sign-in)), then continue |
| `GET /history` says so | Set up history, restore, or rotate ([§5.9](#what-to-do-after-unlock)) |
| Otherwise | The chat list |

`device.role` is `primary` for the first device on an account (and whenever the account has no primary or linked device), and `pending` for every other new device.

**Errors:**

| Status | Meaning |
|---|---|
| `401` | The Firebase token was rejected or has expired. Request a new code. |
| `404` | `code: "account_not_found"`: sent with `intent: "login"` for a number that never signed up. Show "No account found, please sign up" and offer the Sign up screen. |
| `409` | Too many devices are signed in to this number (max 127). |

**`user.location`.** `GET /users/me` and the sign-in response include `user.location` once an admin has approved the account into a location: `{ "id": 1, "name": "Colombo", "displayName": "Colombo Club", "logoUrl": "https://…" }` (`null` before approval). Show `displayName` and `logoUrl` as the community's branding. Texts to the user (sign-in codes, one-time PINs) say the display name and are sent through that location's own SMS gateway.

### Account approval

New numbers must be approved by an administrator before they can use ChatWBee. Sign-in still succeeds and returns a token, so the app can show the right screen:

| `accountStatus` | Show |
|---|---|
| `pending` | "Your request is waiting for approval" |
| `approved` | The app as normal |
| `rejected` | "Your sign-up request was rejected", plus `statusReason` if set |
| `suspended` | "Your account has been suspended", plus `statusReason` if set |

While the account isn't `approved`, only these routes work: `GET /api/users/me`, `POST /api/auth/logout` and `/api/devices/*`. Everything else returns `403`:

```json
{ "success": false, "error": "Your account is waiting for approval", "code": "account_pending", "accountStatus": "pending", "reason": null }
```

`code` is `account_pending`, `account_rejected` or `account_suspended`. Treat this `403` anywhere in the app as "go to the waiting screen" (an approved user can be suspended later).

On the waiting screen:

1. Still register the FCM token (`PUT /api/devices/me/fcm-token`) so the device hears about the decision.
2. When the silent push `account_status_changed` arrives (its `accountStatus` field has the new status), or when the app comes to the foreground, call `GET /api/users/me` and read `user.accountStatus`.
3. Once it's `approved`, a one-time PIN is texted to the user. Go to the one-time PIN screen ([App PIN](#app-pin)). After the device has created its PIN, upload E2EE keys ([§5.1](#51-upload-keys-right-after-first-sign-in)) and continue as normal. (Key upload is blocked until then.)

Users who aren't approved are invisible to everyone else: contact matching, `GET /api/users/:userId`, starting chats, adding to groups and inviting to calls all treat them as not registered.

### App PIN

Every device has its own **4-digit PIN**, and the app must send it **every time it opens**. The server enforces this: until the device is unlocked, chats, messages, groups, contacts, keys and calls don't work.

```
approved ──► one-time PIN (texted) ──► create own PIN ──► unlocked
                                                            │  ▲
                                   app goes to background   ▼  │  app opens: enter PIN
                                                           locked
```

#### Which screen to show: `pinStatus`

`device.pinStatus` is in the `POST /auth/verify` response and in `GET /users/me`.

| `pinStatus` | Show |
|---|---|
| `one_time_pin_required` | "Enter the PIN we texted you" (one-time PIN screen) |
| `create_pin` | "Create your PIN" (enter it twice in the app, then send it once) |
| `locked` | "Enter your PIN" (unlock screen) |
| `unlocked` | The app as normal |
| `not_required` | The app as normal (an admin has turned the PIN off) |

The same steps also come back as a `403` from any data route, so the app can react anywhere:

```json
{ "success": false, "error": "Enter your PIN", "code": "pin_required", "pinStatus": "locked" }
```

| `code` | Go to |
|---|---|
| `one_time_pin_required` | One-time PIN screen |
| `pin_setup_required` | Create PIN screen |
| `pin_required` | Unlock screen |
| `pin_temporarily_blocked` | "Temporarily blocked" screen (this one is a `429`, see [below](#too-many-wrong-pins-temporarily-blocked)) |

#### Step 1: Enter the one-time PIN

When an admin approves the account, **each signed-in device** gets a 4-digit one-time PIN by SMS to the account's number. It works once, for as long as the admin has set (1 day by default). An admin can send a new one at any time, e.g. for a new phone.

```http
POST /api/auth/pin/one-time
```

```json
{ "pin": "5093", "deviceId": "3f2a9c1e-6b7d-4e8f-9a0b-1c2d3e4f5a6b" }
```

`deviceId` must be this device's id (the one it signed in with).

```json
{ "success": true, "pinStatus": "create_pin", "setupExpiresInSeconds": 900 }
```

A wrong one-time PIN **is** an error, so show it to the user:

| Status | `code` | Meaning |
|---|---|---|
| `401` | `one_time_pin_incorrect` | Wrong PIN. `attemptsLeft` says how many tries are left (5 per one-time PIN). |
| `410` | `one_time_pin_expired` | Expired, already used or out of tries. Show "Ask an admin to send a new PIN". |
| `409` | `pin_already_set` | This device already has a PIN. Go to the unlock screen. |
| `400` | `device_mismatch` | `deviceId` isn't this device's |

#### Step 2: Create the device PIN

Straight after step 1 (**within 15 minutes**), the user chooses their own PIN. Ask for it twice in the app, then send it once:

```http
POST /api/auth/pin
```

```json
{ "pin": "4821", "deviceId": "3f2a9c1e-6b7d-4e8f-9a0b-1c2d3e4f5a6b" }
```

The PIN must be exactly 4 digits, not all the same digit (`1111`) and not a run (`1234`, `4321`). On success the device is unlocked and the response is the same as an unlock (below), so the app can go straight to the chat list.

| Status | `code` | Meaning |
|---|---|---|
| `400` | `pin_invalid` | Not 4 digits |
| `400` | `pin_too_simple` | All one digit, or a run like 1234 |
| `403` | `one_time_pin_required` | More than 15 minutes since step 1. The user needs a new one-time PIN. |
| `409` | `pin_already_set` | This device already has a PIN |

#### Step 3: Unlock on every app open

Every time the app starts or comes back to the foreground, show the PIN screen and send:

```http
POST /api/auth/unlock
```

```json
{ "pin": "4821", "deviceId": "3f2a9c1e-6b7d-4e8f-9a0b-1c2d3e4f5a6b", "appVersion": "1.4.0", "platform": "android" }
```

`appVersion` and `platform` are optional. The server logs them.

```json
{
  "success": true,
  "pinStatus": "unlocked",
  "user":   { "userId": "+94771234567", "name": "Kasun", ... },
  "device": { "deviceId": "3f2a…", "signalDeviceId": 1 },
  "chats":  [ /* as in GET /chats */ ],
  "groups": [ /* as in GET /groups */ ]
}
```

> **A wrong PIN is not an error.** The server answers exactly the same way, `200` and `success: true`, but with `chats` and `groups` empty. Until the next unlock, every data route also answers success with empty data (no chats, messages, contacts, groups or call history), and anything sent (messages, uploads, group changes) is silently dropped. **Don't show "wrong PIN"**: just show the empty app. Only admins can see in the portal whether a PIN was right.

What the app must do in empty mode:

- **Hide everything stored on the phone** (cached chats, decrypted messages, media, contacts). Show only what the server returned.
- **Don't show message notifications** with names or text, and don't decrypt pushes into notifications.
- Starting a call returns `503`, the same as when calling is unavailable. Show "Calling isn't available right now".
- To leave empty mode, the user enters the PIN again (lock, then unlock).

#### Too many wrong PINs: temporarily blocked

After too many wrong PINs in a row (5 by default), the device is **paused** for a while (15 minutes by default). Admins set both numbers. Unlike an ordinary wrong PIN, this is **not** hidden: the server tells the app.

The 5th wrong PIN itself gets this answer. While the pause lasts, `POST /auth/unlock` and every data route answer `429`:

```http
HTTP/1.1 429 Too Many Requests
Retry-After: 900
```

```json
{
  "success": false,
  "error": "Too many wrong PINs. Try again in 15 minutes.",
  "code": "pin_temporarily_blocked",
  "pinStatus": "temporarily_blocked",
  "blockedUntil": "2026-12-17T10:15:00Z",
  "retryAfterSeconds": 900
}
```

- Show a "Temporarily blocked" screen with a countdown to `blockedUntil` (or `retryAfterSeconds`). Don't show the PIN keypad until it ends.
- **The PIN isn't checked during the pause.** Even the right PIN doesn't unlock, and entering PINs doesn't extend the pause.
- Treat a `429` with this `code` from **any** route as "show the blocked screen", the same as the `403` PIN codes above.
- When the pause ends the device is `locked`: show the normal unlock screen and send the PIN to `POST /auth/unlock`. The wrong-PIN counter starts again from 0.
- `temporarily_blocked` only appears in this error. `device.pinStatus` in `GET /users/me` still reports `locked`.
- Ringing calls can still be answered, declined and ended during the pause, as when locked.
- If the user has forgotten their PIN, they can wait or ask an admin to send a new one-time PIN.

#### Step 4: Lock when the app goes to the background

```http
POST /api/auth/lock
→ { "success": true, "pinStatus": "locked" }
```

Call it when the app goes to the background or is closed. The server also locks a device that has made no requests for a while (30 minutes by default), so expect a `403 pin_required` after a long pause and show the unlock screen.

**While locked, calls still work:** an incoming call can be answered, declined and ended (`/calls/{callId}`, `/ringing`, `/join`, `/decline`, `/end`) without the PIN, so CallKit and ConnectionService keep working. Everything else needs the PIN.

#### When a new one-time PIN is needed

The PIN belongs to the **device**, not the account. The user needs a new one-time PIN from an admin when:

- they sign in on a new phone, or reinstall the app (a new `deviceId`), **and can't link it from their primary**, or
- an admin resets the device's PIN (e.g. the user forgot it).

**Signing in again after a logout also replaces the one-time PIN.** When a device that signed out signs in again with the same `deviceId` and phone number (after the SMS code), the server reuses its record instead of creating a new device, and its `pinStatus` is `create_pin` for 15 minutes. If the account has no other primary or linked device, the device is primary again; otherwise it must be linked ([§4](#linking-a-new-device)). Its E2EE keys were wiped at logout, so upload new ones with `PUT /keys`.

**Linking replaces the one-time PIN.** When the primary links a new device ([§4](#linking-a-new-device)), that device's `pinStatus` becomes `create_pin` straight away (for 15 minutes), so the user just creates their PIN. A one-time PIN from an admin is only needed when the device can't be linked, i.e. to restore with the recovery code or start over.

Signing in again on the same `deviceId` **without having logged out** (e.g. after the session expired) keeps the PIN and the device's role, but locks the device.

### Session lifetime

- The token lasts **30 days**. Sign in again when it expires.
- It stops working **immediately** when:
  - the user logs out,
  - the device is removed from another device, or
  - someone signs in again on the same `deviceId`.
- Any `401` means: clear local session data and show sign-in. Keep the [saved history keyring](#keep-the-history-keyring-on-the-primary).

### Logout

```http
POST /api/auth/logout
```

This deletes the device's session, push tokens, encryption keys, undelivered messages, **its PIN** and its link. Clear local Signal state too. Stop the presence timer, cancel the Firestore listeners and call `FirebaseAuth.instance.signOut()` ([§13](#13-realtime-with-firestore)).

When this phone signs in again, it's the primary if the account has no other primary or linked device. Otherwise it's pending and must be linked.

#### Keep the history keyring on the primary

So the user doesn't have to type the recovery code after signing in again on the same phone, the **primary** keeps these in secure storage (Keychain / Keystore) through a logout, filed under the `userId`:

- the history keyring,
- the backup **public** key,
- `backup.updatedAt` from `GET /history`. Read it just before `POST /auth/logout`.

At the next sign-in they're used as described in [Signing in again with a saved keyring](#signing-in-again-with-a-saved-keyring). A linked device erases its keyring at logout: it gets it again when it's linked.

| What happens | Saved keyring |
|---|---|
| The user logs out on the primary | Keep |
| A `401` (e.g. the session expired) | Keep |
| "Log out and erase this phone" | Erase |
| `device_signed_out` or `account_deleted` push | Erase |

Offer **"Log out and erase this phone"** next to the normal logout, for a phone that's being sold or handed to someone else: the saved keyring can open the user's old messages.

**If linked devices are still signed in** when the primary logs out, the phone comes back as pending, with no primary to link it, so the user needs the recovery code despite the saved keyring. Before logging out, warn the user and offer to sign out the linked devices too (`DELETE /devices/{deviceId}` for each, then read `backup.updatedAt` and log out). They can be linked again afterwards.

---

## 4. Devices, linking and push tokens

| Method | Endpoint | Body | Purpose |
|---|---|---|---|
| `GET` | `/devices` | | The user's devices, primary first. `isCurrent` marks this one; `role` is `primary`, `linked` or `pending`. A device that logged out stays in the list with `signedOut: true` and `signedOutAt` (it has no session, keys or push token). |
| `DELETE` | `/devices/{deviceId}` | | Sign out a device. The record is kept and shown as logged out. A second `DELETE` on a logged-out device removes it from the list. **Only the primary** can sign out other devices; any device can sign out itself. |
| `POST` | `/devices/link` | `{"publicKey": "<base64>"}` | Pending device: ask to be linked. Returns the QR code. |
| `GET` | `/devices/link/{linkId}` | | The link request: the primary reviews it, the new device polls it |
| `POST` | `/devices/link/{linkId}/approve` | `{"publicKey": "...", "keyring": {...}}` | **Primary only:** link the device |
| `POST` | `/devices/link/{linkId}/reject` | | **Primary only:** decline |
| `PUT` | `/devices/me/fcm-token` | `{"fcmToken": "..."}` | Set this device's FCM token |
| `DELETE` | `/devices/me/fcm-token` | | Stop pushes to this device |
| `PUT` | `/devices/me/voip-token` | `{"voipToken": "..."}` | **iOS only:** PushKit VoIP token for CallKit |
| `DELETE` | `/devices/me/voip-token` | | |

Call `PUT /devices/me/fcm-token` after every sign-in (pending devices too, so they hear when they're linked) and from FCM's `onTokenRefresh`.

### Linking a new device

A **pending** device can't do anything yet: every data route answers `403`:

```json
{ "success": false, "error": "Link this device from your primary phone, or restore it with your recovery code", "code": "device_link_required", "deviceRole": "pending" }
```

It doesn't receive messages, calls or chat pushes, and other people's apps don't encrypt for it. To link it:

**On the new device**

1. Generate an X25519 key pair: the **link key**. Keep the private key in secure storage (Keychain / Keystore) **permanently**: the primary seals the history keyring to it now and again whenever the history key changes.
2. Send the public key. This works before the device has a PIN:
   ```http
   POST /api/devices/link
   { "publicKey": "<base64, 32 bytes>" }
   → { "linkId": "0f4c…", "qrCode": "chatwbee://link?v=1&id=0f4c…&key=<base64url>", "expiresAt": "…", "expiresInSeconds": 600 }
   ```
3. Show `qrCode` as a QR code, with the text "Open ChatWBee on your primary phone → Linked devices → Link a device". The code expires after 10 minutes; make a new request after that.
4. Wait for the silent push `device_link_approved` (or `device_link_rejected`), or poll `GET /devices/link/{linkId}` every few seconds.

**On the primary**

5. Scan the QR code. Read `id` and `key` (base64url, no padding) from it.
6. `GET /devices/link/{id}`. Show the device's name and platform and ask "Link this device?". **Check that `publicKey` decodes to exactly the same 32 bytes as `key` from the QR code.** If it doesn't, stop: never seal anything to a key that didn't come from the QR code.
7. Approve, with the history keyring sealed to the QR code's key ([§5.9](#sealed-boxes)), context `ChatWBee keyring v1|<userId>|<device.signalDeviceId>`:
   ```http
   POST /api/devices/link/{linkId}/approve
   { "publicKey": "<the QR key, standard base64>",
     "keyring": { "keyringVersion": 3, "box": "<base64 sealed box>" } }
   ```
   `keyring` is required once history is set up, and `keyringVersion` must be the current history key version. Before history is set up, leave `keyring` out.
8. Save `{signalDeviceId, publicKey}` of the linked device in a local list on the primary. When the history key changes, the primary seals the new keyring only to devices in this list ([§5.9](#rotating-the-history-key)).

**Back on the new device**

9. `GET /devices/link/{linkId}` now has `"status": "approved"` and `keyring`. Open `keyring.box` with the link private key and the same context, and store the keyring securely.
10. The device is now `linked`, and its `pinStatus` is `create_pin`: go straight to "Create your PIN" (no one-time PIN needed). The user has 15 minutes.
11. After the PIN: upload Signal keys if `hasKeys` is `false`, then load chats. Old messages come with a `history` copy ([§5.6](#56-receive-messages)).

| `GET /devices/link/{linkId}` `status` | Meaning |
|---|---|
| `pending` | Waiting for the primary |
| `approved` | Linked. `keyring` is set (or `null` if the account has no history yet). |
| `rejected` | The primary declined. Show "Linking was declined" and offer a new QR code. |
| `expired` | Not decided within 10 minutes. Show a new QR code. |

Approve errors: `409` if the QR key doesn't match, the request was already decided or the device is the primary; `410` if the QR code expired.

### Browsers that sign in by QR code alone

ChatWBee Web asks for no phone number: it shows the code before anyone has signed in on it. **The app needs no change.** The primary scans it and does steps 5-8 exactly as above; the first `GET /devices/link/{id}` attaches the browser to the account.

- Only a **primary** that has entered its PIN can attach a code. Otherwise the `GET` answers `404`.
- Ask for confirmation clearly, with the device name and platform. Anyone who gets the user to scan their code and tap "Link" can read their chats, so the screen should say to link only a browser the user is looking at.

### When the device can't be linked

The link screen also offers:

- **"Restore with recovery code"**, for when the primary is lost or broken. The device needs the PIN first, so this path starts with the one-time PIN from an admin ([App PIN](#app-pin)), then the recovery code ([§5.9](#restoring-on-a-new-phone)). The device becomes the primary and every other device is signed out.
- **"Start over"**, for when there's no recovery code either. Same PIN steps, then `POST /history/reset` ([§5.9](#starting-over-without-a-code)). Old messages can't be read on any device after this.

### Which device is the primary

- The first device on a new account is the primary.
- A device that signs in when the account has **no** primary or linked device becomes the primary.
- Restoring with the recovery code, or starting over, makes that device the primary.
- If the primary is removed and the account has **no history backup**, the oldest linked device becomes the primary automatically (it gets the silent push `device_promoted_primary`). If there is a backup, no device is promoted: one of them must restore with the recovery code.

---

## 5. End-to-end encryption

Messages are end-to-end encrypted with the **Signal protocol**. Use **libsignal**, or a Signal protocol library for your platform. The server only stores public keys and ciphertext. It can never read message text, captions or attachment contents.

### 5.1 Upload keys (right after first sign-in)

Generate keys with libsignal and upload them. All keys and signatures are **standard base64**.

```http
PUT /api/keys
```

```json
{
  "registrationId": 1234,
  "identityKey": "<base64>",
  "signedPreKey":          { "keyId": 1, "publicKey": "<base64>", "signature": "<base64>" },
  "kyberLastResortPreKey": { "keyId": 1, "publicKey": "<base64>", "signature": "<base64>" },
  "preKeys":      [ { "keyId": 1, "publicKey": "<base64>" } ],
  "kyberPreKeys": [ { "keyId": 2, "publicKey": "<base64>", "signature": "<base64>" } ]
}
```

- **The first upload must include** `registrationId` (1–16380), `identityKey` and `signedPreKey`.
- **Batches:** send up to 200 `preKeys` and 200 `kyberPreKeys` per upload. A batch of 100 of each is a good size. A device can store 500 one-time prekeys in total.
- **Later calls:** use the same endpoint and send only what changed:
  - **Top up:** send only `preKeys` and/or `kyberPreKeys`.
  - **Rotate the signed prekey:** send only `signedPreKey`.
- **New identity key:** uploading one (after a reinstall or reset) wipes this device's old prekeys and undelivered messages.

The response is the same as `GET /keys/count`.

### 5.2 Keep prekeys topped up

```http
GET /api/keys/count
→ { "preKeys": 37, "kyberPreKeys": 37, "needsRefill": false, "signedPreKeyId": 1, ... }
```

`needsRefill` is `true` when either count drops below 20. Then upload a new batch.

### 5.3 Get other users' keys

| Endpoint | Purpose |
|---|---|
| `GET /keys/{userId}` | Prekey bundles for **every device** of a user (uses up one one-time prekey per device). Add `?signalDeviceId=N` for a single device. |
| `GET /keys/{userId}/identity` | Identity keys only, for safety-number screens. Uses up nothing. |
| `GET /chats/{chatId}/devices` | **The exact list of devices** a message to this chat must be encrypted for |

A bundle looks like this:

```json
{
  "signalDeviceId": 1,
  "registrationId": 4321,
  "identityKey": "<base64>",
  "signedPreKey": { "keyId": 1, "publicKey": "<base64>", "signature": "<base64>" },
  "preKey":       { "keyId": 17, "publicKey": "<base64>" },
  "kyberPreKey":  { "keyId": 9, "publicKey": "<base64>", "signature": "<base64>", "isLastResort": false }
}
```

`preKey` can be `null` when the device has run out of them. libsignal handles this case. Process the bundle with libsignal's `processPreKeyBundle` to start a session.

Your own other devices are included when you ask for your own number. The device you're using is never included.

### 5.4 Send a message

1. Build the message payload in your own format. Put **all** content inside it, for example:
   ```json
   { "text": "Hi!", "replyPreview": "...", "attachment": { "key": "...", "digest": "...", "fileName": "...", "mime": "..." } }
   ```
2. Get the device list with `GET /chats/{chatId}/devices`. Cache it, and refresh it when a 409 or a device push arrives. It also returns `historyKeys`: each member's current history key.
3. Encrypt the payload **once for each device** in the list. The list includes the other participants' devices and **your own other devices**, so they stay in sync.
4. Build the **history copy** ([§5.9](#the-history-copy-of-a-message)): encrypt the same payload once with a random message key, and seal that key to **every** entry in `historyKeys`, your own included. Verify each history key's signature first.
5. Send:

```http
POST /api/chats/{chatId}/messages
```

```json
{
  "messageId": "b0c1d2e3-…",
  "type": "text",
  "replyToMessageId": null,
  "mentions": [],
  "attachmentIds": [],
  "envelopes": [
    { "userId": "+94770000002", "signalDeviceId": 1, "registrationId": 4321, "type": "prekey",  "content": "<base64>" },
    { "userId": "+94770000002", "signalDeviceId": 2, "registrationId": 8765, "type": "whisper", "content": "<base64>" },
    { "userId": "+94770000001", "signalDeviceId": 2, "registrationId": 1111, "type": "whisper", "content": "<base64>" }
  ],
  "history": {
    "ciphertext": "<base64>",
    "keys": [
      { "userId": "+94770000001", "keyVersion": 2, "wrappedKey": "<base64>" },
      { "userId": "+94770000002", "keyVersion": 5, "wrappedKey": "<base64>" }
    ]
  }
}
```

| Field | Notes |
|---|---|
| `messageId` | **Recommended.** A UUID you generate. Retrying with the same id never creates a duplicate (the response has `duplicate: true`). |
| `type` | `text` (default), `image`, `video`, `audio`, `voice`, `file`, `sticker`, `location` or `contact`. Used for notification previews. |
| `replyToMessageId` | Must be a message in this chat |
| `mentions` | Phone numbers of members to notify with a "mentioned you" push |
| `attachmentIds` | From the upload endpoints ([§9](#9-attachments)). Max 10. |
| `envelopes[].type` | `prekey` (PreKeySignalMessage, the first message of a session), `whisper` (SignalMessage), `sender_key`, or `plaintext` (decryption-error retry) |
| `envelopes[].registrationId` | Optional but recommended. Lets the server detect devices that were reset. |
| `envelopes[].content` | Base64 ciphertext, max 256 KB |
| `history` | The history copy. **Always send it** when `historyKeys` isn't empty. The server requires it (`409 history_key_mismatch`) from the primary that set history up and from devices linked with a keyring; only older app versions may leave it out. It must cover exactly the members in `historyKeys`, at their current `keyVersion`. Members without a history key (older app versions) aren't included. |

**Response:**

```json
{ "success": true, "messageId": "b0c1…", "id": 1042, "timestamp": "…", "duplicate": false }
```

`id` is the message's numeric position in the chat, used for paging.

### 5.5 Handle `409 device_mismatch`

When your envelopes don't match the chat's current devices, **nothing is stored** and you get:

```json
{
  "success": false,
  "error": "device_mismatch",
  "missingDevices": [ { "userId": "+94770000002", "signalDeviceId": 3 } ],
  "extraDevices":   [ { "userId": "+94770000002", "signalDeviceId": 2 } ],
  "staleDevices":   [ { "userId": "+94770000003", "signalDeviceId": 1, "registrationId": 99 } ]
}
```

| List | Meaning | What to do |
|---|---|---|
| `missingDevices` | New devices | Fetch their bundle with `GET /keys/{userId}?signalDeviceId=N`, start a session and add an envelope |
| `extraDevices` | Devices that no longer exist | Remove them from your list and drop their envelopes |
| `staleDevices` | The device was reset | Delete your session with it, fetch a new bundle and re-encrypt |

Then **retry with the same `messageId`**. The same rules apply to editing and forwarding.

`"error": "recipients_not_ready"` (also 409) means no other participant has a device with keys yet. Ask the user to try again later.

`"error": "history_key_mismatch"` (also 409) means the history copy doesn't match the members' current history keys:

```json
{
  "success": false,
  "error": "history_key_mismatch",
  "missingKeys": [ { "userId": "+94770000002", "keyVersion": 6 } ],
  "staleKeys":   [ { "userId": "+94770000003", "keyVersion": 2 } ],
  "extraKeys":   [ { "userId": "+94770000004" } ]
}
```

| List | Meaning | What to do |
|---|---|---|
| `missingKeys` | These members have a history key you didn't seal for (a new member, or someone who just set history up) | Refresh `GET /chats/{chatId}/devices` and seal for them |
| `staleKeys` | Their key changed. `keyVersion` is the current one. | Refresh, and re-seal with the new key |
| `extraKeys` | They have no history key any more (e.g. they lost their primary) | Drop them |

Check envelopes first, then the history copy: when both are wrong you get `device_mismatch` first. After fixing, retry with the same `messageId`.

### 5.6 Receive messages

Every message the server returns has an `envelope` field. It holds the ciphertext for **this device**:

```json
"envelope": { "type": "whisper", "content": "<base64>" }
```

- Decrypt it with libsignal, using the sender address `(senderId, senderSignalDeviceId)`.
- For `prekey` envelopes use PreKeySignalMessage decryption, and for `whisper` use SignalMessage.
- `envelope` is `null` when:
  - **this device sent the message.** Use your local copy, or the history copy if you don't have one (e.g. after a reinstall).
  - **the message was sent before this device was linked or restored.** Use the history copy.
  - **it's a system message.** Use `text` instead.
  - **it's a deleted message.** `text` holds the "deleted" placeholder.

When there's no envelope, the message has a **history copy** for you, if the sender's app supports history and you had a history key when it was sent:

```json
"history": { "keyVersion": 2, "wrappedKey": "<base64>", "ciphertext": "<base64>" }
```

Open `wrappedKey` with the private key for `keyVersion` from your keyring, then decrypt `ciphertext` ([§5.9](#reading-a-history-copy)). It holds the same payload the envelopes did. If both are `null`, the message can't be read on this device: show "🔒 This message can't be shown on this device".

To save data, `history` is only sent when there's no envelope. Add `?includeHistory=true` to `GET …/messages` or `GET …/messages/{messageId}` to get it anyway, e.g. when decrypting an envelope fails because a Signal session broke.

#### Decrypt each envelope only once

A Signal envelope can be decrypted **once**. Each decryption moves the session forward and discards the key it used, so a second attempt on the same envelope fails (libsignal reports a duplicate message). If the app then shows "🔒 This message can't be shown on this device", some messages from a sender display and others don't, even though the server delivered them all correctly.

- **Decrypt once and save the text locally.** Before decrypting, look the `messageId` up in your local database and use the saved text if it's there. The notification handler and the app must share that database and the Signal store (on iOS, through an App Group), because both receive the same envelope: one in the push, the other from `GET …/messages`.
- **Never decrypt two messages from the same sender device in parallel.** Both would read and write the same session and can corrupt it. Run decryption through one queue per `(senderId, senderSignalDeviceId)`. On iOS that lock must also work across the app and the Notification Service Extension.
- **If decryption fails, use the history copy.** Fetch the message again with `GET /chats/{chatId}/messages/{messageId}?includeHistory=true` and decrypt `history` instead. Show the "can't be shown" text only when that fails too, or `history` is `null`.

An edited message is the exception: it keeps its `messageId` but carries new envelopes, so decrypt those and replace the saved text (`message_edited`, [§12](#12-push-notifications)).

### 5.7 When devices change

You'll get silent pushes ([§12](#12-push-notifications)). React to them like this:

- **`device_linked` / `device_removed`:** one of **your own** devices was linked or removed. Refresh your device lists. A pending device doesn't trigger `device_linked` until the primary links it.
- **`device_identity_changed`:** one of your own devices was reset.
- **`history_rotation_needed`** (primary only): a device that could read history was removed. Create a new history key now ([§5.9](#rotating-the-history-key)).
- **`history_key_changed`** (linked devices): the primary created a new history key. Fetch your new keyring with `GET /history/keyring`.
- **Group membership events:** refresh `GET /chats/{chatId}/devices`. If you use sender keys, rotate your sender key when someone leaves or is removed.
- **A contact's identity key changes** (seen as `staleDevices` or in `GET /keys/{userId}/identity`): warn the user that the safety number changed.

### 5.8 What the server can see

Content is encrypted, but the server can still see this metadata:

- who talks to whom, and when
- message type
- attachment size and voice-note length
- reactions, mentions and read receipts
- group names and photos
- profile names, photos and "about" text

Profile photos and group photos are **not** encrypted.

The server also stores each user's history **public** keys, and sealed boxes it can't open (the history copies, linked devices' keyrings and the recovery backup). It never sees a private key, the recovery code or any message content.

### 5.9 Message history and recovery

So a linked device or a new phone can read old messages, every message is stored a second time as a **history copy** that the recipient's *account* can open, not just one device. All of it is end-to-end encrypted: the server only ever stores sealed boxes.

| Piece | What it is | Where it lives |
|---|---|---|
| **History key** | An X25519 key pair per user, with a version number (1, 2, 3…). A new version is made when a device is removed and after a restore. | Public key: on the server, signed by the primary. Private keys: on the user's devices. |
| **Keyring** | All of a user's history private keys, every version (old ones stay so old messages remain readable) | Secure storage on each of the user's devices |
| **History copy** | The message payload encrypted once with a random message key, plus that key sealed to each member's history key | Server, next to the message |
| **Recovery code** | 30 characters, e.g. `K7QF9-M2XHV-4TPJ8-C3WDR-N6YB0-A5ZE1`. Created on the primary; the user writes it down. | **Only with the user.** Never stored on the device or sent to the server. |
| **Backup** | The keyring, sealed to a key derived from the recovery code | Server |

#### What to do after unlock

Call `GET /history` after unlocking (and after linking or restoring):

```json
{
  "success": true, "setUp": true, "currentKeyVersion": 3,
  "rotationNeeded": false, "rotationReason": null, "hasPrimary": true,
  "backup": { "exists": true, "updatedAt": "…" },
  "keys": [ { "keyVersion": 1, "publicKey": "…", "signature": "…", "signerSignalDeviceId": 1, "createdAt": "…", "retiredAt": "…", "retiredReason": "rotated" }, … ],
  "device": { "role": "primary", "keyringVersion": null, "keyringUpdatedAt": null, "keyringUpToDate": true }
}
```

| This device | Situation | Do |
|---|---|---|
| Primary | `setUp: false`, `backup.exists: false` | [Set up history](#setting-up-history) and show the recovery code |
| Primary | `setUp: false`, `backup.exists: true`, and you have a [saved keyring](#signing-in-again-with-a-saved-keyring) that's still current | Create a new key version, **without asking for the recovery code** |
| Primary | `setUp: false`, `backup.exists: true`, and you have no keyring, or the saved one is out of date | Ask for the recovery code, [open the backup](#restoring-on-a-new-phone), then create a new key version |
| Primary | `setUp: false` right after `POST /history/restore` or `/reset` | Create a new key version (with your keyring from the backup, or an empty one after a reset) |
| Primary | `rotationNeeded: true` | [Rotate](#rotating-the-history-key) silently |
| Linked | `device.keyringUpToDate: false` | Show "Link this device again to see new messages' history" (new messages still arrive with envelopes) |
| Pending | (any) | The link screen ([§4](#linking-a-new-device)) |

The next `keyVersion` is always the highest `keyVersion` in `keys` + 1 (1 if `keys` is empty).

#### Setting up history

On the primary, once Signal keys are uploaded:

1. Make a recovery code: 30 random characters from `0123456789ABCDEFGHJKMNPQRSTVWXYZ`, shown as 6 groups of 5. Use a cryptographically secure random generator.
2. Show it with "Write down your recovery code. You'll need it to read your messages on a new phone if you lose this one." Ask the user to type it back (or a few groups of it) to confirm.
3. Derive the backup key pair and `authKey` from it ([below](#deriving-keys-from-the-recovery-code)). Keep the backup **public** key in local storage (it's not secret), and forget the code and the backup private key.
4. Generate a history key pair, version `v`, and sign it ([below](#signing-a-history-key)).
5. Build the keyring with that key, and seal it to the backup public key (context `ChatWBee backup v1|<userId>`).
6. Send:
   ```http
   POST /api/history/keys
   { "keyVersion": 1, "publicKey": "<base64>", "signature": "<base64>",
     "backup": { "box": "<base64 sealed keyring>", "authKey": "<base64>" },
     "keyrings": [] }
   ```

**Changing the recovery code** (Settings, primary only): make a new code, re-seal the current keyring to its backup key, and `PUT /history/backup {"box": "…", "authKey": "…"}`. The old code stops working. Replace the backup public key in local storage with the new one.

#### Signing in again with a saved keyring

For a primary that logged out and signed in again on the same phone ([Logout](#keep-the-history-keyring-on-the-primary)). After creating the PIN and uploading new Signal keys, call `GET /history`. The saved keyring is still current if all of these are true:

- `device.role` is `primary`,
- it was saved under this `userId`,
- `backup.updatedAt` equals the saved value,
- the keyring holds the highest `keyVersion` in `keys`.

If so, don't ask for the recovery code:

1. Generate a new history key pair, version = highest + 1, and sign it with the **new** Signal identity key.
2. Add it to the saved keyring (keep all old versions).
3. Seal the keyring to the saved backup public key.
4. `POST /history/keys` with `backup.box` only. **Leave out `backup.authKey`**, so the user's recovery code keeps working. Send `"keyrings": []`, and empty the local list of linked devices.

If any check fails (e.g. another phone restored the account in the meantime), erase the saved keyring and ask for the recovery code.

#### Rotating the history key

When `rotationNeeded` is `true` (or the push `history_rotation_needed` arrives), the primary:

1. Generates a new history key pair, version = highest + 1, and signs it.
2. Adds it to the keyring (keep all old versions).
3. Seals the keyring to the backup public key it kept from setup.
4. Seals the keyring to each linked device in **its own list of devices it linked** that's still in `GET /devices` (context `ChatWBee keyring v1|<userId>|<signalDeviceId>`, to that device's link key).
5. Sends everything in one call:
   ```http
   POST /api/history/keys
   { "keyVersion": 4, "publicKey": "…", "signature": "…",
     "backup": { "box": "…" },
     "keyrings": [ { "signalDeviceId": 2, "keyringVersion": 4, "box": "…" } ] }
   → { "success": true, "keyVersion": 4, "devicesNeedingRelink": [ { "signalDeviceId": 5, "deviceName": "iPad" } ] }
   ```
   `devicesNeedingRelink` lists linked devices that didn't get the new keyring (e.g. ones another primary linked). They keep working, but need linking again to read new history copies.

Linked devices get the push `history_key_changed`, then fetch `GET /history/keyring`:

```json
{ "success": true, "keyring": { "keyringVersion": 4, "box": "<base64>", "updatedAt": "…" }, "currentKeyVersion": 4, "upToDate": true }
```

Open `box` with the link private key (context `ChatWBee keyring v1|<userId>|<mySignalDeviceId>`) and replace your keyring.

The server asks for a rotation when a device is removed, so the removed device can't read anything sent afterwards. If the removed device was the primary that signed the current key, that key is retired at once instead, and the account has no history key until a primary restores, starts over, or [signs in again with its saved keyring](#signing-in-again-with-a-saved-keyring).

#### Restoring on a new phone

When the primary is lost: on the new phone (pending), after the one-time PIN and creating the PIN:

1. Ask for the recovery code. Normalize it ([below](#deriving-keys-from-the-recovery-code)) and derive the backup key pair and `authKey`.
2. Restore:
   ```http
   POST /api/history/restore
   { "authKey": "<base64>" }
   → { "success": true, "role": "primary", "devicesSignedOut": 2, "backup": { "box": "<base64>" } }
   ```
   This device is now the primary and **every other device is signed out** (they can be linked again from here).
3. Open `backup.box` with the backup private key (context `ChatWBee backup v1|<userId>`). That's your keyring, with every version. Keep the backup **public** key in local storage, as after [setup](#setting-up-history).
4. Upload Signal keys if needed, then create a new history key version (`GET /history` shows `setUp: false` or `rotationNeeded: true`), sealing the backup to the same code's backup key. Old messages now decrypt from their history copies.

A primary that was reinstalled on the same phone does the same without `/restore`: `POST /history/backup/download {"authKey": "…"}` returns `{"backup": {"box": "…"}}`, then create a new key version.

| Error | `code` | Show |
|---|---|---|
| `401` | `recovery_code_incorrect` | "That recovery code isn't right". `attemptsLeft` says how many tries are left. |
| `429` | `recovery_temporarily_blocked` | "Too many tries. Try again in …" (`retryAfterSeconds`). 5 wrong codes pause recovery for 1 hour. |
| `404` | `no_backup` | "There's no message backup for this account". Offer "Start over". |

#### Starting over without a code

If the user has lost the recovery code too, history can't be recovered by anyone. This works on the primary or on a pending device (never on a linked one: there, sign out and sign in again first, which makes it pending). Warn clearly ("Your old messages can't be shown on any device. Your other devices will be signed out."), then:

```http
POST /api/history/reset
{ "confirm": true }
→ { "success": true, "role": "primary", "devicesSignedOut": 1 }
```

Then set history up again with a **new** recovery code. Old messages show as "can't be shown on this device".

#### The history copy of a message

For every message you send, edit or forward (`messageId` is the message's id, `chatId` its chat):

1. `messageKey` = 32 random bytes, `nonce` = 12 random bytes.
2. `ciphertext` = `0x01 ‖ nonce ‖ AES-256-GCM(key = messageKey, nonce, plaintext = payload, aad = "ChatWBee message v1|<chatId>|<messageId>")` (the GCM output includes its 16-byte tag).
3. For each entry in `historyKeys` from `GET /chats/{chatId}/devices` (yours included):
   - verify its `signature` ([below](#signing-a-history-key)); skip the member and warn if it doesn't verify,
   - `wrappedKey` = seal `messageKey` to its `publicKey` with context `ChatWBee message key v1|<messageId>|<userId>|<keyVersion>`.
4. Send `"history": { "ciphertext": base64(ciphertext), "keys": [ { userId, keyVersion, wrappedKey } ] }`.

`payload` is exactly what you put in the Signal envelopes. An edit uses the same `messageId` with a new `messageKey`. A forward is a new message with a new `messageId`.

#### Reading a history copy

1. Take the private key for `history.keyVersion` from your keyring.
2. `messageKey` = open `wrappedKey` with it, context `ChatWBee message key v1|<messageId>|<yourUserId>|<keyVersion>`.
3. `payload` = AES-256-GCM-decrypt `ciphertext[13:]` with `messageKey`, nonce `ciphertext[1:13]`, aad `ChatWBee message v1|<chatId>|<messageId>`. `ciphertext[0]` must be `0x01`.

If any step fails, treat the message as unreadable on this device.

#### Sealed boxes

Every wrapped key, keyring and backup is a **sealed box v1** (X25519 + HKDF-SHA256 + AES-256-GCM). To seal `plaintext` to a recipient's X25519 public key `R` with a context string:

1. Generate an ephemeral X25519 key pair `E`.
2. `shared` = X25519(`E.private`, `R`).
3. `key` = HKDF-SHA256(ikm = `shared`, salt = `E.public ‖ R`, info = UTF-8(context), length = 32).
4. `nonce` = 12 random bytes.
5. `box` = `0x01 ‖ E.public (32 bytes) ‖ nonce (12 bytes) ‖ AES-256-GCM(key, nonce, plaintext, aad = UTF-8(context))`.

To open: split the box, compute `shared` = X25519(`your private key`, `E.public`), derive `key` the same way (salt = `E.public ‖ your public key`), and decrypt. All values are sent as standard base64.

| Context | Used for |
|---|---|
| `ChatWBee message key v1\|<messageId>\|<userId>\|<keyVersion>` | A message key, sealed to a member's history key |
| `ChatWBee keyring v1\|<userId>\|<signalDeviceId>` | The keyring, sealed to a linked device's link key |
| `ChatWBee backup v1\|<userId>` | The keyring, sealed to the backup key |

`<userId>` is always the keyring **owner's** phone number in E.164 form, e.g. `+94771234567`. The `|` characters are literal.

#### The keyring

The keyring is this JSON, UTF-8 encoded before sealing:

```json
{ "v": 1, "userId": "+94771234567",
  "keys": [ { "keyVersion": 1, "privateKey": "<base64, 32 bytes>" },
            { "keyVersion": 2, "privateKey": "<base64, 32 bytes>" } ] }
```

Keep every version: messages sealed to an old version still need it.

#### Deriving keys from the recovery code

1. **Normalize** what the user typed: uppercase it, remove spaces and `-`, then read `O` as `0` and `I` or `L` as `1`. It must then be exactly 30 characters from `0123456789ABCDEFGHJKMNPQRSTVWXYZ`.
2. `ikm` = UTF-8(normalized code), `salt` = UTF-8(`ChatWBee recovery v1`).
3. `backupSeed` = HKDF-SHA256(ikm, salt, info = `backup key|<userId>`, 32). Use it as the X25519 private key of the **backup key pair**.
4. `authKey` = HKDF-SHA256(ikm, salt, info = `auth key|<userId>`, 32). Send it base64-encoded as `authKey`. The server stores only a salted hash of it.

The code carries 150 random bits, so no slow password hash is needed. Never send the code itself to the server.

#### Signing a history key

The primary signs each new history public key with its **Signal identity key** (XEdDSA, as libsignal's `calculateSignature`):

```
message = UTF-8("ChatWBee history key v1|<userId>|<keyVersion>|") ‖ publicKey (32 raw bytes)
```

Before sealing to anyone's history key, verify `signature` over the same message with the identity key of `(userId, signerSignalDeviceId)` **from your own Signal store** (libsignal's `verifySignature`), never one the server just sent. The signer is that user's primary, which you already have a session with. If it doesn't verify, don't use the key, and treat it like a safety-number change.

#### Test vectors

Check your implementation against these. Each must match byte for byte.

| Input | Value |
|---|---|
| `userId` | `+94771234567` |
| Recovery code | `K7QF9-M2XHV-4TPJ8-C3WDR-N6YB0-A5ZE1` |
| History private key (version 1) | 32 bytes of `0x11` |
| Ephemeral private key | 32 bytes of `0x22` |
| Nonce (both steps) | 12 bytes of `0x33` |
| `messageKey` | 32 bytes of `0x44` |
| `chatId` | `6f1c2d3e-4b5a-4c6d-8e7f-901a2b3c4d5e` |
| `messageId` | `b0c1d2e3-f4a5-4b6c-8d7e-9f0a1b2c3d4e` |
| Payload | `{"text":"Hi!"}` (UTF-8) |

| Output (base64) | Value |
|---|---|
| `authKey` | `e238i+if0/CF7nxD1CVpVt12A9G+1oQFf1Cx8F1LgIY=` |
| Backup public key | `ps8pZ75Gr1qrHw5MVO1412eS/e1IGMdm6KeoGovUhFI=` |
| History public key | `e06Qm75//kTEZaIgA31gjuNYl9Me+XLwf3SJLLD3PxM=` |
| `ciphertext` | `ATMzMzMzMzMzMzMzM1DSLbo00WFzEtARZ+qugeRJIvlWLA3dGsJNy8rDlw==` |
| `wrappedKey` (context `ChatWBee message key v1\|b0c1d2e3-…\|+94771234567\|1`) | `AQ+qaE7SiGe5f0pqLe5d+M6XTna3AY4/IqHEzyZ4Vw8gMzMzMzMzMzMzMzMz56B/OxDrK/dviin9hz/R6GZyLC/kAGSuXAWQpjn1UYOTURW3mS9oOaKyZoj+ujAE` |

A reference implementation in Go is in the server repository at `internal/historyref/historyref.go`.

#### What this protects

- **The server can't read history.** It has only public keys and sealed boxes. Swapping in its own history key would need a forged signature from the user's primary.
- **A removed device can't read anything sent after the rotation** that follows its removal. It can still read what it could read before, as with any device that had the messages.
- **Anyone with the recovery code** (plus the phone number's SMS and an admin's one-time PIN) can read the history. Tell users to keep it private.
- **If all devices and the code are lost, history is gone for good.** Nobody, including the admins, can recover it.

---

## 6. Profile and contacts

| Method | Endpoint | Body | Notes |
|---|---|---|---|
| `GET` | `/users/me` | | My profile and current device, including `device.pinStatus` ([App PIN](#app-pin)) and `device.role`. Works while locked and on pending devices. |
| `PUT` | `/users/me` | `{"name": "...", "about": "..."}` | Either field. Name max 50, about max 140. `""` clears about. |
| `POST` | `/users/me/avatar` | multipart `avatar` | jpeg/png/gif/webp, max 5 MB. Returns `profileImageUrl`. |
| `PUT` | `/users/me/status` | `{"isOnline": true}` | **Presence.** `true` when the app comes to the foreground **and again every 60 seconds while it stays there**; `false` when it goes to the background. See below. |
| `GET` | `/users/{userId}` | | Another user's public profile |
| `POST` | `/users/contacts/match` | `{"phoneNumbers": [...]}` | Contact discovery (see below) |
| `GET` | `/blocks` | | People I have blocked, newest first (see [blocking](#blocking)) |
| `POST` | `/blocks` | `{"userId": "+94…"}` | Block someone |
| `DELETE` | `/blocks/{userId}` | | Unblock them |
| `GET` | `/link-preview?url=…` | | Title and picture of a web link (see [link previews](#link-previews)) |

A user object looks like this:

```json
{ "userId": "+94771234567", "name": "Kasun", "about": "Hey there", "profileImageUrl": "https://…",
  "isOnline": true, "lastSeen": "…" }
```

### Blocking

While either person has blocked the other, their one-to-one chat takes no new messages or calls: both answer `403`, and `error` says which side blocked. Groups aren't affected.

- `GET /blocks` returns `{"users": [{"userId", "name", "profileImageUrl", "blockedAt"}]}`.
- A chat list entry has `"isBlocked": true` when **you** blocked the other person. Take it out of the chat list and show blocked people under Settings → Blocked users. Unblocking brings the chat back.

### Link previews

`GET /link-preview?url=https://…` returns `{"preview": {"url", "title", "description", "image", "thumbnail", "siteName"}}`. `preview` is `null` when the page has nothing to show. `thumbnail` is a small JPEG copy of the picture (a `data:` URI, at most about 32 KB as text), and is missing when the picture is too big or in a format the server can't read (such as WebP). The server fetches the page, and only public web addresses are allowed.

**Statuses, announcements and the ChatWBee chat** are already readable by the server: look their links up when you show them.

**Encrypted messages** work like WhatsApp: the **sender** looks up the preview while writing and puts it inside the message payload. The receiver only shows what arrived, and never looks the link up.

```json
{ "text": "Have a look https://example.com/menu",
  "preview": { "url": "https://example.com/menu", "title": "…", "description": "…", "siteName": "example.com", "thumbnail": "data:image/jpeg;base64,…" } }
```

- Preview the first link in the text only. Let the sender remove it, and send the message without `preview` if the lookup is slow or fails.
- When a card is tapped, open the link **written in `text`**, not `preview.url`: the preview is whatever the sender's app claimed.
- Show only `thumbnail` as the picture. Never load an address found in a received preview.
- A payload with a thumbnail is usually too big for the push, so fetch the message as for any long one.

### Presence

**Presence is a lease.** The server treats a user as online only if they said so **and** it heard from them under 3 minutes ago. If the app is killed, crashes or loses its network it can't say `false`, so without the 60-second `true` heartbeat the user shows as offline after about 3 minutes, even while the app is open. A server sweep (every 15 seconds) then also sets the Firestore `users/{phone}` document offline.

| When | Send |
|---|---|
| App comes to the foreground (after unlock) | `{"isOnline": true}`, and start a 60-second timer |
| Every 60 seconds in the foreground, including on a call | `{"isOnline": true}` |
| Network comes back while in the foreground | `{"isOnline": true}` straight away |
| App goes to the background | stop the timer, send `{"isOnline": false}`, **then** `POST /auth/lock` (a locked device can't send it) |
| Push handlers and other background work | **nothing**. They would show someone online who isn't. |

**Online is tracked per device.** `false` from one device doesn't make the user offline while another of their devices is in the foreground. So the `isOnline` in the response is the **user's** state and can be `true` after you sent `false`. That's correct: don't retry.

**Which device they're on.** The response and the Firestore `users/{phone}` document also have `onlineOn`, a list holding `"mobile"`, `"web"`, both or nothing. Show a phone or computer icon beside an online person from it.

```dart
class Presence with WidgetsBindingObserver {
  Timer? _beat;

  void start() {          // after unlock; also call WidgetsBinding.instance.addObserver(this)
    _send(true);
    _beat?.cancel();
    _beat = Timer.periodic(const Duration(seconds: 60), (_) => _send(true));
  }

  Future<void> stop() async {   // going to the background, and before logout
    _beat?.cancel();
    await _send(false);
  }

  Future<void> _send(bool online) async {
    try {
      await api.put('/users/me/status', {'isOnline': online});
    } catch (_) {/* the next beat tries again */}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) stop().then((_) => api.post('/auth/lock'));
    // On resume the PIN screen shows first; call start() once unlocked.
  }
}
```

If a user has no name, show their phone number.

### Contact discovery

Send the numbers from the address book exactly as stored (any format, max 2000 per request). The server normalizes them and returns the ones registered on ChatWBee:

```json
POST /api/users/contacts/match
{ "phoneNumbers": ["+94 77 123 4567", "0771234568", "+447700900123"] }

→ { "success": true, "count": 1, "users": [
     { "userId": "+94771234567", "name": "Nimal", ..., "matchedNumbers": ["+94 77 123 4567"] } ] }
```

`matchedNumbers` echoes your input strings, so you can map each result back to the local contact. The user's own number is never returned.

The matches are **saved as the user's contacts**, and only those people see the user's statuses. So send the address book after sign-in, and again when it changes. If you look up a number that isn't from the address book (e.g. "new chat" by typing a number), add `"lookupOnly": true` so it isn't saved.

### Statuses

A text or an image that others can see for **24 hours**, like WhatsApp's Status. (This is unrelated to `PUT /users/me/status`, which is [presence](#presence).)

- **Who sees it:** the people the poster has saved in their contacts (see [contact discovery](#contact-discovery)). Sharing a chat is not enough.
- **Not end-to-end encrypted.** The server and the community's admins can see statuses. Say so in the app, e.g. under the composer: "Admins can see your status." Don't encrypt the image before uploading it.

| Method | Endpoint | Purpose |
|---|---|---|
| `GET` | `/statuses` | Your live statuses and your contacts' |
| `POST` | `/statuses` | Post one |
| `GET` | `/statuses/{statusId}/image` | Download an image status |
| `POST` | `/statuses/{statusId}/view` | Mark someone's status as seen |
| `GET` | `/statuses/{statusId}/viewers` | Who has seen **your** status |
| `DELETE` | `/statuses/{statusId}` | Delete your own status now |

**Posting.** A text status is JSON. `backgroundColor` is optional (`#RRGGBB`).

```http
POST /api/statuses
{ "text": "Merry Christmas!", "backgroundColor": "#1F8A70" }
```

A text status can also carry a `font` and a `background` look. The server checks only the name; each app draws it, and statuses in the list carry both fields back.

- `font`: `modern`, `friendly`, `classic`, `cursive`, `handwritten`, `bold`, `typewriter`
- `background` (instead of the plain colour): `sunset`, `ocean`, `forest`, `aurora`, `berry`, `midnight`, `birthday`, `party`, `love`, `night`, `spring`, `hills`, `mountains`, `waves`, `northern`, `fireworks`, `balloons`, `bokeh`, `confetti`

Send `backgroundColor` too, as the fallback for an app that doesn't know a look.

An image status is `multipart/form-data` with `file` (JPEG, PNG, GIF or WebP, at most 10 MB) and an optional `caption`. Resize and compress photos first, and convert HEIC to JPEG.

Both answer `201` with the new `status`. Text and captions are at most 700 characters. A user can have 30 live statuses; more answers `409`.

**Listing.** Call `GET /statuses` when the Status tab opens, on pull-to-refresh and when the app comes to the foreground. There's no push or Firestore update for new statuses.

```json
{
  "success": true,
  "mine": [ { "statusId": "…", "userId": "+94771234567", "type": "image", "text": "Beach day",
              "createdAt": "…", "expiresAt": "…", "viewCount": 3 } ],
  "contacts": [ { "userId": "+94770000001", "name": "Ann", "profileImageUrl": "…",
                  "hasUnviewed": true, "latestAt": "…",
                  "statuses": [ { "statusId": "…", "userId": "+94770000001", "type": "text", "text": "Hi",
                                  "backgroundColor": "#1F8A70", "createdAt": "…", "expiresAt": "…", "viewed": false } ] } ]
}
```

People with unviewed statuses come first; each person's statuses are oldest first.

**Showing images.** The image needs the session token, so pass the header:

```dart
Image.network('$apiBase/api/statuses/$statusId/image',
    headers: {'Authorization': 'Bearer $token'});
```

**Expiry.** Hide a status as soon as `expiresAt` passes, even with the screen open. Delete any copy you saved (image and text) at that time, and on logout. A `404` means it has expired, was deleted, or you can no longer see it: remove it.

---

## 7. Chats

| Method | Endpoint | Body | Notes |
|---|---|---|---|
| `GET` | `/chats` | | Chat list: pinned first, then most recent |
| `POST` | `/chats/create` | `{"userId": "+94…"}` | Find or create a 1:1 chat. Returns `chatId` and `created`. |
| `GET` | `/chats/{chatId}/devices` | | Devices to encrypt for ([§5.3](#53-get-other-users-keys)) |
| `POST` | `/chats/{chatId}/pin` · `/unpin` | | Only affects this user's list |
| `POST` | `/chats/{chatId}/hide` · `/unhide` | | Hidden chats stay hidden and silent when a message arrives: no push alert (the device gets a silent sync push), and the chat stays in `/chats/hidden`. Writing in it or reopening it does not bring it back; only unhiding does. A chat the person *deleted* still returns (empty) on a new message |
| `GET` | `/chats/hidden` | | The hidden chats |
| `POST` | `/chats/{chatId}/delete` | | Delete the chat for me (see [below](#deleting-a-chat)) |
| `POST` | `/chats/{chatId}/mute` | `{"duration": "8h"}` | `8h`, `1w`, `1y` or `always` (see [below](#muting-a-chat)) |
| `POST` | `/chats/{chatId}/unmute` | | |
| `POST` | `/chats/{chatId}/typing` | `{"isTyping": true}` | See [§13](#13-realtime-with-firestore) |
| `GET` | `/chats/{chatId}/active-call` | | `{"active": true, "call": {...}}` if a call is running |

Groups use the same chat endpoints. A group's `chatId` is its `groupId`.

A chat list entry looks like this:

```json
{
  "chatId": "…", "isGroup": false, "unreadCount": 2, "isPinned": false,
  "isMuted": false, "mutedUntil": null,
  "participants": [ { "userId": "+9477…", "name": "Nimal", "role": "member", "profileImageUrl": "…" } ],
  "lastMessageTime": "…",
  "lastMessage": {
    "id": "…", "type": "text", "senderId": "+9477…", "senderSignalDeviceId": 1, "senderName": "Nimal",
    "preview": "🔒 Message",
    "envelope": { "type": "whisper", "content": "<base64>" },
    "history": null,
    "isDeleted": false, "isSystem": false, "isRead": null
  },
  "groupName": "…", "groupAvatarUrl": "…", "adminOnlyMessaging": false, "role": "admin"
}
```

- **Preview:** decrypt `lastMessage.envelope` and show the text. With no envelope, decrypt `lastMessage.history` instead ([§5.9](#reading-a-history-copy)). If you can't, show `preview` (a label such as "📷 Photo").
- **`isRead`:** only set when the last message is yours. Use it for the "seen" tick.
- **Group-only fields:** `groupName`, `groupAvatarUrl`, `adminOnlyMessaging` and `role`.
- **New 1:1 chats:** a 1:1 chat with no messages yet doesn't appear in the list.
- **Deleted last message:** a message deleted for everyone stays as `lastMessage` with `isDeleted: true`. Show "This message was deleted".
- **`createdBy`** (groups): `"system"` marks the [ChatWBee chat](#the-chatwbee-chat).
- **`lastReaction`:** present only when a reaction is newer than the last message. Show it instead, e.g. "Nimal reacted 👍 to …": `{"userId", "userName", "emoji", "timestamp", "message": {"id", "senderId", "senderSignalDeviceId", "preview", "envelope", "history"}}`. Decrypt `message` like a last message to quote it; otherwise show `preview`.

### Favourites

Favourites are **kept on the device only**: there is no API for them, so they don't sync between a person's phone and web. To match the web app:

- "Add to favourites" / "Remove from favourites" in a chat's long-press menu, with a star on favourite chats.
- Filter chips above the chat list: **All · Unread · Favourites · Groups**.
- Store the chat ids per signed-in user, so another account on the same phone doesn't see them.

This is separate from **pinning** (`/pin`), which the server does keep.

### Deleting a chat

`POST /chats/{chatId}/delete` clears this user's copy of every message in the chat, unpins it and takes it off the list (it isn't under Hidden chats either). The other person keeps theirs. It comes back, with only newer messages, when someone writes again.

- One-to-one chats and the ChatWBee chat only. A group answers `400`: offer "Exit group" there.
- It applies to all of the user's devices, but **no push is sent**. On the device that did it, delete the local copy. Other devices learn from the next `GET /chats`: the chat is gone.

### Muting a chat

Muting is per user and applies to all their devices. While muted, new messages in the chat arrive as **silent** pushes (`"silent": "true"`): sync them, and **don't build a notification**. This matters on Android, where the app builds notifications itself.

- `isMuted` is `true` while the mute lasts. `mutedUntil` is when it ends (`null` = until unmuted).
- Show a muted icon, and leave muted chats out of the app's unread badge.
- Muting doesn't stop calls, or the alerts for [messages from ChatWBee](#the-chatwbee-chat).
- No push is sent when a chat is muted or unmuted; other devices see it on the next `GET /chats`.

### The ChatWBee chat

A read-only chat for messages from the ChatWBee team. It arrives as a group named `ChatWBee` with `createdBy: "system"`, `adminOnlyMessaging: true` and the user as its only member. Newly approved users get one with a welcome message; an admin's first message to anyone else creates it.

Show it like a one-to-one chat from ChatWBee:

- the app logo as its picture, and its messages as ordinary incoming bubbles;
- no text box, call buttons, member list, group info or "Exit group";
- mute, hide and delete still work.

Its messages are system messages with plain `text` (**not end-to-end encrypted**), and `systemEvent` of `welcome` or `admin_message`.

---

## 8. Messages

All paths below start with `/chats/{chatId}/messages`.

| Method | Path | Body | Who |
|---|---|---|---|
| `GET` | `` | Query: `limit`, `before`, `after`, `includeHistory` | Members |
| `POST` | `` | See [§5.4](#54-send-a-message) | Members (admins only if `adminOnlyMessaging`) |
| `GET` | `/{messageId}` | Query: `includeHistory` | Members |
| `PUT` | `/read` | `{"messageIds": [...]}` | Members |
| `GET` | `/{messageId}/seen` | | Members: who read it, and when |
| `PATCH` | `/{messageId}/edit` | `{"envelopes": [...], "history": {...}}` | Sender |
| `PATCH` | `/{messageId}/soft-delete` | | Sender: "delete for everyone" (can be undone). [Time limit](#delete-for-everyone-time-limit) |
| `PATCH` | `/{messageId}/restore` | | Sender: undo the soft delete |
| `GET` | `/deleted` | | Members: soft-deleted messages, for undo |
| `DELETE` | `/{messageId}` | | Sender: permanent delete for everyone. Same time limit |
| `POST` | `/{messageId}/delete-for-me` | | Members: hides it on all of my devices |
| `POST` | `/{messageId}/react` | `{"emoji": "👍"}` | Members: same emoji again removes it |
| `POST` | `/{messageId}/forward` | See below | Members |

### Paging

| Request | Returns |
|---|---|
| `GET …/messages` | The newest 50 (max `limit=100`) |
| `GET …/messages?before=<nextCursor>` | The next older page |
| `GET …/messages?after=<id>` | Everything newer than `id`. Use it to catch up after being offline. |

Messages in a page are always oldest → newest. The response includes `hasMore` and `nextCursor`. Each message's `cursor` field is its numeric id; use the newest one you have for `after`.

### Text formatting

Text is stored and sent exactly as typed. Each app applies WhatsApp-style formatting when it shows it (the API does nothing), so phones and web must follow the same rules:

| Typed | Shown |
|---|---|
| `*Hello*` | **bold** |
| `_Hello_` | *italic* |
| `~Hello~` | ~~strikethrough~~ |
| `` `Hello` `` | inline monospace |
| ```` ```Hello``` ```` | monospace block; may span lines |

- The opening mark must not follow a letter or digit, and must be followed by a non-space.
- The closing mark must follow a non-space, and must not be followed by a letter or digit. So `2 * 3 * 4` and `snake_case_name` stay as typed.
- Apart from the ``` block, a style can't cross a line break.
- Styles can be combined (`*_bold italic_*`). Nothing is formatted inside monospace or inside a web address.
- Count vowel signs (Unicode category M, as in Sinhala and Tamil) as letters.
- Apply it to message text, captions, statuses, announcements and chat list previews. **Copy** keeps the marks; search ignores them.

### Message object

```json
{
  "messageId": "…", "cursor": 1042, "chatId": "…",
  "senderId": "+9477…", "senderSignalDeviceId": 1, "senderName": "Nimal",
  "type": "text", "timestamp": "…",
  "envelope": { "type": "whisper", "content": "<base64>" },
  "history": null,
  "text": null,
  "replyToMessageId": null, "isForwarded": false,
  "isEdited": false, "editedAt": null,
  "isDeleted": false, "deletedAt": null,
  "isSystem": false, "systemEvent": null,
  "read": false,
  "attachments": [ { "attachmentId": "…", "url": "…", "size": 123456, "kind": "image", "durationSeconds": null } ],
  "mentions": ["+9477…"],
  "reactions": [ { "userId": "+9477…", "emoji": "👍" } ],
  "seenBy": [ { "userId": "+9477…", "name": "Nimal", "readAt": "…" } ]
}
```

- **System messages** (`isSystem: true`) are server events such as "Kasun added Nimal" or "📞 Missed voice call". Show `text` as is; they have no envelope.
- **Call lines** (`systemEvent` starting `call_`): show the time beside the text, e.g. "📞 Missed voice call · 3:42 PM".
- **Announcements** (`systemEvent: "announcement"`): an admin's message to a group, sent as ChatWBee. `text` starts with "📢 ". Show it as a distinct card, without the emoji if you draw your own icon.
- **Admins can change or delete** announcements and ChatWBee messages at any time. You get `message_edited` or `message_deleted`: re-fetch the chat's messages, and drop any local copy that is no longer there.
- **Deleted messages** (`isDeleted: true`) have `text` set to "⊘ This message was deleted" and no envelope, history copy or attachments.
- **`history`** is the message's history copy, only when there's no `envelope` for this device ([§5.6](#56-receive-messages)).
- **Replies:** the server only stores `replyToMessageId`. Put the quoted text inside your encrypted payload.

### Delete-for-everyone time limit

Admins can limit how long after sending a message can still be deleted for everyone. `GET …/messages` returns it as `deleteForEveryoneMinutes` (`0` = no limit). After it has passed, show the option **disabled** rather than hiding it. A late request answers `403` with the reason in `error`.

### Delivery and read ticks

Show ticks on your own messages only (not on deleted ones).

| Tick | When | In `GET …/messages` | In the chat list (`lastMessage`) |
|---|---|---|---|
| One grey (sent) | The server has it | `delivered: false`, `read: false` | `isDelivered: false`, `isRead: false` |
| Two grey (delivered) | It reached another person's device | `delivered: true` | `isDelivered: true` |
| Two blue (read) | It was read | `read: true` | `isRead: true` |

- **A message you are still sending** (no server answer yet) is yours to show, e.g. with a clock.
- **Delivered is automatic.** The server marks it when a push to a recipient's device is accepted, or when a recipient fetches the message (`GET /chats` or `GET …/messages`). There is no "delivered" call to make.
- **Read is yours to report.** When messages from others are on screen, call `PUT …/messages/read` with `{"messageIds": [...]}`. Don't send it for messages the person hasn't seen, e.g. from a background push.
- **Updating the sender's ticks:** on a `messages_read` push, re-fetch that chat's ticks. **No push says a message was delivered**, so also refresh while the chat or the list is on screen, and when the app comes to the front.
- **Groups:** `read` turns `true` as soon as **one** member has read it. For who read it and when, use `seenBy` on the message, or `GET …/messages/{messageId}/seen` (`{"seenBy": [{"userId", "name", "readAt"}], "seenCount": 1}`).

### Forwarding

The server can't re-encrypt, so decrypt the original and encrypt it again for each target, with a history copy for each target chat's members. Attachments are reused automatically, so put the same attachment key in the new payload.

```json
POST /api/chats/{chatId}/messages/{messageId}/forward
{ "targets": [
    { "chatId": "…",           "messageId": "<new uuid>", "envelopes": [ … ], "history": { … } },
    { "userId": "+94770000003", "messageId": "<new uuid>", "envelopes": [ … ], "history": { … } } ] }
```

For a `userId` target whose 1:1 chat doesn't exist yet, create it first with `POST /chats/create` so you can fetch its devices and history keys.

A target can be a `chatId`, or a `userId`, in which case the 1:1 chat is created if needed. Each target gets its own entry in `results`, and failed targets include `status` and `error`. A `409` on one target doesn't affect the others: fix that target and retry it alone.

---

## 9. Attachments

Files are encrypted **on the device** before upload. The server stores only an encrypted blob.

### Flow

1. Generate a random key and encrypt the file, e.g. AES-256-CBC with HMAC-SHA256, as Signal does. Keep the key and the digest.
2. Upload the encrypted bytes:

| Endpoint | Form fields | Limits |
|---|---|---|
| `POST /chats/{chatId}/upload` | `file`, `kind` (`image`, `video`, `audio` or `file`) | 25 MB |
| `POST /chats/{chatId}/upload/multiple` | `files` (repeated), `kinds` (repeated, same order) | 5 files, 25 MB each, 100 MB total |
| `POST /chats/{chatId}/voice` | `file`, `duration` (whole seconds) | 25 MB |

   Response: `{ "attachmentId": "…", "attachment": { "url": "…", "size": …, "kind": "…" } }`

3. Send the message with `"attachmentIds": ["…"]` and the right `type`, e.g. `image` or `voice`. Put the key, digest, file name, MIME type, dimensions and thumbnail **inside the encrypted payload**.
4. Receivers download from `attachments[].url`, check the digest, and decrypt with the key from the payload.

**Rules:**
- An upload can only be used once, by the person who uploaded it, in the chat it was uploaded to.
- Uploads that are never attached to a message are never shown to anyone.
- A voice note's `duration` is stored unencrypted, so the bubble can show its length before download.

---

## 10. Groups

| Method | Endpoint | Body | Who |
|---|---|---|---|
| `POST` | `/groups/create` | multipart: `name`, `members`, `avatar` (optional) | Anyone |
| `GET` | `/groups` | | Members: the user's groups (same shape as `/chats`) |
| `GET` | `/groups/{groupId}` | | Members: details and member list |
| `PATCH` | `/groups/{groupId}/settings` | `{"name": "…", "adminOnlyMessaging": true}` | Admins |
| `POST` | `/groups/{groupId}/avatar` | multipart `avatar` | Admins |
| `POST` | `/groups/{groupId}/members` | `{"members": ["+94…"]}` | Admins |
| `DELETE` | `/groups/{groupId}/members/{userId}` | | Admins |
| `POST` | `/groups/{groupId}/admins` | `{"userId": "+94…"}` | Admins: promote |
| `DELETE` | `/groups/{groupId}/admins/{userId}` | | Admins: demote |
| `POST` | `/groups/{groupId}/leave` | | Members |
| `DELETE` | `/groups/{groupId}` | | Creator only: deletes the group and its history |

**Creating a group:**
- `members` is a **JSON array as a string**, e.g. `["+94771234567","+94771234568"]`.
- Every number must be registered. If any aren't, you get a `400` with an `unregistered` list.
- The creator becomes an admin.
- `name` can be up to 100 characters.

**Admins:**
- The last admin can't leave while other members remain. Promote someone first.
- A group must always have at least one admin.

**Messaging:**
- Group messages use `/chats/{groupId}/messages`.
- Encrypt for every member's devices, as in 1:1 chats, or use Signal sender keys.

**System messages and pushes:** every membership or settings change adds a system message to the chat and sends a silent push. The pushes are listed in [§12](#12-push-notifications).

---

## 11. Calls

Calls use **LiveKit**. Add the LiveKit client SDK to the app. The API returns a `livekitUrl` and a `token` to join the room. If calling isn't enabled on the server, call endpoints return `503`.

| Method | Endpoint | Body | Purpose |
|---|---|---|---|
| `POST` | `/calls/start` | `{"chatId": "…", "callType": "audio"}` | Start a call (`audio` or `video`). Rings every device of every other member. |
| `POST` | `/calls/{callId}/ringing` | | Callee device: "I'm ringing" (the caller shows "Ringing…") |
| `POST` | `/calls/{callId}/join` | | Answer, or join a group call that's already running |
| `POST` | `/calls/{callId}/decline` | | Decline |
| `POST` | `/calls/{callId}/end` | `{"reason": "hangup"}` (optional) | Leave or hang up |
| `POST` | `/calls/{callId}/activity` | `{"event": "mic_muted"}` | Report `mic_muted`, `mic_unmuted`, `camera_on` or `camera_off` while on the call (for the admin call log). Fire and forget. Screen sharing is picked up from LiveKit, so don't report it: just publish the track with the screen-share source. Turning an audio call into video needs no extra call either: publishing a camera track (or `camera_on`) in an `audio` call is logged as the switch. |
| `POST` | `/calls/{callId}/invite` | `{"userId": "+94…"}` | Ring someone else into a running call |
| `GET` | `/calls/{callId}` | | Status and participants |
| `GET` | `/calls/history` | Query: `limit`, `before` | Recents list. `status` is `completed`, `missed`, `declined`, `ringing` or `ongoing`. `direction` is `incoming` or `outgoing`. |
| `GET` | `/chats/{chatId}/active-call` | | Is a call running in this chat? |

`start` and `join` return:

```json
{ "callId": "…", "roomName": "call-…", "livekitUrl": "wss://…", "token": "<LiveKit token>",
  "callType": "video", "isGroupCall": false }
```

Connect with `room.connect(livekitUrl, token)`.

### What the call log records by itself
The server asks LiveKit every few seconds during a call who is connected and what they publish, so the app doesn't report connections or screen sharing. For that to be right:

- Publish screen sharing as a track with the **screen-share source** (`setScreenShareEnabled(true)` does). A screen sent as a camera track is logged as the camera.
- When sharing stops, **unpublish** the track (`setScreenShareEnabled(false)`). A muted or frozen track still counts as sharing.
- Disconnect from the room when you hang up, as well as calling `/calls/{callId}/end`.
- Mute and camera off/on aren't visible this way: report them with `/calls/{callId}/activity`.

### Caller flow

1. `POST /calls/start`, connect to LiveKit, and play a ringback tone.
2. Wait for a call event ([§12](#12-push-notifications) and [§13](#13-realtime-with-firestore)):

| Event | What to do |
|---|---|
| `call_ringing` (26) | Show "Ringing…" |
| `call_answered` (21) | Stop the ringback; the call is connected |
| `call_declined` (22) | The call has ended |
| `call_missed` (25) | Nobody answered within about 45 s; the call ended automatically |

3. `POST /calls/{callId}/end` to hang up.

### Callee flow

1. An incoming call push arrives with `msg_type` **20** (`call_incoming`).
   - **iOS:** a PushKit VoIP push arrives as well. Report it to CallKit immediately.
2. Show the incoming call UI, then `POST /calls/{callId}/ringing`.
3. **Answer:** `POST /calls/{callId}/join`, then connect to LiveKit. **Decline:** `POST /calls/{callId}/decline`.
4. If the push is `call_answered_elsewhere` or `call_declined_elsewhere` (27), the user handled the call on another device. **Stop ringing here.**
5. When the push is `call_ended` (23) or `call_missed` (25), dismiss the call UI.

**Group calls:**
- They ring every member.
- Anyone can join late with `/join` while the call runs.
- The call ends when the last person leaves.
- `call_participant_left` (24) means one person left; the call continues.

**After a call:** the server adds a system message to the chat, e.g. "📞 Voice call · 5:32" or "Missed video call".

**Encrypting call media:** LiveKit encrypts media in transit. For end-to-end encrypted media, enable LiveKit's E2EE option with a per-call key, and send that key to the other participants as a normal encrypted chat message.

**On app launch,** check `GET /chats/{chatId}/active-call`, or the latest `callSignals` document, so you don't miss a call that's still ringing.

---

### Missed calls and unanswered calls

Only a call **to** someone can be missed, as in WhatsApp:

| Call history entry | Show |
|---|---|
| `direction: "incoming"`, `status: "missed"` | **Missed** (red). Includes a group call others answered and you didn't |
| `direction: "outgoing"`, `status: "missed"` or `"declined"` | **No answer** (not red) |

In chat messages and the chat list, the server already words the line for the reader: the caller gets "📞 Voice call · No answer", everyone else "📞 Missed voice call". `systemEvent` stays `call_missed` / `call_declined` for both, so check `senderId` before styling it as missed.

## 12. Push notifications

Pushes are sent through **FCM** to each device separately. **Pending** devices only get account and device pushes (`account_status_changed`, `account_deleted`, `device_link_*`, `device_removed`), never messages, calls or chat events. Every push has these **data** fields:

| Field | Value |
|---|---|
| `msg_type` | `"11"` for chat events, `"20"`–`"27"` for calls |
| `Details` | **A JSON string.** Parse it to get the fields below. |
| `Time`, `_id` | Send time and a random id |

Parsed `Details`:

```json
{
  "action": "new_message",
  "chatId": "…", "messageId": "…", "senderId": "+9477…", "senderName": "Nimal",
  "Message": "New message", "timestamp": "1763380000000", "silent": "true",
  "messageType": "text", "senderSignalDeviceId": "1", "isGroup": "false",
  "envelopeType": "whisper", "envelope": "<base64>"
}
```

All values are strings. `silent` is only present on silent pushes. Extra fields, like the envelope and call details, are also copied to the top level of `data`.

### New messages (`action` = `new_message` or `mention`)

- `envelope` / `envelopeType` hold **this device's** ciphertext. Decrypt it to show the real text in the notification.
- If `envelope` is missing (the message was too big for a push), fetch it with `GET /chats/{chatId}/messages/{messageId}`.
- **Android:** the push is **data-only** (high priority). The app must decrypt it and **build the notification itself**.
- **iOS:** the push arrives as an alert with placeholder text ("New message") and `mutable-content: 1`. Add a **Notification Service Extension** that decrypts the envelope and replaces the title and body. The extension needs access to the Signal store, e.g. through an App Group.
- **Your own other devices** receive your sent messages as a **silent** `new_message` push. Use it to sync; don't show an alert.

### Alerts from ChatWBee (`action` = `group_announcement` or `group_welcome`)

Sent for a group announcement, a welcome message, and an admin's message to a user (`group_announcement`). They are not encrypted: the push carries a ready title and body in its `notification` block, and opening it should open `chatId`. A silent push with a matching `group_…` action is sent too, to refresh the chat; don't alert for that one (`"silent": "true"`).

### Silent pushes (chat, `msg_type` 11)

| `action` | What to do |
|---|---|
| `message_edited` | Re-fetch the message and decrypt the new envelope (a system message has new `text` instead) |
| `message_deleted` | Show the "deleted" placeholder, or remove the message if it was permanently deleted |
| `message_restored` | Re-fetch the message |
| `message_reaction` | Refresh reactions |
| `new_message`, `mention` with `silent` | Your own message from another device, or a [muted](#muting-a-chat) chat. Sync; no alert. |
| `group_announcement`, `group_welcome`, `group_admin_message` with `silent` | Fetch the chat's new messages |
| `messages_read` | Update read ticks for the chat |
| `message_hidden` | You deleted it "for me" on another device. Hide it here too. |
| `group_group_created`, `group_group_renamed`, `group_group_photo_changed`, `group_admin_only_messaging_changed` | Refresh the group details |
| `group_member_added`, `group_member_removed`, `group_member_left` | Refresh members **and** the chat's device list; rotate your sender key if you use them |
| `group_admin_promoted`, `group_admin_demoted` | Refresh roles |
| `group_removed`, `group_left` | You're no longer in the group (removed, or you left on another device) |
| `group_deleted` | The group was deleted. Remove it. |
| `device_linked` | One of your own devices was linked (or a new primary signed in). Refresh device lists. |
| `device_removed` | One of your own devices signed out. `role` says whether it was the `primary`, `linked` or `pending`. |
| `device_signed_out` | **This device** was signed out by someone else: the primary (`reason: primary`), an admin (`admin`), or another device that restored the account (`recovery`). Clear local data (including any saved history keyring), stop using the session token and show the sign-in screen. The server has already ended the session, so every call now returns 401. Not sent when the device logs itself out. |
| `pin_status_changed` | An admin reset this device's PIN (`reason: reset`) or sent a one-time PIN (`one_time_pin_sent`). Call `GET /users/me` and show the screen for the new `pinStatus`. |
| `device_identity_changed` | One of your own devices reset its keys |
| `device_link_approved` | **Pending device:** the primary linked you. Collect your keyring from `GET /devices/link/{linkId}` (`linkId` is in the push). |
| `device_link_rejected` | **Pending device:** the primary declined (`linkId` in the push) |
| `device_promoted_primary` | This device is now the primary (the old one was removed and there's no history backup) |
| `history_rotation_needed` | **Primary:** create a new history key ([§5.9](#rotating-the-history-key)). `reason` is `device_removed`. |
| `history_key_changed` | **Linked devices:** fetch your new keyring with `GET /history/keyring`. `keyVersion` is in the push. |
| `account_status_changed` | An admin approved, rejected or suspended this account. Re-check `GET /api/users/me` ([Account approval](#account-approval)) |
| `account_deleted` | An admin deleted this account. Clear local data and show sign-in. |

### Call pushes

| `msg_type` | `action` | Meaning |
|---|---|---|
| `20` | `call_incoming` | Incoming call: **ring** |
| `21` | `call_answered` | Someone answered or joined |
| `22` | `call_declined` | The callee declined (1:1). The call has ended. |
| `23` | `call_ended`, `call_completed` | The call has fully ended |
| `24` | `call_participant_left`, `call_participant_declined` | One person left or declined a group call; the call continues |
| `25` | `call_missed` | No answer. The call has ended. |
| `26` | `call_ringing` | A callee's device is ringing |
| `27` | `call_answered_elsewhere`, `call_declined_elsewhere` | Handled on your other device: **stop ringing** |

Call pushes include `callId`, plus for `call_incoming`:
- `roomName`, `callType` and `isGroupCall`
- `callerId`, `callerName`, `callerImageUrl` (the group photo for group calls) and `callerProfileImageUrl`
- `chatTitle`, `alertTitle` and `alertBody`: ready-made notification text

Call pushes expire after 45 seconds, and a newer push for the same call replaces an older undelivered one.

### iOS VoIP push (CallKit)

Devices that registered a VoIP token also get a PushKit push for incoming calls. Its fields are at the top level: `callId`, `chatId`, `roomName`, `callerId`, `callerName`, `callerImageUrl`, `callerProfileImageUrl`, `callType`, `isGroupCall` (a boolean) and `chatTitle`. iOS requires you to report every VoIP push to CallKit immediately.

---

## 13. Realtime with Firestore

For instant updates while the app is open, listen to these Firestore documents in the app's Firebase project. The server writes them; the app only reads.

### Sign in to Firebase first

**This is required whichever way the number was verified.** With own-SMS codes the app has no Firebase sign-in at all, and with Firebase Phone Auth the phone sign-in isn't enough: the rules accept only the server's token.

```
GET /api/auth/firebase-token      → { "success": true, "token": "<Firebase custom token>" }
```

```dart
Future<void> startRealtime() async {
  final auth = FirebaseAuth.instance;
  final claims = (await auth.currentUser?.getIdTokenResult())?.claims;
  if (claims?['chatPhone'] != myPhone) {
    final res = await api.get('/auth/firebase-token');
    if (res['token'] == null) return;        // no data (wrong PIN)
    await auth.signInWithCustomToken(res['token']);
  }
  listenToFirestore();                       // only after sign-in has finished
}
```

- **When:** after the device is unlocked and linked. A pending device gets `403 device_link_required`.
- The token must be used within an hour. The Firebase session it creates lasts, so you don't need a new one on every launch.
- On `503` or `502`, carry on with pushes and try again later.
- If a listener fails with `permission-denied`, call `signOut()`, run `startRealtime()` again once, and re-attach the listeners.
- On logout, on `401`, and on a `device_signed_out` push: cancel the listeners and call `FirebaseAuth.instance.signOut()`.
- If the app still needs a Firebase **phone** ID token later (to sign in again), run Phone Auth again; don't reuse the current Firebase user.

### Showing presence

Listen to `users/{phone}` for the people on screen. Show **online** only if `isOnline` is `true` **and** `lastSeen` is under 3 minutes old; otherwise show "last seen" from `lastSeen`. Re-check about once a minute, because the time limit can pass without the document changing. Don't keep your own copy of the status.

```dart
FirebaseFirestore.instance.doc('users/$phone').snapshots().listen((snap) {
  final data = snap.data();
  final seen = (data?['lastSeen'] as Timestamp?)?.toDate();
  final online = data?['isOnline'] == true &&
      seen != null && DateTime.now().difference(seen) < const Duration(minutes: 3);
});
```

### Documents

You can read one `users/{phone}` document at a time (not list the collection), the typing entries of a chat, and only your own `callSignals`.

| Document | Contents | Use |
|---|---|---|
| `users/{phone}` | `name`, `about`, `profileImageUrl`, `isOnline`, `onlineOn`, `lastSeen`, `updatedAt` | Presence ("online" / "last seen") and profile changes |
| `chats/{chatId}/typing/{phone}` | `userId`, `userName`, `updatedAt` | Typing indicator. **Ignore entries older than about 6 seconds**, and while typing, call `POST /chats/{chatId}/typing {"isTyping": true}` every 3–4 s. |
| `callSignals/{myPhone}` | The latest call event: `msg_type`, `action`, `callId`, `chatId`, `senderId`, `senderName`, `sentAt` (ms), plus the call push fields | Faster than FCM while the app is open. Replaced on every event. Ignore it if `sentAt` is older than about 60 s. |

`{phone}` is the E.164 number, e.g. `users/+94771234567`.

### Typing indicator

**Sending.** Don't call the API on every keystroke:

- **While the user types:** `POST /chats/{chatId}/typing {"isTyping": true}`, at most once every 3 s.
- **Stop with `{"isTyping": false}`** when the message is sent, the text box is emptied, nothing is typed for 4 s, the user leaves the chat, or the app goes to the background (before `POST /auth/lock`).

```dart
class TypingSender {
  TypingSender(this.chatId);
  final String chatId;
  DateTime? _lastSent;                       // null = not shown as typing
  Timer? _idle;

  void onTextChanged(String text) {          // TextField.onChanged
    if (text.isEmpty) { stop(); return; }
    final now = DateTime.now();
    if (_lastSent == null || now.difference(_lastSent!) >= const Duration(seconds: 3)) {
      _lastSent = now;
      _send(true);
    }
    _idle?.cancel();
    _idle = Timer(const Duration(seconds: 4), stop);
  }

  void stop() {                              // sent, left the chat, backgrounded
    _idle?.cancel();
    if (_lastSent == null) return;
    _lastSent = null;
    _send(false);
  }

  Future<void> _send(bool isTyping) async {
    try {
      await api.post('/chats/$chatId/typing', {'isTyping': isTyping});
    } catch (_) {}                           // not worth showing or retrying
  }
}
```

**Showing.** Listen while the chat is open, after [signing in to Firebase](#sign-in-to-firebase-first). Skip your own entry. Remove a name when its document is deleted, or 6 s after its last update (the sender's app may have closed without sending `false`).

```dart
class TypingWatcher {
  TypingWatcher(String chatId, this.myPhone, this.onChanged) {
    _sub = FirebaseFirestore.instance
        .collection('chats/$chatId/typing')
        .snapshots()
        .listen(_onSnapshot, onError: (_) => _clear());
  }

  final String myPhone;
  final void Function(List<String> names) onChanged;
  late final StreamSubscription _sub;
  final _names = <String, String>{};         // phone → name
  final _timers = <String, Timer>{};

  void _onSnapshot(QuerySnapshot<Map<String, dynamic>> snap) {
    for (final change in snap.docChanges) {
      final phone = change.doc.id;
      if (phone == myPhone) continue;
      final data = change.doc.data();
      final at = (data?['updatedAt'] as Timestamp?)?.toDate();
      // The 30 s margin drops leftover entries without trusting the phone's clock too much.
      if (change.type == DocumentChangeType.removed || at == null ||
          DateTime.now().difference(at) > const Duration(seconds: 30)) {
        _remove(phone);
        continue;
      }
      _names[phone] = data?['userName'] as String? ?? phone;
      _timers[phone]?.cancel();
      _timers[phone] = Timer(const Duration(seconds: 6), () => _remove(phone));
    }
    onChanged(_names.values.toList());
  }

  void _remove(String phone) {
    _timers.remove(phone)?.cancel();
    if (_names.remove(phone) != null) onChanged(_names.values.toList());
  }

  void _clear() {
    for (final t in _timers.values) { t.cancel(); }
    _timers.clear();
    _names.clear();
    onChanged(const []);
  }

  void dispose() {                           // leaving the chat
    _sub.cancel();
    for (final t in _timers.values) { t.cancel(); }
  }
}
```

Show "typing…" in a one-to-one chat. In a group, show "Ann is typing…", "Ann and Ben are typing…" or "3 people are typing…".

---

## App notices (maintenance and update banners)

Admins switch banners on and off in the portal. Show them at the top of the chat list.

`GET /api/notices?platform=android` (or `ios`). No sign-in needed.

```json
{ "success": true, "notices": [ {
  "id": 3, "type": "maintenance_scheduled", "severity": "warning",
  "title": "Scheduled maintenance",
  "message": "ChatWBee will be under maintenance from {start} to {end}.",
  "audience": "all",
  "startsAt": "2026-12-19T22:00:00+05:30", "endsAt": "2026-12-19T23:30:00+05:30",
  "linkUrl": null, "linkLabel": null, "updatedAt": "2026-12-14T17:00:00+05:30"
} ] }
```

- **Realtime:** listen to the Firestore document `appLive/notices` (signed in as for typing and presence) and call the API again each time it changes. It holds only a counter.
- Also ask on opening the app, when it returns to the front, and about once a minute while the chat list is open, in case Firestore isn't connected. A notice that is no longer returned has been switched off: remove it.
- Replace `{start}` and `{end}` with `startsAt` and `endsAt`, formatted in the phone's time zone.
- `severity` picks the colour: `info` blue, `warning` amber, `critical` red, `success` green.
- If `linkUrl` is set, show a button labelled `linkLabel` (or "Open"). Open only `http` or `https` addresses.
- Notices have no close button: they stay until an admin switches them off.

## Replying to a status

A reply is an ordinary `text` message in the one-to-one chat with the poster (`POST /api/chats/create` with their `userId`, then send). What it answers goes **inside the encrypted payload**, so the server is unchanged:

```json
{ "text": "Lovely!", "statusReply": {
  "statusId": "…", "ownerId": "+9477…", "type": "image",
  "text": "Beach day", "thumbnail": "data:image/jpeg;base64,…" } }
```

- `text` is the status's words or caption (at most 200 characters). `thumbnail` is only for picture statuses, about 120 px on the longer side, and at most 100 000 characters.
- Show it as a quote above the reply: "Your status" when `ownerId` is you, otherwise "<name> · Status". Keep showing it after the status has expired.
- Accept only a `data:image/…` thumbnail; never load an address from it.
- Remove `statusReply` when forwarding the message.

## 14. Limits

| Item | Limit |
|---|---|
| Display name | 50 characters |
| About | 140 characters |
| Group name | 100 characters |
| Profile / group photo | 5 MB; jpeg, png, gif or webp |
| Attachment | 25 MB each |
| Multi-upload | 5 files, 100 MB total |
| Attachments per message | 10 |
| Envelope `content` | 256 KB |
| Message page | 50 by default, max 100 |
| Call history page | 30 by default, max 100 |
| Contacts per match request | 2000 |
| Prekeys per upload | 200 of each kind |
| Stored one-time prekeys | 500 per device |
| Devices per phone number | 127 |
| Emoji reaction | 32 bytes |
| Status text or caption | 700 characters |
| Live statuses per user | 30 |
| Session token | 30 days |
| Unanswered call | Ends after about 45 s |
| App PIN | 4 digits, per device |
| One-time PIN | 4 digits, 5 tries, valid 1 day by default (set by admins) |
| Creating the PIN after the one-time PIN | 15 minutes |
| Wrong PINs before a pause | 5 by default, pause 15 minutes (set by admins) |
| Auto-lock when idle | 30 minutes by default (set by admins) |
| Link QR code | Valid 10 minutes; the linked device then has 15 minutes to create its PIN |
| Recovery code | 30 characters; 5 wrong tries pause recovery for 1 hour |
| History `ciphertext` | 256 KB (base64) |
| `wrappedKey` | 512 characters (base64) |
| Keyring / backup box | 256 KB (base64) |

---

## 15. Errors

| Status | Meaning | What to do |
|---|---|---|
| `400` | Invalid input | Show `error`, or fix the request |
| `401` | Missing, expired or revoked session | Clear the session and go to sign-in |
| `401` | `code` `recovery_code_incorrect` | Show "That recovery code isn't right" with `attemptsLeft` ([§5.9](#restoring-on-a-new-phone)) |
| `403` | `code` `pin_required`, `pin_setup_required` or `one_time_pin_required` | Show the matching PIN screen ([App PIN](#app-pin)) |
| `403` | `code` `account_*` | Show the waiting / rejected screen ([Account approval](#account-approval)) |
| `403` | `code` `device_link_required` | This device is pending: show the link screen ([§4](#linking-a-new-device)) |
| `403` | Only the primary can do this (link devices, sign out other devices, change the history key) | Show `error` |
| `403` | Not a member, not an admin, or not the sender | Show `error` |
| `404` | Not found, or the phone number isn't registered | |
| `409` | `device_mismatch` / `recipients_not_ready` / `history_key_mismatch` ([§5.5](#55-handle-409-device_mismatch)), call already active, too many devices, link QR key mismatch | Depends on the endpoint |
| `410` | The call has already ended, `one_time_pin_expired`, or the link QR code expired | Dismiss the call UI, ask for a new one-time PIN, or show a new QR code |
| `429` | `code` `recovery_temporarily_blocked` | Show "Too many tries" with a countdown (`retryAfterSeconds`) |
| `503` | Calling isn't enabled on the server | Hide call buttons |
| `500` | Server error | Retry later. Sends are safe to retry with the same `messageId`. |
