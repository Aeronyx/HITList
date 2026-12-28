// HITList as a connector of a person's Claude account (round 42, brief 221): the relay as a remote MCP server.
//
//   Claude → POST /mcp → this Worker ⇄ HITList on one device (a WebSocket the device keeps open)
//
// The relay knows nothing about tasks. It signs Claude in, hands each call to HITList on one device, and hands back
// what HITList said, untouched. When no device is connected it wakes them (Apple's push, by the ring's inbox); when
// none comes, a change waits here until one does and a question is answered from the copy HITList may have left.
//
//   - Sign-in: OAuth 2.1 with this relay as its own authorization server, as Claude's client asks for it
//     (claude.com/docs/connectors/building/authentication) and MCP's 2025-11-25 authorization says. The person types a
//     code HITList shows; there is no password and no account. Only hashes of tokens and codes are kept, and the
//     Durable Object is never even handed the tokens: the Worker makes them and passes their hashes.
//   - MCP: Streamable HTTP, stateless, one JSON answer to a POST; no event stream and no session.
//   - A change is done at most once: a device does nothing before `go`, `go` is said once for a change, and one whose
//     device then fell silent is never offered again.
//
// The Worker's half (routes, forms, the page) is first; `HITListConnector`, the one Durable Object that keeps things, is
// after it. Whatever must not be raced (a code, a token) is decided there in one synchronous step.
//
// Nothing of a task, a token or a code goes in a log line: an error is logged by its name alone (`note`).

import { DurableObject } from "cloudflare:workers";
import { ICON_PNG } from "./icon.js";

const MINUTE_MS = 60_000;
const HOUR_MS = 60 * MINUTE_MS;
const DAY_MS = 24 * HOUR_MS;

const MAX_BODY = 256 * 1024;
const MAX_FORM = 16 * 1024;
/// Messages in one POST (a batch: MCP 2025-03-26 only), and how deep a message may be nested.
const MAX_BATCH = 20;
const MAX_DEPTH = 32;

/// Newest first. A version this list lacks is answered with the newest in `initialize`, and with a 400 in the header.
const VERSIONS = ["2025-11-25", "2025-06-18", "2025-03-26"];
const BATCH_VERSION = "2025-03-26";

/// Where a sign-in may send the browser back to: Claude's two hosts, over https, and an app on this computer (Claude
/// Code), on any port. Nothing else, ever: the code that makes a sign-in good travels in that address.
const CLAUDE_HOSTS = ["claude.ai", "claude.com"];
const LOOPBACK_HOSTS = ["localhost", "127.0.0.1", "[::1]"];
const MAX_REDIRECTS = 5;
const MAX_REDIRECT = 300;
const MAX_NAME = 60;

/// The code HITList shows: no 0 or O, 1, I or L, 5 or S, 8 or B, 2 or Z taken for each other, and no U.
const CODE_LETTERS = "ACDEFGHJKMNPQRTVWXY23456789";
const CODE_LENGTH = 8;
const CODE_MS = 10 * MINUTE_MS;
/// Wrong tries that end a code. There are 27^8 codes, 282 billion, so a thousand tries at one find it once in 282 million
/// times. Never a few: whoever knows the address could end every code before the person has typed it (review 224: one
/// request every two seconds did, and closed the page for an hour on top).
const WRONG_ENDS_CODE = 1_000;

/// OAuth's own code, in the browser's address on the way back: used at once, or never.
const GRANT_MS = 5 * MINUTE_MS;
const ACCESS_MS = HOUR_MS;
const REFRESH_MS = 180 * DAY_MS;
/// A refresh token used again this soon is one whose answer was lost on the way.
const LOST_ANSWER_MS = 10 * MINUTE_MS;
/// Every token and code here is 32 random bytes in base64url; anything else is refused before it is looked up.
const TOKEN_TEXT = /^[A-Za-z0-9_-]{43}$/;

const CALLS_A_MINUTE = 120;
/// How long the steps of a call may take. In all, 55 s: Claude waits 240 s for a tool, but Claude Code gives a server
/// 60 s to begin its answer (code.claude.com/docs/en/mcp, MCP_TIMEOUT), and an answer after that is never read.
const TIMES = {
  take: 2_500, // after an offer: then the next device is asked too
  come: 35_000, // for a device to come, once all were woken
  comeCopy: 12_000, // the same, for a question that the copy can answer
  comeAgain: 8_000, // the same, when none came for a call in the last two minutes (a woken iPhone is here in two or three)
  question: 25_000, // after `go`, for what only reads
  change: 45_000,
  call: 55_000,
};
/// The device that did the last change is asked first for this long: it alone surely has that change.
const LAST_CHANGE_MS = 10 * MINUTE_MS;
/// How long a wait in vain shortens the next ones: ten questions to a phone that is off shouldn't take six minutes.
const IN_VAIN_MS = 2 * MINUTE_MS;

const WAIT_MS = 3 * DAY_MS;
const MAX_WAITING = 100;
/// How a change that waited ended is kept until Claude asks again, or this long.
const ENDED_MS = 7 * DAY_MS;
const DEVICE_MS = 60 * DAY_MS;

const MAX_COPY = 400_000;
const COPY_MS = 30 * DAY_MS;
/// Claude takes about 150,000 characters of a tool's result: the copy, and what is said beside it, stay under.
const COPY_GIVEN = 140_000;
const NEWS_GIVEN = 6_000;
const NEWS_LINE = 1_500;

const PROTOCOL = 1;
const PLATFORMS = ["macOS", "iOS", "iPadOS"];
const MAX_DEVICE = 128;
const MAX_SEES = 120;
const MAX_FRAME = 3_000_000;
const MAX_SOCKETS = 64;
/// Why the relay closed a device's socket, beside the standard codes.
const CLOSED = { replaced: 4001, protocol: 4002, newKey: 4003 };

const HOW = "In HITList: Settings → Claude, then Show Code.";
const NO_TOOLS = "HITList has not told this relay its tools yet. Ask the person to open HITList on their Mac or iPhone "
  + "(Settings → Claude → Claude Account), then try again.";
const NOT_REACHED = "HITList can't be reached just now: none of the person's devices answered. Ask them to open HITList "
  + "on their Mac or iPhone, then try again.";
const PERHAPS = "HITList may have done this: it took the change and then fell silent. Look before asking again.";
const TOO_MANY = `HITList is asked too often: at most ${CALLS_A_MINUTE} calls a minute. Wait a minute, then go on.`;
const SIGNED_OUT = "HITList was disconnected from Claude just now.";
const RELAY_TROUBLE = "The relay had a problem in the middle of this. If it was a change, HITList may have done it: look "
  + "before asking again.";

// MARK: - Addresses

/// The addresses anyone may ask, by path, then method. The relay's own checks are in each: a token, a code, a form.
const OPEN = {
  "/.well-known/oauth-protected-resource": { GET: resourceMetadata },
  "/.well-known/oauth-protected-resource/mcp": { GET: resourceMetadata },
  "/.well-known/oauth-authorization-server": { GET: serverMetadata },
  "/.well-known/oauth-authorization-server/mcp": { GET: serverMetadata },
  "/icon.png": { GET: icon },
  "/oauth/register": { POST: register },
  "/oauth/authorize": { GET: authorize, POST: authorize },
  "/oauth/token": { POST: token },
  "/oauth/revoke": { POST: revoke },
};

/// The connector's answer when the address is one of its own; null for any other (the ring's, or nobody's).
export async function openRoute(request, env, url) {
  const mine = url.pathname === "/mcp" || Object.hasOwn(OPEN, url.pathname);
  if (!mine) return null;
  try {
    if (!overHTTPS(url)) return json({ error: "invalid_request", error_description: "Use https." }, 403);
    if (url.pathname === "/mcp") return await mcp(request, env, url);
    const methods = OPEN[url.pathname];
    const handler = methods[request.method === "HEAD" ? "GET" : request.method];
    if (!handler) return json({ error: "Method not allowed." }, 405, { Allow: Object.keys(methods).join(", ") });
    return await handler(request, env, url);
  } catch (error) {
    note(url.pathname, error);
    return json({ error: "server_error", error_description: "The relay had a problem." }, 500);
  }
}

/// The addresses HITList asks, each behind the inbox key (worker.js checks it before any of these runs).
const KEYED = {
  async "GET /connector/status"(request, env, url) {
    return json(await connector(env).status(url.origin));
  },

  /// A new sign-in code; the one before it is no good from now on.
  async "POST /connector/code"(request, env) {
    const code = randomCode();
    const { expiresAt } = await connector(env).keepCode(await codeHash(env, code));
    return json({ code: `${code.slice(0, 4)}-${code.slice(4)}`, expiresAt });
  },

  async "POST /connector/disconnect"(request, env) {
    await connector(env).disconnect();
    return json({ ok: true });
  },

  async "GET /connector/socket"(request, env, url) {
    if ((request.headers.get("Upgrade") || "").toLowerCase() !== "websocket") {
      return json({ error: "This address is a WebSocket." }, 426, { Upgrade: "websocket" });
    }
    const device = (url.searchParams.get("device") || "").trim();
    if (!device || device.length > MAX_DEVICE) return json({ error: "Say which device this is (device)." }, 400);
    if (!PLATFORMS.includes(url.searchParams.get("platform"))) {
      return json({ error: `Say what it runs (platform): ${PLATFORMS.join(", ")}.` }, 400);
    }
    return connector(env).fetch(request);
  },

  /// test/connector.sh only (RELAY_TEST_MODE=1): the connector's clock, its steps' times, its sweep, what it keeps.
  async "POST /__test/connector"(request, env) {
    return json(await connector(env).test(JSON.parse((await readText(request, MAX_BODY)) || "{}")));
  },
};
export const keyedRoutes = Object.fromEntries(Object.entries(KEYED).map(([name, handler]) => [name,
  (request, env, url) => (overHTTPS(url) ? handler(request, env, url) : json({ error: "Use https." }, 403))]));

function connector(env) {
  return env.CONNECTOR.get(env.CONNECTOR.idFromName("connector"));
}

/// A token or a key over plain http has been read by everyone on the way: refused, but on this computer (the tests).
function overHTTPS(url) {
  return url.protocol === "https:" || LOOPBACK_HOSTS.includes(url.hostname);
}

/// The address a person gives Claude, and so the one thing a token is good for (RFC 8707's `resource`).
function addressOf(url) {
  return `${url.origin}/mcp`;
}

function icon() {
  const bytes = Uint8Array.from(atob(ICON_PNG), (c) => c.charCodeAt(0));
  return new Response(bytes, {
    headers: { "Content-Type": "image/png", "Cache-Control": "public, max-age=86400", "X-Content-Type-Options": "nosniff" },
  });
}

// MARK: - What describes the sign-in (RFC 9728, RFC 8414)

function resourceMetadata(request, env, url) {
  return json({
    resource: addressOf(url),
    authorization_servers: [url.origin],
    bearer_methods_supported: ["header"],
    resource_name: "HITList",
  });
}

function serverMetadata(request, env, url) {
  return json({
    issuer: url.origin,
    authorization_endpoint: `${url.origin}/oauth/authorize`,
    token_endpoint: `${url.origin}/oauth/token`,
    registration_endpoint: `${url.origin}/oauth/register`,
    revocation_endpoint: `${url.origin}/oauth/revoke`,
    response_types_supported: ["code"],
    response_modes_supported: ["query"],
    grant_types_supported: ["authorization_code", "refresh_token"],
    token_endpoint_auth_methods_supported: ["none"],
    revocation_endpoint_auth_methods_supported: ["none"],
    code_challenge_methods_supported: ["S256"],
    authorization_response_iss_parameter_supported: true,
  });
}

/// 401 with the pointer Claude's client starts from. `tried`: it came with a token, and that one is no good (RFC 6750
/// has the error named only then).
function unauthorized(url, tried) {
  const why = tried ? 'error="invalid_token", error_description="Sign in again", ' : "";
  return json({ error: tried ? "invalid_token" : "unauthorized", error_description: "Sign in to HITList." }, 401, {
    "WWW-Authenticate": `Bearer ${why}resource_metadata="${url.origin}/.well-known/oauth-protected-resource/mcp"`,
  });
}

// MARK: - Registering an app (RFC 7591)

/// Claude registers itself each time a person connects it. Nothing of it is kept: the id it gets says what was
/// registered (RFC 7591, appendix A.5.2), and is read and checked again wherever it is used. So registrations take no
/// room, however many come, none pushes another out, and an id never stops being known: Claude Code and Claude's
/// desktop app go on using the first they were given, and have no way back from a server that forgot it
/// (github.com/anthropics/claude-code/issues/84614 and 72818). The id is no secret and proves nothing. One made by hand is
/// one that registering would have given; what lets an app in is the code the person types.
async function register(request) {
  const refused = (error, description, status = 400) => json({ error, error_description: description }, status);
  if (!isType(request, "application/json")) return refused("invalid_client_metadata", "Send JSON.", 415);
  const text = await readText(request, MAX_FORM);
  if (text === null) return refused("invalid_client_metadata", "The registration is too large.", 413);
  const asked = parseJSON(text);
  if (!isPlainObject(asked)) return refused("invalid_client_metadata", "The registration isn't a JSON object.");
  if (!areRedirects(asked.redirect_uris)) {
    return refused("invalid_redirect_uri",
      `HITList signs in Claude only: 1 to ${MAX_REDIRECTS} addresses at ${CLAUDE_HOSTS.join(" or ")}, or on this computer.`);
  }
  const name = appName(asked.client_name);
  return json({
    client_id: base64url(utf8(JSON.stringify([name, asked.redirect_uris, randomToken(6)]))),
    client_id_issued_at: Math.floor(Date.now() / 1000),
    client_name: name,
    redirect_uris: asked.redirect_uris,
    grant_types: ["authorization_code", "refresh_token"],
    response_types: ["code"],
    token_endpoint_auth_method: "none",
  }, 201);
}

/// What an id says (`register`): `{id, name, redirects}`, or null when it isn't one. An id lives as long as the app that
/// holds it, so the way it is read may only ever gain a form, never lose this one.
function readClient(id) {
  if (typeof id !== "string" || id.length > 3_000 || !/^[A-Za-z0-9_-]+$/.test(id)) return null;
  const said = parseJSON(textOf(base64urlBytes(id)));
  if (!Array.isArray(said) || typeof said[0] !== "string" || said[0] !== appName(said[0]) || !areRedirects(said[1])) return null;
  return { id, name: said[0], redirects: said[1] };
}

/// An app's own name, for the page and for HITList's list: no control or direction characters, one line, not long.
function appName(value) {
  const line = String(typeof value === "string" ? value : "").replace(/[\p{C}\s]+/gu, " ").trim();
  return [...line].slice(0, MAX_NAME).join("").trim() || "An app with no name";
}

function areRedirects(value) {
  return Array.isArray(value) && value.length > 0 && value.length <= MAX_REDIRECTS && value.every(isRedirect);
}

/// An address a sign-in may go back to (CLAUDE_HOSTS, LOOPBACK_HOSTS), written exactly as a browser would write it: what
/// two readers could take for two hosts ("https://claude.ai\@elsewhere", a tab, a dot at the end) is none.
function isRedirect(value) {
  if (typeof value !== "string" || value.length > MAX_REDIRECT) return false;
  let url;
  try {
    url = new URL(value);
  } catch {
    return false;
  }
  if (url.href !== value || url.username || url.password || value.includes("#")) return false;
  return (url.protocol === "https:" && CLAUDE_HOSTS.includes(url.host)) || isLoopback(url);
}

function isLoopback(url) {
  return url.protocol === "http:" && LOOPBACK_HOSTS.includes(url.hostname);
}

/// The address asked for is one that was registered: the same text, or on this computer the same but for the port
/// (RFC 8252, 7.3: Claude Code takes a free one each time).
function isRegistered(redirect, redirects) {
  if (!isRedirect(redirect)) return false;
  const withoutPort = (value) => {
    const url = new URL(value);
    if (isLoopback(url)) url.port = "";
    return url.href;
  };
  return redirects.some((one) => withoutPort(one) === withoutPort(redirect));
}

// MARK: - The page where the person types the code

/// `GET` shows the page; `POST`, to the same address (what the app asked stays in it, the code only in the body), tries
/// the code. A request whose app or way back is wrong gets a page and is never sent anywhere; any other fault goes back
/// to the app, as OAuth asks.
async function authorize(request, env, url) {
  const asked = url.searchParams;
  const once = (name) => (asked.getAll(name).length === 1 ? asked.get(name) : null);
  const client = url.search.length <= 8_000 ? readClient(once("client_id")) : null;
  const redirect = once("redirect_uri");
  if (!client || !isRegistered(redirect, client.redirects)) {
    return page("This sign-in can't go on", `<p>The relay doesn't know the app that sent you here, or the place it wants
      you sent back to. Nothing was connected.</p><p>In Claude, remove HITList from your connectors, then add it again.</p>`, 400);
  }
  const back = (answer) => goingBack(redirect, { ...answer, state: once("state"), iss: url.origin });
  const refused = (error, description) => new Response(null, {
    status: 302,
    headers: { Location: back({ error, error_description: description }), "Cache-Control": "no-store", "Referrer-Policy": "no-referrer" },
  });
  if (["response_type", "state", "code_challenge", "code_challenge_method", "resource"].some((name) => asked.getAll(name).length > 1)) {
    return refused("invalid_request", "A parameter came twice.");
  }
  if (once("response_type") !== "code") return refused("unsupported_response_type", "Only response_type=code.");
  const challenge = once("code_challenge");
  if (!TOKEN_TEXT.test(challenge || "") || once("code_challenge_method") !== "S256") {
    return refused("invalid_request", "PKCE with S256 is needed.");
  }
  if (!isResource(once("resource"), url)) return refused("invalid_target", `This relay is ${addressOf(url)} only.`);

  const show = (problem, status) => signInPage(client.name, redirect, { problem, status });
  if (request.method !== "POST") return show("", 200);
  // Another site's form can do no more here than anyone can (it has no code), but it has no business here either.
  const from = request.headers.get("Sec-Fetch-Site");
  if (from !== null && from !== "same-origin") return show("That came from another page. Type the code here.", 403);
  const form = await readForm(request);
  const typed = form.values ? plainCode(form.values.code) : null;
  if (!typed) return show("The code is eight letters and numbers, like K7MP-2QXW.", 400);
  const grant = randomToken(32);
  const tried = await connector(env).signIn({
    typed: await codeHash(env, typed), grant: await fingerprint(grant),
    client: client.id, name: client.name, redirect, challenge, resource: addressOf(url),
  });
  if (!tried.ok) return show("That code isn't right, or it has run out. Try again, or show a new one in HITList.", 400);
  // Not a redirect of the form: Chrome holds a form's whole way on to the page's `form-action`, and Claude's own address
  // sends its desktop app on to claude://. It would drop that in silence, the code spent and the page unchanged (seen in
  // brief 221, and github.com/PrefectHQ/fastmcp/issues/3369). This page's refresh is a step of its own, and its link is
  // there should the browser not take it.
  const target = escapeHTML(back({ code: grant }));
  return page("That's the right code", `<p>Taking you back to ${escapeHTML(placeOf(redirect))}…</p>
    <p class="quiet">Nothing happens? <a href="${target}">Go back yourself</a>.</p>`, 200,
    `<meta http-equiv="refresh" content="0;url=${target}">`);
}

/// The way back with the answer added; what the address already asked stays as it was written.
function goingBack(redirect, answer) {
  const said = new URLSearchParams(Object.entries(answer).filter(([, value]) => value !== null));
  return `${redirect}${redirect.includes("?") ? "&" : "?"}${said}`;
}

function placeOf(redirect) {
  const url = new URL(redirect);
  return isLoopback(url) ? `this computer (${url.host})` : url.host;
}

function signInPage(name, redirect, { problem, status }) {
  const here = isLoopback(new URL(redirect));
  const who = `<b>“${escapeHTML(name)}”</b> asks to read and change your tasks. It goes back to
    <b>${escapeHTML(placeOf(redirect))}</b>.`;
  return page("Connect HITList", `<p>${who}</p>
    ${here ? `<p class="care">That is how Claude Code signs in, but any program on this computer could ask this way. Go on
      only if you started it yourself, just now.</p>` : ""}
    <form method="post">
      <label for="code">The code HITList shows</label>
      <input id="code" name="code" type="text" required autofocus maxlength="24" placeholder="K7MP-2QXW"
        autocomplete="one-time-code" autocapitalize="characters" autocorrect="off" spellcheck="false"${problem ? ' aria-describedby="problem" aria-invalid="true"' : ""}>
      ${problem ? `<p id="problem" class="problem" role="alert">${escapeHTML(problem)}</p>` : ""}
      <p class="quiet">${HOW} It works once, for ten minutes.</p>
      <button type="submit">Connect</button>
    </form>
    <p class="quiet">${here ? "" : `You didn't just add HITList to Claude yourself? Then close this page: without the code,
      nothing happens. `}What Claude may see and do, you choose in HITList.</p>`, status);
}

/// A page in HITList's own slate: no script, nothing from anywhere else, never in a frame, never kept. There is no
/// Cross-Origin-Opener-Policy on purpose: Claude opens this in a window of its own and must hear from it at the end.
function page(title, body, status = 200, head = "") {
  const nonce = randomToken(16);
  const html = `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex"><meta name="color-scheme" content="dark"><title>${escapeHTML(title)} · HITList</title>
<link rel="icon" type="image/png" href="/icon.png">${head}
<style nonce="${nonce}">
*{box-sizing:border-box}
body{margin:0;min-height:100vh;display:grid;place-items:center;padding:32px 20px;background:#14181f;color:#e8ecf3;
  font:17px/1.5 -apple-system,BlinkMacSystemFont,"Segoe UI",system-ui,sans-serif;-webkit-text-size-adjust:100%}
main{width:100%;max-width:27rem;padding:32px 28px;background:#1b2029;border:1px solid #303948;border-radius:20px}
img{display:block;width:56px;height:56px;border-radius:13px;margin:0 0 20px}
h1{margin:0 0 12px;font-size:24px;line-height:1.25;font-weight:650;letter-spacing:-.01em}
p{margin:0 0 16px;overflow-wrap:anywhere}
p:last-child{margin-bottom:0}
b{font-weight:600}
a{color:#6c9eff}
form{margin:24px 0}
label{display:block;margin:0 0 8px;font-weight:600}
input{display:block;width:100%;height:56px;padding:0 16px;border:1px solid #303948;border-radius:12px;background:#14181f;
  color:#e8ecf3;font:600 22px/1 ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;letter-spacing:.12em;
  text-transform:uppercase}
input::placeholder{color:#9aa4b8;opacity:.45}
input:focus-visible,button:focus-visible,a:focus-visible{outline:2px solid #6c9eff;outline-offset:2px}
input+p{margin-top:12px}
button{display:block;width:100%;min-height:52px;padding:12px 20px;border:0;border-radius:12px;background:#6c9eff;
  color:#0b0e14;font-family:inherit;font-size:17px;font-weight:600;line-height:1.2;cursor:pointer}
.quiet{color:#9aa4b8;font-size:15px}
.problem{color:#ffb4a8}
.care{padding:12px 16px;border-radius:12px;background:#242b38;font-size:15px}
</style></head>
<body><main><img src="/icon.png" alt="" width="56" height="56"><h1>${escapeHTML(title)}</h1>${body}</main></body></html>`;
  return new Response(html, {
    status,
    headers: {
      "Content-Type": "text/html; charset=utf-8",
      "Cache-Control": "no-store",
      "Content-Security-Policy": `default-src 'none'; img-src 'self'; style-src 'nonce-${nonce}'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'`,
      "X-Frame-Options": "DENY",
      "X-Content-Type-Options": "nosniff",
      "Referrer-Policy": "no-referrer",
    },
  });
}

// MARK: - Tokens

/// A code for tokens, or a refresh token for new ones (RFC 6749 as OAuth 2.1 narrows it: PKCE always, a refresh token
/// used once). The tokens are made here and only their hashes go on to be kept.
async function token(request, env, url) {
  const refused = (error, description, status = 400) => json({ error, error_description: description }, status);
  const form = await readForm(request);
  if (!form.values) return refused("invalid_request", form.problem, form.status);
  const { grant_type: grant, client_id: client, resource } = form.values;
  if (!client) return refused("invalid_request", "Say which app this is (client_id).");
  // Known by its answer to Claude's client, which then registers anew.
  if (!readClient(client)) return refused("invalid_client", "This relay never gave that client_id.", 401);
  if (!isResource(resource, url)) return refused("invalid_target", `This relay is ${addressOf(url)} only.`);
  const made = { access: randomToken(32), refresh: randomToken(32) };
  const kept = {
    client, resource: addressOf(url), access: await fingerprint(made.access), refresh: await fingerprint(made.refresh),
  };
  let outcome = "ended";
  if (grant === "authorization_code") {
    const { code, code_verifier: verifier, redirect_uri: redirect } = form.values;
    if (!code || !verifier) return refused("invalid_request", "The code and its code_verifier are needed.");
    if (TOKEN_TEXT.test(code) && /^[A-Za-z0-9._~-]{43,128}$/.test(verifier)) {
      outcome = await connector(env).redeem({
        ...kept, grant: await fingerprint(code), redirect: redirect ?? null,
        challenge: base64url(new Uint8Array(await crypto.subtle.digest("SHA-256", utf8(verifier)))),
      });
    }
  } else if (grant === "refresh_token") {
    const { refresh_token: used } = form.values;
    if (!used) return refused("invalid_request", "The refresh_token is needed.");
    if (TOKEN_TEXT.test(used)) outcome = await connector(env).renew({ ...kept, used: await fingerprint(used) });
  } else {
    return refused("unsupported_grant_type", "authorization_code or refresh_token.");
  }
  // Never `invalid_grant` for haste: Claude would take itself for signed out.
  if (outcome === "busy") {
    return json({ error: "temporarily_unavailable", error_description: "Too many renewals. Wait a minute." }, 429, { "Retry-After": "60" });
  }
  // One answer for every reason: which of them it was is nobody's to learn.
  if (outcome !== "good") return refused("invalid_grant", "This code or refresh token is no longer good. Sign in again.");
  return json({
    access_token: made.access, token_type: "Bearer", expires_in: ACCESS_MS / 1000, refresh_token: made.refresh,
  });
}

/// RFC 7009: either token of a sign-in ends all of it. A token nobody knows is as good as ended.
async function revoke(request, env) {
  const form = await readForm(request);
  if (!form.values) return json({ error: "invalid_request", error_description: form.problem }, form.status);
  const given = form.values.token;
  if (!given) return json({ error: "invalid_request", error_description: "Say which token." }, 400);
  if (TOKEN_TEXT.test(given)) await connector(env).revoke(await fingerprint(given), form.values.client_id ?? null);
  return json({});
}

/// `resource` names this relay's address, or isn't there (what MCP before 2025-06-18 sends). Compared as addresses: the
/// case of the host and a slash at the end make no difference.
function isResource(value, url) {
  if (value === null || value === undefined) return true;
  try {
    const given = new URL(value);
    return !given.search && !given.hash && !given.username && !given.password
      && `${given.origin}${given.pathname.replace(/\/$/, "")}` === addressOf(url);
  } catch {
    return false;
  }
}

/// A form's fields, each at most once (RFC 6749, 3.2), or `{status, problem}`.
async function readForm(request) {
  if (!isType(request, "application/x-www-form-urlencoded")) return { status: 415, problem: "Send a form." };
  const text = await readText(request, MAX_FORM);
  if (text === null) return { status: 413, problem: "The form is too large." };
  const values = Object.create(null);
  for (const [name, value] of new URLSearchParams(text)) {
    if (name in values) return { status: 400, problem: "A parameter came twice." };
    values[name] = value;
  }
  return { values };
}

// MARK: - The code HITList shows

function randomCode() {
  let code = "";
  while (code.length < CODE_LENGTH) {
    const [byte] = crypto.getRandomValues(new Uint8Array(1));
    // Only as far as the letters go evenly, so that none comes more often than another.
    if (byte < 256 - (256 % CODE_LETTERS.length)) code += CODE_LETTERS[byte % CODE_LETTERS.length];
  }
  return code;
}

/// What was typed, in any case, with or without the dash or spaces; null when it can't be a code (that is no wrong try).
function plainCode(value) {
  const plain = String(value ?? "").toUpperCase().replace(/[^A-Z0-9]/g, "");
  return plain.length === CODE_LENGTH ? plain : null;
}

/// Eight letters could be tried out against a bare hash, so theirs is keyed with the inbox key, which is never kept
/// beside it.
async function codeHash(env, code) {
  const key = await crypto.subtle.importKey("raw", utf8(env.INBOX_KEY || "none"), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return hex(new Uint8Array(await crypto.subtle.sign("HMAC", key, utf8(code))));
}

// MARK: - MCP over Streamable HTTP

/// One POST, one JSON answer. Who asks is settled first and by the connector alone; whatever is wrong with the rest is
/// said only to an app that is signed in.
async function mcp(request, env, url) {
  // The specification asks for it against pages that reach a server on this computer; here a page has no token anyway.
  const origin = request.headers.get("Origin");
  if (origin !== null && !isKnownOrigin(origin, url)) return json(rpcError(null, -32600, "This Origin may not ask."), 403);
  const authorization = request.headers.get("Authorization") || "";
  const given = /^Bearer\s+(\S+)\s*$/i.exec(authorization);
  if (!given || !TOKEN_TEXT.test(given[1])) return unauthorized(url, Boolean(authorization));
  const asked = { token: await fingerprint(given[1]), resource: addressOf(url) };
  if (request.method !== "POST") {
    if (!(await connector(env).isSignedIn(asked))) return unauthorized(url, true);
    return json(rpcError(null, -32000, "Method not allowed: send each message as a POST."), 405, { Allow: "POST" });
  }
  const read = await readMessages(request);
  let answer;
  try {
    answer = await connector(env).answer({ ...asked, ...read, origin: url.origin });
  } catch (error) {
    // The object went in the middle (a deploy, a restart). A change may have been given to a device: say so.
    note("/mcp", error);
    const message = read.messages && !read.batch ? read.messages[0] : null;
    if (message && message.method === "tools/call" && isID(message.id)) return json(toolResult(message.id, [RELAY_TROUBLE], true));
    return json(rpcError(null, -32603, "The relay had a problem."), 500);
  }
  if (answer.status === 401) return unauthorized(url, true);
  if (answer.status === 202) return new Response(null, { status: 202, headers: { "Cache-Control": "no-store" } });
  return json(answer.body, answer.status);
}

/// The body as messages (`{messages, batch}`), or why it can't be one (`{refused: {status, body}}`).
async function readMessages(request) {
  const refused = (status, code, message) => ({ refused: { status, body: rpcError(null, code, message) } });
  if (!isType(request, "application/json")) return refused(415, -32600, "Send JSON (Content-Type: application/json).");
  const text = await readText(request, MAX_BODY);
  if (text === null) return refused(413, -32600, "The message is over 256 KB.");
  const body = parseJSON(text);
  if (body === undefined) return refused(400, -32700, "Parse error: not JSON.");
  if (!isShallow(body, MAX_DEPTH)) return refused(400, -32600, "The message is nested too deep.");
  const version = request.headers.get("MCP-Protocol-Version");
  const opening = isPlainObject(body) && body.method === "initialize";
  // -32000, as the official SDK's servers answer it: a client that speaks 2026-07-28 first tells by that code that this
  // server is of the older kind, and begins again with `initialize`. One of its own codes would send it the wrong way.
  if (version !== null && !VERSIONS.includes(version) && !opening) {
    return refused(400, -32000, `Bad Request: Unsupported protocol version (supported versions: ${VERSIONS.join(", ")})`);
  }
  if (!Array.isArray(body)) return { messages: [body], batch: false };
  if (version !== null && version !== BATCH_VERSION) return refused(400, -32600, "Send one message at a time.");
  if (!body.length || body.length > MAX_BATCH) return refused(400, -32600, `A batch is 1 to ${MAX_BATCH} messages.`);
  return { messages: body, batch: true };
}

/// Claude's own pages, this relay's, or a tool on this computer. Claude's servers send none.
function isKnownOrigin(value, url) {
  let origin;
  try {
    origin = new URL(value);
  } catch {
    return false;
  }
  if (origin.origin === url.origin || LOOPBACK_HOSTS.includes(origin.hostname)) return true;
  return origin.protocol === "https:"
    && [...CLAUDE_HOSTS, "anthropic.com"].some((host) => origin.hostname === host || origin.hostname.endsWith(`.${host}`));
}

function rpcResult(id, result) {
  return { jsonrpc: "2.0", id, result };
}

function rpcError(id, code, message) {
  return { jsonrpc: "2.0", id, error: { code, message } };
}

function toolResult(id, texts, isError) {
  return rpcResult(id, { content: texts.map((text) => ({ type: "text", text })), isError });
}

/// An id as MCP has it: a string or a whole number, never null.
function isID(value) {
  return typeof value === "string" || Number.isInteger(value);
}

// MARK: - The connector

/// Something a wait may be waiting for has happened: every wait looks again whether it was its own.
class Stir {
  constructor() {
    this.sleepers = new Set();
  }

  fire() {
    for (const wake of [...this.sleepers]) wake();
  }

  /// Until the next `fire`, `ms` at the most.
  next(ms) {
    return new Promise((resolve) => {
      const wake = () => {
        clearTimeout(timer);
        this.sleepers.delete(wake);
        resolve();
      };
      const timer = setTimeout(wake, ms);
      this.sleepers.add(wake);
    });
  }
}

/// The one object that keeps things: who is signed in, the devices' sockets, the tools HITList gave, what waits, the
/// copy. Between calls it leaves memory (WebSocket hibernation) while the sockets stay open, so nothing that must last
/// is only in a field here: it is in SQLite, or in the socket's own attachment.
export class HITListConnector extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.env = env;
    this.sql = ctx.storage.sql;
    this.sql.exec("CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID");
    // A sign-in of an app; there is one for each time a person typed a code.
    this.sql.exec(`CREATE TABLE IF NOT EXISTS apps (
      id TEXT PRIMARY KEY,
      client TEXT NOT NULL,
      name TEXT NOT NULL,
      resource TEXT NOT NULL,
      since INTEGER NOT NULL,
      last_used_at INTEGER) WITHOUT ROWID`);
    // Hashes only. kind: "grant" (OAuth's code; `data` is what it was asked with), "access", "refresh". `generation`
    // counts a sign-in's renewals; `used_at`, when a grant or a refresh token was used.
    this.sql.exec(`CREATE TABLE IF NOT EXISTS tokens (
      hash TEXT PRIMARY KEY,
      kind TEXT NOT NULL,
      app TEXT NOT NULL,
      generation INTEGER NOT NULL,
      expires_at INTEGER NOT NULL,
      used_at INTEGER,
      data TEXT) WITHOUT ROWID`);
    // Changes only: a question is never kept. state: "waiting" (for a device), "going" (one was told `go`), "perhaps" (and
    // fell silent), "done", "dropped" (nobody came in time). `told`: Claude has heard how it ended.
    this.sql.exec(`CREATE TABLE IF NOT EXISTS calls (
      seq INTEGER PRIMARY KEY AUTOINCREMENT,
      id TEXT NOT NULL UNIQUE,
      app TEXT NOT NULL,
      tool TEXT NOT NULL,
      arguments TEXT NOT NULL,
      asked_at INTEGER NOT NULL,
      state TEXT NOT NULL,
      device TEXT,
      ended_at INTEGER,
      text TEXT,
      is_error INTEGER,
      told INTEGER NOT NULL DEFAULT 0)`);
    this.sql.exec(`CREATE TABLE IF NOT EXISTS devices (
      device TEXT PRIMARY KEY,
      platform TEXT NOT NULL,
      app TEXT,
      sees TEXT,
      last_seen_at INTEGER NOT NULL) WITHOUT ROWID`);
    this.sql.exec(`CREATE TABLE IF NOT EXISTS copy (
      id INTEGER PRIMARY KEY CHECK (id = 1),
      as_of TEXT NOT NULL,
      as_of_ms INTEGER NOT NULL,
      text TEXT NOT NULL)`);
    // Answered by the runtime itself: a device's ping never wakes this object.
    ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair("ping", "pong"));

    this.calls = new Map(); // the calls being handed to a device now, by id
    this.stir = new Stir();
    this.draining = false;
    this.minutes = new Map(); // app → {since, count}: a loop never lets this object rest, so memory is enough
    this.wrong = 0; // wrong tries at the code HITList shows, in memory for the same reason
    this.definitions = this.getMeta("definitions", null);
    this.lastChange = this.getMeta("lastChange", null);
    this.testing = env.RELAY_TEST_MODE === "1";
    this.testOffset = this.testing ? this.getMeta("testOffset", 0) : 0;
    this.times = { ...TIMES, ...(this.testing ? this.getMeta("testTimes", {}) : {}) };
    if (this.testing) this.setMeta("testBirths", this.getMeta("testBirths", 0) + 1);

    // This object went while a device was doing a change: whether it was done, nobody here knows any more. It is never
    // offered again; its device may still say (`late`).
    this.sql.exec("UPDATE calls SET state = 'perhaps', ended_at = ?, told = 0 WHERE state = 'going'", this.now());
    ctx.blockConcurrencyWhile(() => this.meetKey());
  }

  /// The clock: the real one, moved only by the tests.
  now() {
    return Date.now() + this.testOffset;
  }

  getMeta(key, fallback) {
    const row = this.sql.exec("SELECT value FROM meta WHERE key = ?", key).toArray()[0];
    return row ? JSON.parse(row.value) : fallback;
  }

  setMeta(key, value) {
    this.sql.exec("INSERT INTO meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
      key, JSON.stringify(value));
  }

  deleteMeta(key) {
    this.sql.exec("DELETE FROM meta WHERE key = ?", key);
  }

  /// The inbox key lets a device in, and with it anyone could have shown themselves a code. So a new key (the old one
  /// may be in other hands) ends what the old one vouched for: every sign-in, and every socket opened with it.
  async meetKey() {
    this.key = (await fingerprint(`HITList connector ${this.env.INBOX_KEY || ""}`)).slice(0, 32);
    const before = this.getMeta("key", null);
    if (before === this.key) return;
    this.setMeta("key", this.key);
    if (before === null) return;
    this.endEverything();
    for (const ws of this.ctx.getWebSockets()) this.close(ws, CLOSED.newKey, "The inbox key is a new one.");
  }

  // MARK: Signing in

  keepCode(hash) {
    const expiresAt = this.now() + CODE_MS;
    this.setMeta("code", { hash, expiresAt });
    this.wrong = 0;
    return { expiresAt: iso(expiresAt) };
  }

  /// The code typed on the page, and with it what the app asked. One synchronous step: however many tries come at once,
  /// each is counted, and a code is good for one sign-in. A wrong one is answered alike, and as fast, whether HITList shows
  /// a code or not, and writes nothing: a stranger can send any number.
  async signIn({ typed, grant, client, name, redirect, challenge, resource }) {
    const now = this.now();
    const kept = this.getMeta("code", null);
    const code = kept && kept.expiresAt > now ? kept : null;
    if (!isSame(typed, code ? code.hash : "0".repeat(64)) || !this.isUnused(code, challenge)) {
      this.wrong += 1;
      if (code && this.wrong >= WRONG_ENDS_CODE) this.deleteMeta("code");
      return { ok: false };
    }
    this.setMeta("code", { ...code, expiresAt: Math.min(code.expiresAt, now + MINUTE_MS), usedBy: challenge, grant });
    this.sql.exec("INSERT INTO tokens (hash, kind, app, generation, expires_at, data) VALUES (?, 'grant', ?, 0, ?, ?)",
      grant, randomToken(12), now + GRANT_MS, JSON.stringify({ client, name, redirect, challenge, resource }));
    await this.arm();
    return { ok: true };
  }

  /// Whether a code is still to be used. For a minute that holds for the sign-in that used it, too (its PKCE challenge says
  /// that it is the same), as long as the app hasn't: Connect pressed twice sends the form twice, and the browser throws the
  /// first answer away. What that one gave is taken back here, so one sign-in comes of a code. (Review 224: in Chrome and
  /// Safari alike the person had typed the right code and read that it isn't right.)
  isUnused(code, challenge) {
    if (!code.usedBy) return true;
    return code.usedBy === challenge && this.sql.exec(
      "DELETE FROM tokens WHERE hash = ? AND kind = 'grant' AND used_at IS NULL RETURNING hash", code.grant).toArray().length > 0;
  }

  /// OAuth's code for a sign-in's first tokens. Used once: a second time means that somebody else has it too, and ends
  /// the sign-in it gave (RFC 6749, 4.1.2). Synchronous, so of two that come together one is the second. "good", or "ended".
  redeem({ grant, client, redirect, challenge, resource, access, refresh }) {
    const now = this.now();
    const row = this.sql.exec("SELECT * FROM tokens WHERE hash = ? AND kind = 'grant'", grant).toArray()[0];
    if (!row) return "ended";
    if (row.used_at !== null) {
      this.signOut(row.app);
      return "ended";
    }
    const asked = JSON.parse(row.data);
    if (row.expires_at <= now || asked.client !== client || asked.resource !== resource
        || (redirect !== null && asked.redirect !== redirect) || !isSame(challenge, asked.challenge)) return "ended";
    this.sql.exec("UPDATE tokens SET used_at = ?, expires_at = ?, data = NULL WHERE hash = ?", now, now + DAY_MS, grant);
    this.sql.exec("INSERT INTO apps (id, client, name, resource, since, last_used_at) VALUES (?, ?, ?, ?, ?, ?)",
      row.app, client, asked.name, resource, now, now);
    this.issue(row.app, 1, access, refresh, now);
    return "good";
  }

  /// A refresh token for new tokens ("good"), used once. Again within LOST_ANSWER_MS it is taken for one whose answer was
  /// lost on the way, and gives new ones too, so two or more may come of one renewal; but only one of them goes on. When
  /// a second is used, or an old one later than that, two hold this sign-in, and it ends for both (OAuth 2.1, 4.3.1): the
  /// person signs in again, and whoever else had it is out.
  renew({ used, client, resource, access, refresh }) {
    const now = this.now();
    const row = this.sql.exec(
      `SELECT t.*, a.client, a.resource FROM tokens t JOIN apps a ON a.id = t.app
       WHERE t.hash = ? AND t.kind = 'refresh'`, used).toArray()[0];
    if (!row || row.client !== client || row.resource !== resource || row.expires_at <= now) return "ended";
    const newest = this.sql.exec(
      "SELECT MAX(generation) AS n FROM tokens WHERE app = ? AND kind = 'refresh' AND used_at IS NOT NULL", row.app).one().n ?? 0;
    const lostAnswer = row.used_at !== null && newest === row.generation && now - row.used_at <= LOST_ANSWER_MS;
    if (row.used_at === null ? newest >= row.generation : !lostAnswer) {
      this.signOut(row.app);
      return "ended";
    }
    if (this.isTooOften(`renewals of ${row.app}`)) return "busy";
    this.sql.exec("UPDATE tokens SET used_at = COALESCE(used_at, ?) WHERE hash = ?", now, used);
    this.sql.exec("UPDATE apps SET last_used_at = ? WHERE id = ?", now, row.app);
    this.issue(row.app, row.generation + 1, access, refresh, now);
    return "good";
  }

  issue(app, generation, access, refresh, now) {
    this.sql.exec(
      `INSERT INTO tokens (hash, kind, app, generation, expires_at)
       VALUES (?, 'access', ?, ?, ?), (?, 'refresh', ?, ?, ?)`,
      access, app, generation, now + ACCESS_MS, refresh, app, generation, now + REFRESH_MS);
  }

  revoke(hash, client) {
    const row = this.sql.exec(
      `SELECT t.app, a.client FROM tokens t JOIN apps a ON a.id = t.app
       WHERE t.hash = ? AND t.kind IN ('access', 'refresh')`, hash).toArray()[0];
    if (row && (client === null || row.client === client)) this.signOut(row.app);
  }

  /// One sign-in ends: its tokens, and whatever it asked that no device has done yet.
  signOut(app) {
    for (const table of ["tokens", "calls"]) this.sql.exec(`DELETE FROM ${table} WHERE app = ?`, app);
    this.sql.exec("DELETE FROM apps WHERE id = ?", app);
    this.endCalls((call) => call.app === app);
  }

  /// HITList's "Disconnect": every app out, and what waits and the copy gone.
  async disconnect() {
    this.endEverything();
    await this.arm();
  }

  endEverything() {
    for (const table of ["tokens", "apps", "calls", "copy"]) this.sql.exec(`DELETE FROM ${table}`);
    this.deleteMeta("code");
    this.endCalls(() => true);
  }

  endCalls(which) {
    for (const call of this.calls.values()) if (which(call)) call.outcome = { over: true };
    this.stir.fire();
  }

  /// The sign-in an access token belongs to, if it is still good and was given for this very address; null otherwise.
  appOf({ token: hash, resource }) {
    const now = this.now();
    const row = this.sql.exec(
      `SELECT t.app, t.expires_at, a.resource, a.last_used_at FROM tokens t JOIN apps a ON a.id = t.app
       WHERE t.hash = ? AND t.kind = 'access'`, hash).toArray()[0];
    if (!row || row.expires_at <= now || row.resource !== resource) return null;
    // To the minute is near enough, and saves a write for each call.
    if (now - (row.last_used_at ?? 0) >= MINUTE_MS) this.sql.exec("UPDATE apps SET last_used_at = ? WHERE id = ?", now, row.app);
    return row.app;
  }

  isSignedIn(asked) {
    return this.appOf(asked) !== null;
  }

  /// More than CALLS_A_MINUTE of one thing: an app's calls, or its renewals (each writes, and a day's writes are counted).
  isTooOften(what) {
    const now = this.now();
    const minute = this.minutes.get(what);
    if (!minute || now - minute.since >= MINUTE_MS || now < minute.since) {
      this.minutes.set(what, { since: now, count: 1 });
      return false;
    }
    minute.count += 1;
    return minute.count > CALLS_A_MINUTE;
  }

  // MARK: Answering Claude

  /// A POST to /mcp, read by the Worker: `{status, body}`, or a bare 401 or 202.
  async answer({ token: hash, resource, origin, messages, batch, refused }) {
    const app = this.appOf({ token: hash, resource });
    if (!app) return { status: 401 };
    if (refused) return refused;
    const replies = (await Promise.all(messages.map((message) => this.reply(app, message, origin)))).filter(Boolean);
    if (!replies.length) return { status: 202 };
    if (batch) return { status: 200, body: replies };
    const [reply] = replies;
    return { status: reply.error && reply.error.code === -32600 ? 400 : 200, body: reply };
  }

  /// The answer to one JSON-RPC message; null when it needs none (a notification, or an answer to something this never
  /// asks).
  async reply(app, message, origin) {
    if (!isPlainObject(message) || message.jsonrpc !== "2.0") return rpcError(null, -32600, "Not a JSON-RPC 2.0 message.");
    const { id, method } = message;
    if (typeof method !== "string") {
      if (id !== undefined && ("result" in message || "error" in message)) return null;
      return rpcError(isID(id) ? id : null, -32600, "A message needs a method.");
    }
    if (id === undefined) return null;
    if (!isID(id)) return rpcError(null, -32600, "A request's id is a string or a whole number.");
    const params = message.params ?? {};
    if (!isPlainObject(params)) return rpcError(id, -32602, "params must be an object.");
    if (this.isTooOften(app)) return method === "tools/call" ? toolResult(id, [TOO_MANY], true) : rpcError(id, -32000, TOO_MANY);
    switch (method) {
      case "initialize":
        return rpcResult(id, this.welcomeClaude(params, origin));
      case "ping":
        return rpcResult(id, {});
      case "tools/list":
        if (params.cursor !== undefined && params.cursor !== null) return rpcError(id, -32602, "There is one page of tools.");
        return this.definitions ? rpcResult(id, { tools: this.definitions.tools }) : rpcError(id, -32000, NO_TOOLS);
      case "tools/call":
        return this.callTool(app, id, params);
      default:
        return rpcError(id, -32601, `Method not found: ${method.slice(0, 128)}`);
    }
  }

  welcomeClaude(params, origin) {
    const version = VERSIONS.includes(params.protocolVersion) ? params.protocolVersion : VERSIONS[0];
    return {
      protocolVersion: version,
      capabilities: { tools: { listChanged: false } },
      serverInfo: {
        name: "hitlist", title: "HITList", version: (this.definitions && this.definitions.app) || "1",
        icons: [{ src: `${origin}/icon.png`, mimeType: "image/png", sizes: ["128x128"] }],
      },
      ...(this.definitions && this.definitions.instructions ? { instructions: this.definitions.instructions } : {}),
    };
  }

  async callTool(app, id, params) {
    if (!this.definitions) return rpcError(id, -32000, NO_TOOLS);
    const tool = this.definitions.tools.find((one) => one.name === params.name);
    if (!tool) return rpcError(id, -32602, `Unknown tool: ${String(params.name).slice(0, 128)}`);
    const given = params.arguments ?? {};
    if (!isPlainObject(given)) return rpcError(id, -32602, "arguments must be an object.");
    const call = {
      id: randomToken(12), app, tool: tool.name, arguments: given, askedAt: this.now(),
      readOnly: isPlainObject(tool.annotations) && tool.annotations.readOnlyHint === true,
    };
    this.dropOld();
    const outcome = await this.hand(call, Date.now() + this.times.call, true);
    if (outcome && outcome.over) {
      return toolResult(id, [call.given.size && !call.readOnly ? `${SIGNED_OUT} ${PERHAPS}` : SIGNED_OUT], true);
    }
    const said = outcome ? { text: outcome.text, isError: outcome.isError } : await this.withoutDevice(call);
    const news = this.newsFor(app);
    return toolResult(id, news ? [said.text, news] : [said.text], said.isError);
  }

  /// What Claude hears when no device gave an answer.
  async withoutDevice(call) {
    if (call.given.size && !call.readOnly) return { text: PERHAPS, isError: true };
    if (call.readOnly) return this.fromCopy() || { text: NOT_REACHED, isError: true };
    if (this.waiting() >= MAX_WAITING) {
      return { text: `HITList can't be reached just now, and ${MAX_WAITING} changes wait for it already, so this one was not `
        + "kept and will not be done. Ask the person to open HITList on their Mac or iPhone first.", isError: true };
    }
    this.sql.exec("INSERT INTO calls (id, app, tool, arguments, asked_at, state) VALUES (?, ?, ?, ?, ?, 'waiting')",
      call.id, call.app, call.tool, JSON.stringify(call.arguments), call.askedAt);
    await this.arm();
    this.drain(); // should a device have come as this gave up
    const waiting = this.waiting();
    return { text: "HITList can't be reached just now, so this change has not been done yet. It waits, and is done when "
      + `HITList next comes on one of the person's devices, until ${short(call.askedAt + WAIT_MS)}; then it is dropped. Don't `
      + `ask for it again: how it ended comes with a later answer.${waiting > 1 ? ` ${waiting} changes wait now.` : ""}`, isError: false };
  }

  hasCopy() {
    return this.sql.exec("SELECT 1 FROM copy").toArray().length > 0;
  }

  /// The copy HITList left, when the person asked for one to be kept.
  fromCopy() {
    const copy = this.sql.exec("SELECT as_of, text FROM copy").toArray()[0];
    if (!copy) return null;
    const given = cut(copy.text, COPY_GIVEN);
    const lines = [`HITList could not be asked just now. This is the copy of the tasks it left here at ${copy.as_of}; what `
      + "has changed since is not in it, and it is not an answer to the question itself.", "", given];
    if (given.length < copy.text.length) {
      lines.push("", `(The copy is cut here: ${given.length} of its ${copy.text.length} characters.)`);
    }
    return { text: lines.join("\n"), isError: false };
  }

  /// How changes that could not be answered at once have ended since, for the app that asked them: once.
  newsFor(app) {
    const rows = this.sql.exec(
      `SELECT * FROM calls WHERE app = ? AND told = 0 AND state IN ('done', 'perhaps', 'dropped')
       ORDER BY asked_at, seq LIMIT ?`, app, MAX_WAITING).toArray();
    const lines = [];
    let room = NEWS_GIVEN;
    for (const row of rows) {
      const what = `- ${row.tool}, asked at ${short(row.asked_at)}`;
      const asked = `It was asked: ${cut(row.arguments, NEWS_LINE)}`;
      const line = row.state === "done"
        ? `${what}: ${row.is_error ? "HITList could not do it" : "done"}, ${short(row.ended_at)}. It said: ${cut(row.text, NEWS_LINE)}`
        : row.state === "perhaps" ? `${what}: ${PERHAPS} ${asked}`
          : `${what}: not done, and dropped: HITList came on no device within three days. ${asked}`;
      if (lines.length && line.length > room) break;
      lines.push(line);
      room -= line.length;
      // A device that fell silent may still say how it went (`late`); everything else has been said.
      if (row.state === "perhaps") this.sql.exec("UPDATE calls SET told = 1 WHERE seq = ?", row.seq);
      else this.sql.exec("DELETE FROM calls WHERE seq = ?", row.seq);
    }
    return lines.length ? `Changes asked earlier have ended since:\n${lines.join("\n")}` : null;
  }

  // MARK: Handing a call to a device

  /// Offers a call to one device after another, in `ready`'s order, until one takes it; tells that one `go`; and gives back
  /// what it answered (null: nobody did). An offer stands while the next device is asked too, so a slow one may still
  /// take it, as long as no other has: `go` is said to one device at a time, and for a change once, ever.
  ///
  /// `patient`: a call Claude waits for. It lets what waits go first, wakes the devices when none is there, and waits
  /// for one to come. What waits itself (`drain`) only asks who is there.
  async hand(call, end, patient) {
    Object.assign(call, {
      asked: new Map(), // sockets it is on offer to, by their id
      spent: new Set(), // sockets that are of no more use to it
      passed: new Map(), // sockets that let what waits pass, and when: of no use to it until they are heard again
      given: new Set(), // devices that were told `go`
      taker: null, outcome: null,
    });
    this.calls.set(call.id, call);
    const isFresh = (socket) => !call.asked.has(socket.id) && !call.spent.has(socket.id)
      && !(this.heardAt(socket) <= call.passed.get(socket.id));
    const isSettled = () => call.outcome || call.taker;
    let comeBy = null;
    try {
      while (!call.outcome && Date.now() < end) {
        if (patient) await this.letWaitingGoFirst(call, end);
        if (call.outcome) break;
        const next = this.ready().find(isFresh);
        if (next) {
          call.asked.set(next.id, next);
          if (!this.send(next.ws, { type: "offer", id: call.id, tool: call.tool, arguments: call.arguments,
            askedAt: iso(call.askedAt), readOnly: call.readOnly })) continue;
          await this.until(() => isSettled() || !this.isOpen(next.id), Math.min(end, Date.now() + this.times.take));
          if (!isSettled()) this.write(next, { silentAt: this.now() });
        } else if (patient) {
          if (comeBy === null) {
            const inVain = this.now() - this.getMeta("inVain", 0) < IN_VAIN_MS;
            comeBy = Date.now() + (inVain ? this.times.comeAgain : call.readOnly && this.hasCopy() ? this.times.comeCopy : this.times.come);
            this.wakeDevices(call);
          }
          await this.until(() => isSettled() || this.ready().some(isFresh), Math.min(end, comeBy));
        }
        if (call.outcome) break;
        if (call.taker) {
          await this.give(call, end);
          if (call.given.size && !call.readOnly) break;
        } else if (!next && !this.ready().some(isFresh)) {
          if (patient) this.setMeta("inVain", this.now());
          break;
        }
      }
    } finally {
      this.withdraw(call);
      this.calls.delete(call.id);
      this.stir.fire(); // whoever waits on its behalf (`wakeDevices`) needn't any more, and this object may rest
    }
    return call.outcome;
  }

  /// The taker gets the call and nobody else has it any more. Then its answer, or its silence.
  async give(call, end) {
    const taker = call.taker;
    call.taker = null;
    call.asked.delete(taker.id);
    call.spent.add(taker.id);
    this.withdraw(call);
    if (!call.readOnly && !this.isGoing(call, taker.device)) {
      this.send(taker.ws, { type: "gone", id: call.id });
      call.outcome = { over: true };
      return;
    }
    call.given.add(taker.device);
    if (!this.send(taker.ws, { type: "go", id: call.id })) {
      // Its socket had closed: `go` was never said, so another may have it.
      call.given.delete(taker.device);
      if (call.waited) this.sql.exec("UPDATE calls SET state = 'waiting', device = NULL WHERE seq = ?", call.seq);
      else if (!call.readOnly) this.sql.exec("DELETE FROM calls WHERE seq = ?", call.seq);
      return;
    }
    if (!call.readOnly) {
      this.lastChange = { device: taker.device, at: this.now() };
      this.setMeta("lastChange", this.lastChange);
    }
    const limit = Date.now() + (call.readOnly ? this.times.question : this.times.change);
    // A question whose socket closes is asked elsewhere at once. A change is only waited for: its device may have done it,
    // and may come back on another socket to say so.
    await this.until(() => call.outcome || (call.readOnly && !this.isOpen(taker.id)), Math.min(end, limit));
    if (!call.outcome) {
      this.write(taker, { silentAt: this.now() });
      if (call.readOnly) this.send(taker.ws, { type: "gone", id: call.id });
    }
    if (!call.readOnly && !call.waited) {
      if (call.outcome) this.sql.exec("DELETE FROM calls WHERE seq = ?", call.seq);
      else this.sql.exec("UPDATE calls SET state = 'perhaps', ended_at = ?, told = 1 WHERE seq = ?", this.now(), call.seq);
    }
  }

  /// A change is written down as given before `go` is said: if this object goes in between, it is never offered again.
  /// False when there is nothing to give any more: what waited was dropped or its app signed out while it was on offer.
  isGoing(call, device) {
    if (call.waited) {
      return this.sql.exec("UPDATE calls SET state = 'going', id = ?, device = ? WHERE seq = ? AND state = 'waiting' RETURNING seq",
        call.id, device, call.seq).toArray().length > 0;
    }
    call.seq = this.sql.exec(
      "INSERT INTO calls (id, app, tool, arguments, asked_at, state, device) VALUES (?, ?, ?, ?, ?, 'going', ?) RETURNING seq",
      call.id, call.app, call.tool, JSON.stringify(call.arguments), call.askedAt, device).one().seq;
    return true;
  }

  /// Every device the call is still on offer to hears that it isn't any more.
  withdraw(call) {
    for (const socket of call.asked.values()) this.send(socket.ws, { type: "gone", id: call.id });
    call.asked.clear();
  }

  /// What waited is done first, in order. If nobody who is there takes it, they are no use to this call either, until they
  /// are heard again.
  async letWaitingGoFirst(call, end) {
    if (!this.waiting()) return;
    this.drain();
    await this.until(() => call.outcome || !this.draining, end);
    // A ping may bear a moment later than this object's clock: only what is heard after it counts.
    if (this.waiting()) for (const socket of this.ready()) call.passed.set(socket.id, Math.max(this.now(), this.heardAt(socket)));
  }

  /// Hands over what waits, oldest first and one at a time, as long as a device takes it. Runs when a device comes, when
  /// one says `take` too late (it was busy, and isn't any more), and when Claude asks something.
  drain() {
    if (this.draining || !this.waiting() || !this.ready().length) return;
    this.draining = true;
    this.ctx.waitUntil((async () => {
      try {
        for (;;) {
          this.dropOld();
          const row = this.sql.exec("SELECT * FROM calls WHERE state = 'waiting' ORDER BY asked_at, seq LIMIT 1").toArray()[0];
          if (!row || !this.ready().length) break;
          // A new id each time: a device that heard `gone` for the last one is offered something new.
          const call = { seq: row.seq, id: randomToken(12), app: row.app, tool: row.tool, arguments: JSON.parse(row.arguments),
            askedAt: row.asked_at, readOnly: false, waited: true };
          const outcome = await this.hand(call, Date.now() + 5 * MINUTE_MS, false);
          if (!outcome && !call.given.size) break;
          if (!outcome) this.sql.exec("UPDATE calls SET state = 'perhaps', ended_at = ? WHERE seq = ?", this.now(), call.seq);
          else if (!outcome.over) this.ended(call.seq, outcome);
        }
      } catch (error) {
        note("what waits", error);
      } finally {
        this.draining = false;
        this.stir.fire();
      }
    })());
  }

  ended(seq, { text, isError }) {
    this.sql.exec("UPDATE calls SET state = 'done', ended_at = ?, text = ?, is_error = ?, told = 0 WHERE seq = ?",
      this.now(), cut(text, NEWS_LINE + 1), isError ? 1 : 0, seq);
  }

  /// A result for a change nobody waits for here any more, from the device that was told to do it: Claude heard that it
  /// "may have" been done, and hears how it went with its next answer.
  late(id, device, outcome) {
    const row = this.sql.exec("SELECT seq FROM calls WHERE id = ? AND device = ? AND state = 'perhaps'", id, device).toArray()[0];
    if (row) this.ended(row.seq, outcome);
  }

  waiting() {
    return this.sql.exec("SELECT COUNT(*) AS n FROM calls WHERE state = 'waiting'").one().n;
  }

  /// What has waited three days is dropped, and Claude hears so.
  dropOld() {
    const now = this.now();
    this.sql.exec("UPDATE calls SET state = 'dropped', ended_at = ? WHERE state = 'waiting' AND asked_at <= ?", now, now - WAIT_MS);
  }

  /// Waits until `when()` says so, or the time is up. Looks again whenever something happened here.
  async until(when, end) {
    for (;;) {
      if (when()) return;
      const left = end - Date.now();
      if (left <= 0) return;
      await this.stir.next(left);
    }
  }

  /// Every device with a push token, by the ring's inbox, in the background: now those it lets (`wakeForClaude` says which),
  /// and any other as soon as it may be, while this call still waits for one. (Review 224: a call that came some seconds
  /// after an iPhone had answered and left found nobody, woke nobody and failed 35 s later.)
  wakeDevices(call) {
    const inbox = this.env.INBOX.get(this.env.INBOX.idFromName("inbox"));
    // A question may have been given to a device already, that then fell silent: what counts is whether another has it since.
    const given = call.given.size;
    const isWaiting = () => this.calls.has(call.id) && !call.outcome && call.given.size === given;
    this.ctx.waitUntil((async () => {
      do {
        const { againMs } = await inbox.wakeForClaude(this.seenMsAgo());
        if (typeof againMs !== "number") return;
        // A little later than the inbox says: its clock isn't this one's.
        await this.until(() => !isWaiting(), Date.now() + againMs + 100);
      } while (isWaiting());
    })().catch((error) => note("waking", error)));
  }

  /// How long ago each device was last here (its `hello`, or its last word before it left), by its name.
  seenMsAgo() {
    const now = this.now();
    return new Map(this.sql.exec("SELECT device, last_seen_at FROM devices").toArray().map((row) => [row.device, now - row.last_seen_at]));
  }

  // MARK: The devices' sockets

  /// The one request that isn't a method call: a device's WebSocket, its key and its query checked by the Worker.
  async fetch(request) {
    // Open ones: one that was closed here stays on the runtime's list until its other end says so too, or is given up.
    if (this.sockets().length >= MAX_SOCKETS) return json({ error: "Too many connections." }, 503);
    const { searchParams } = new URL(request.url);
    const { 0: theirs, 1: ours } = new WebSocketPair();
    this.ctx.acceptWebSocket(ours);
    ours.serializeAttachment({
      id: randomToken(9), device: searchParams.get("device").trim(), platform: searchParams.get("platform"), key: this.key,
      heard: this.now(),
    });
    return new Response(null, { status: 101, webSocket: theirs });
  }

  /// The open sockets, each with what is written on it (`id`, `device`, `platform`, `app`, `hello`, `bye`, `heard`,
  /// `silentAt`).
  sockets() {
    return this.ctx.getWebSockets().filter((ws) => ws.readyState === 1)
      .map((ws) => ({ ...ws.deserializeAttachment(), ws }))
      .filter((socket) => socket.key === this.key);
  }

  isOpen(id) {
    return this.sockets().some((socket) => socket.id === id);
  }

  /// Changes what is written on a socket. `socket` may be as it was some seconds ago (before a `bye`), so what is there
  /// now is what is changed.
  write(socket, changes) {
    const kept = { ...socket.ws.deserializeAttachment(), ...changes };
    Object.assign(socket, kept);
    try {
      socket.ws.serializeAttachment(kept);
    } catch { /* it has closed */ }
  }

  /// When a device was last heard: a message, or a ping the runtime answered without waking this object.
  heardAt(socket) {
    const ping = this.ctx.getWebSocketAutoResponseTimestamp(socket.ws);
    return Math.max(socket.heard, ping ? ping.getTime() + this.testOffset : 0);
  }

  /// Who can be asked, in order: the device that did the last change, for ten minutes (Claude sees its own changes; the
  /// others have them only once iCloud brought them); then a Mac; then the one heard last. One that let an offer pass and
  /// has not been heard since comes after all of them.
  ready() {
    const first = this.lastChange && this.now() - this.lastChange.at <= LAST_CHANGE_MS ? this.lastChange.device : null;
    const place = (socket) => (socket.silentAt && this.heardAt(socket) <= socket.silentAt ? 3
      : socket.device === first ? 0 : socket.platform === "macOS" ? 1 : 2);
    return this.sockets().filter((socket) => socket.hello && !socket.bye)
      .sort((a, b) => place(a) - place(b) || this.heardAt(b) - this.heardAt(a));
  }

  send(ws, message) {
    try {
      ws.send(JSON.stringify(message));
      return true;
    } catch {
      return false;
    }
  }

  close(ws, code, reason) {
    try {
      ws.close(code, reason);
    } catch { /* it has closed */ }
  }

  webSocketMessage(ws, data) {
    try {
      const socket = { ...ws.deserializeAttachment(), ws };
      if (socket.key !== this.key) return this.close(ws, CLOSED.newKey, "The inbox key is a new one.");
      if (typeof data !== "string") return this.close(ws, 1003, "Text frames only.");
      if (data === "ping") return ws.send("pong");
      if (data.length > MAX_FRAME) return this.close(ws, 1009, "Too large.");
      const message = parseJSON(data);
      if (!isPlainObject(message)) return this.close(ws, 1007, "Not a JSON object.");
      this.write(socket, { heard: this.now() });
      // Nothing counts before `hello`; a type this relay doesn't know is a newer HITList's.
      if (message.type === "hello") this.hello(socket, message);
      else if (socket.hello) this.hear(socket, message);
    } catch (error) {
      note("a device's message", error);
    }
  }

  hello(socket, message) {
    if (message.protocol !== PROTOCOL) {
      return this.close(socket.ws, CLOSED.protocol, `This relay speaks protocol ${PROTOCOL}. Run its setup.sh again.`);
    }
    // One device, one socket: the older is what is left of a connection that broke.
    for (const other of this.sockets()) {
      if (other.device === socket.device && other.id !== socket.id) this.close(other.ws, CLOSED.replaced, "This device connected again.");
    }
    const app = line(message.app, 60);
    this.write(socket, { hello: true, bye: false, app });
    this.deleteMeta("inVain");
    this.sql.exec(
      `INSERT INTO devices (device, platform, app, sees, last_seen_at) VALUES (?, ?, ?, ?, ?)
       ON CONFLICT(device) DO UPDATE SET platform = excluded.platform, app = excluded.app, sees = excluded.sees,
         last_seen_at = excluded.last_seen_at`,
      socket.device, socket.platform, app, line(message.sees, MAX_SEES), this.now());
    this.send(socket.ws, { type: "welcome", want: this.wantsDefinitions(app, message.definitions) ? ["definitions"] : [] });
    this.stir.fire();
    this.drain();
    this.ctx.waitUntil(this.arm());
  }

  hear(socket, message) {
    const call = typeof message.id === "string" ? this.calls.get(message.id) : null;
    switch (message.type) {
      case "take":
        // Good while the call is on offer to this socket and nobody has it: also after the next was asked too.
        if (call && call.asked.has(socket.id) && !call.taker && !call.outcome) {
          call.taker = socket;
          this.stir.fire();
        } else {
          this.send(socket.ws, { type: "gone", id: message.id });
          // Too late for that offer, but it is there now. Without this a change that waits stayed where it was for as long
          // as the device stayed connected, if its hands were full for three seconds as it came (review 224).
          this.drain();
          this.stir.fire();
        }
        break;
      case "result": {
        const outcome = typeof message.text === "string" ? { text: message.text, isError: message.isError === true }
          : { text: "HITList gave an answer this relay could not read.", isError: true };
        if (call && call.given.has(socket.device)) {
          call.outcome = call.outcome || outcome;
          this.stir.fire();
        } else if (typeof message.id === "string") {
          this.late(message.id, socket.device, outcome);
        }
        break;
      }
      case "definitions":
        this.keepDefinitions(socket, message);
        break;
      case "copy":
        this.keepCopy(message);
        break;
      case "bye":
        this.write(socket, { bye: true });
        this.stir.fire();
        break;
    }
  }

  webSocketClose(ws, code) {
    // The answer to its close; 1005, 1006 and 1015 are never sent.
    this.close(ws, [1005, 1006, 1015].includes(code) ? 1000 : code);
    this.left(ws);
  }

  webSocketError(ws) {
    this.close(ws, 1011);
    this.left(ws);
  }

  left(ws) {
    const socket = { ...ws.deserializeAttachment(), ws };
    if (socket.hello) this.seen(socket);
    this.stir.fire();
  }

  seen(socket) {
    this.sql.exec("UPDATE devices SET last_seen_at = MAX(last_seen_at, ?) WHERE device = ?", this.heardAt(socket), socket.device);
  }

  // MARK: What HITList gives

  /// The tools as Claude is told them come from the newest app that connected: asked for when there are none, or others,
  /// unless this app is older than the one that gave them.
  wantsDefinitions(app, hash) {
    if (typeof hash !== "string" || !hash) return false;
    return !this.definitions || (this.definitions.hash !== hash && !isOlder(app, this.definitions.app));
  }

  keepDefinitions(socket, { hash, instructions, tools }) {
    const isTool = (tool) => isPlainObject(tool) && typeof tool.name === "string" && /^[A-Za-z0-9_.-]{1,128}$/.test(tool.name)
      && isPlainObject(tool.inputSchema);
    if (typeof hash !== "string" || !hash || hash.length > 200 || !Array.isArray(tools) || !tools.length || tools.length > 200
        || !tools.every(isTool)) return note("tools that can't be read", null);
    if (!this.wantsDefinitions(socket.app, hash)) return;
    this.definitions = { hash, app: socket.app, instructions: typeof instructions === "string" ? instructions : null, tools };
    this.setMeta("definitions", this.definitions);
  }

  /// One copy, the newest; `text` null takes it away. A device whose clock is ahead leaves none that can't be replaced.
  keepCopy({ asOf, text }) {
    if (text === null) return void this.sql.exec("DELETE FROM copy");
    const said = typeof asOf === "string" && asOf.length <= 40 ? Date.parse(asOf) : NaN;
    if (typeof text !== "string" || !Number.isFinite(said)) return;
    const at = Math.min(said, this.now());
    this.sql.exec(
      `INSERT INTO copy (id, as_of, as_of_ms, text) VALUES (1, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET
         as_of = excluded.as_of, as_of_ms = excluded.as_of_ms, text = excluded.text WHERE excluded.as_of_ms >= as_of_ms`,
      at === said ? asOf : iso(at), at, cut(text, MAX_COPY));
  }

  // MARK: What HITList asks

  status(origin) {
    this.dropOld();
    const now = this.now();
    const connected = new Map(this.sockets().filter((socket) => !socket.bye).map((socket) => [socket.device, this.heardAt(socket)]));
    // An app is one that registered: signed in twice, it is still one.
    const apps = this.sql.exec(
      `SELECT name, MAX(since) AS since, MAX(last_used_at) AS used FROM apps a
       WHERE EXISTS (SELECT 1 FROM tokens t WHERE t.app = a.id AND t.kind = 'refresh' AND t.used_at IS NULL AND t.expires_at > ?)
       GROUP BY client ORDER BY used DESC`, now).toArray();
    const devices = this.sql.exec("SELECT * FROM devices").toArray().map((row) => ({
      device: row.device, platform: row.platform, connected: connected.has(row.device),
      lastSeenAt: Math.max(row.last_seen_at, connected.get(row.device) ?? 0), sees: row.sees,
    })).filter((device) => now - device.lastSeenAt <= DEVICE_MS).sort((a, b) => b.lastSeenAt - a.lastSeenAt);
    const copy = this.sql.exec("SELECT as_of, LENGTH(text) AS n FROM copy").toArray()[0];
    return {
      address: `${origin}/mcp`,
      apps: apps.map((app) => ({ name: app.name, since: iso(app.since), lastUsedAt: iso(app.used) })),
      devices: devices.map((device) => ({ ...device, lastSeenAt: iso(device.lastSeenAt) })),
      copy: copy ? { asOf: copy.as_of, characters: copy.n } : null,
      waiting: this.waiting(),
    };
  }

  // MARK: Once a day

  /// The alarm goes when the oldest change that waits has waited long enough, and once a day while anything is kept.
  async arm() {
    const oldest = this.sql.exec("SELECT MIN(asked_at) AS at FROM calls WHERE state = 'waiting'").one().at;
    const kept = ["tokens", "calls", "devices", "copy"].some((table) => this.sql.exec(`SELECT 1 FROM ${table} LIMIT 1`).toArray().length);
    if (!kept) return this.ctx.storage.deleteAlarm();
    const day = Date.now() + DAY_MS;
    const at = oldest === null ? day : Math.min(day, Math.max(Date.now() + 1_000, oldest + WAIT_MS - this.testOffset));
    const set = await this.ctx.storage.getAlarm();
    if (set === null || at < set) await this.ctx.storage.setAlarm(at);
  }

  async alarm() {
    this.sweep();
    await this.arm();
  }

  sweep() {
    this.dropOld();
    const now = this.now();
    for (const socket of this.sockets()) this.seen(socket);
    this.sql.exec("DELETE FROM tokens WHERE expires_at <= ?", now);
    this.sql.exec("DELETE FROM apps WHERE NOT EXISTS (SELECT 1 FROM tokens t WHERE t.app = apps.id AND t.kind = 'refresh')");
    this.sql.exec("DELETE FROM calls WHERE ended_at <= ?", now - ENDED_MS);
    this.sql.exec("DELETE FROM devices WHERE last_seen_at <= ?", now - DEVICE_MS);
    this.sql.exec("DELETE FROM copy WHERE as_of_ms <= ?", now - COPY_MS);
    const code = this.getMeta("code", null);
    if (code && code.expiresAt <= now) this.deleteMeta("code");
  }

  /// test/connector.sh only (RELAY_TEST_MODE): moves the clock, shortens the steps of a call, forgets which device did the
  /// last change and that nobody came, runs the sweep, ends this object in the middle of whatever it does, and shows
  /// everything it keeps.
  async test({ offsetMs, times, forget, sweep, abort, look }) {
    if (!this.testing) return { ok: false };
    if (forget) {
      this.lastChange = null;
      for (const key of ["lastChange", "inVain"]) this.deleteMeta(key);
    }
    if (Number.isFinite(offsetMs)) this.setMeta("testOffset", this.testOffset = offsetMs);
    if (isPlainObject(times)) {
      this.setMeta("testTimes", times);
      this.times = { ...TIMES, ...times };
    }
    if (sweep) this.sweep();
    if (abort) this.ctx.abort("test");
    const tables = look ? Object.fromEntries(["meta", "apps", "tokens", "calls", "devices", "copy"]
      .map((table) => [table, this.sql.exec(`SELECT * FROM ${table}`).toArray()])) : null;
    const sockets = look ? this.sockets().map((socket) => ({ ...socket, ws: undefined, heardAt: this.heardAt(socket) })) : null;
    return { ok: true, births: this.getMeta("testBirths", 0), alarm: await this.ctx.storage.getAlarm(), tables, sockets };
  }
}

// MARK: - Small things

/// An error by its name alone: its message could hold a task's words (a JSON error quotes what it couldn't read).
function note(where, error) {
  console.error(`connector: ${where}: ${error ? error.name || "error" : "ignored"}`);
}

function json(value, status = 200, headers = {}) {
  return new Response(JSON.stringify(value), {
    status, headers: { "Content-Type": "application/json", "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff", ...headers },
  });
}

function isType(request, type) {
  return (request.headers.get("Content-Type") || "").split(";")[0].trim().toLowerCase() === type;
}

/// The body as text; null when it is over `limit` bytes (reading stops there), "" when it isn't UTF-8.
async function readText(request, limit) {
  if (Number(request.headers.get("Content-Length")) > limit) return null;
  if (!request.body) return "";
  const reader = request.body.getReader();
  const chunks = [];
  let size = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.byteLength;
    if (size > limit) {
      await reader.cancel();
      return null;
    }
    chunks.push(value);
  }
  const bytes = new Uint8Array(size);
  let at = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, at);
    at += chunk.byteLength;
  }
  return textOf(bytes) ?? "";
}

function textOf(bytes) {
  try {
    return new TextDecoder("utf-8", { fatal: true }).decode(bytes);
  } catch {
    return null;
  }
}

/// The value, or undefined when the text isn't JSON.
function parseJSON(text) {
  try {
    return JSON.parse(text);
  } catch {
    return undefined;
  }
}

function isPlainObject(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

/// True when nothing in the value is nested deeper than `most`: HITList reads it with a reader that has a limit too.
function isShallow(value, most) {
  const isNested = (one) => one !== null && typeof one === "object";
  let level = [value].filter(isNested);
  for (let depth = 0; level.length; depth += 1) {
    if (depth > most) return false;
    const inner = [];
    for (const one of level) for (const each of Array.isArray(one) ? one : Object.values(one)) if (isNested(each)) inner.push(each);
    level = inner;
  }
  return true;
}

/// A short line a device gave, cut; null when it gave none.
function line(value, most) {
  return typeof value === "string" && value.trim() ? cut(value.trim(), most) : null;
}

/// At most `most` characters, never half of one.
function cut(value, most) {
  if (value.length <= most) return value;
  const last = value.charCodeAt(most - 1);
  return value.slice(0, last >= 0xd800 && last <= 0xdbff ? most - 1 : most);
}

/// "1.0.1 (39)" is older than "1.0.1 (40)" and "1.1.0 (2)".
function isOlder(app, than) {
  const parts = (value) => {
    const match = /^(\d+)(?:\.(\d+))?(?:\.(\d+))?(?:\s*\((\d+)\))?/.exec(value || "");
    return match ? match.slice(1).map((part) => Number(part || 0)) : [0, 0, 0, 0];
  };
  const [a, b] = [parts(app), parts(than)];
  const at = a.findIndex((part, i) => part !== b[i]);
  return at >= 0 && a[at] < b[at];
}

/// Both of one length (hashes), compared without a hint of where they differ.
function isSame(a, b) {
  const [left, right] = [utf8(a), utf8(b)];
  return left.byteLength === right.byteLength && crypto.subtle.timingSafeEqual(left, right);
}

async function fingerprint(text) {
  return hex(new Uint8Array(await crypto.subtle.digest("SHA-256", utf8(text))));
}

function iso(ms) {
  return typeof ms === "number" && Number.isFinite(ms) ? new Date(ms).toISOString() : null;
}

/// A moment to the minute, for a sentence.
function short(ms) {
  return `${new Date(ms).toISOString().slice(0, 16).replace("T", " ")} UTC`;
}

function escapeHTML(text) {
  return String(text).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
}

function utf8(text) {
  return new TextEncoder().encode(text);
}

function hex(bytes) {
  return [...bytes].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function randomToken(bytes) {
  return base64url(crypto.getRandomValues(new Uint8Array(bytes)));
}

function base64url(bytes) {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function base64urlBytes(text) {
  try {
    return Uint8Array.from(atob(text.replace(/-/g, "+").replace(/_/g, "/")), (c) => c.charCodeAt(0));
  } catch {
    return new Uint8Array(0);
  }
}
