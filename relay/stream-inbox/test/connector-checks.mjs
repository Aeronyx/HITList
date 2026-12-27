// The checks of test/connector.sh, which starts the relay and says where it is. Each section stands alone (it signs in,
// connects devices and sets the relay's clock itself) and cleans up after itself, so one can be run by its name (ONLY).
//
// Nothing here waits by the clock alone: a check waits for a frame, an answer or a state, for as long as this Mac takes,
// and only a wait that is itself the thing proved (a device that says nothing) is let run out, shortened by the relay's
// own test door.
import fs from "node:fs";
import http from "node:http";
import path from "node:path";
import crypto from "node:crypto";
import { isDeepStrictEqual } from "node:util";
import { ask, form, FakeClaude, CLAUDE_CALLBACK, CODE_CALLBACK } from "./fake-claude.mjs";
import { FakeDevice, RawSocket, TOOLS, INSTRUCTIONS } from "./fake-device.mjs";

const { RELAY, APPLE, INBOX_KEY: KEY, WORK, ONLY } = process.env;
const ADDRESS = `${RELAY}/mcp`;
const part = process.argv[2];
const MINUTE = 60_000;
const HOUR = 60 * MINUTE;
const DAY = 24 * HOUR;

// MARK: - Saying what was found

let passes = 0;
let failures = 0;
function check(name, good, detail = "") {
  if (good) {
    passes += 1;
    console.log(`  ✔ ${name}`);
  } else {
    failures += 1;
    console.log(`  ✘ ${name}${detail ? `\n      ${String(detail).slice(0, 700)}` : ""}`);
  }
}
function same(name, got, want) {
  check(name, isDeepStrictEqual(got, want), `it is ${JSON.stringify(got)}, wanted ${JSON.stringify(want)}`);
}
const sections = [];
const section = (name, run) => sections.push({ name, run });

// MARK: - The relay

/// Whatever must never be in a log line, nor in clear in what the relay keeps.
const secrets = new Set();
const secret = (value) => { secrets.add(value); return value; };
/// Words of a pretend task: each its own, so a log line that holds one is found.
let taskNumber = 0;
const task = (words = "buy oat milk") => secret(`${words} TASKWORDS${taskNumber += 1}x${crypto.randomBytes(3).toString("hex")}`);

const keyed = (method, where, body, key = KEY) => ask(RELAY + where, {
  method, headers: { Authorization: `Bearer ${key}`, ...(body === undefined ? {} : { "Content-Type": "application/json" }) },
  body: body === undefined ? null : JSON.stringify(body),
});
const status = async () => (await keyed("GET", "/connector/status")).json;
const door = async (body) => (await keyed("POST", "/__test/connector", body)).json;
const clock = (offsetMs) => door({ offsetMs });
/// The steps' times, shortened for what is let run out here; `{}` puts them back.
const times = (value) => door({ times: value.come === undefined ? value : { comeAgain: value.come, comeCopy: value.come, ...value } });
const kept = async () => (await door({ look: true })).tables;
const showCode = async () => {
  const { code } = (await keyed("POST", "/connector/code")).json;
  secret(code);
  secret(code.replace("-", ""));
  return code;
};
const until = async (when, what) => {
  const end = Date.now() + 30_000;
  for (;;) {
    const value = await when();
    if (value) return value;
    if (Date.now() > end) throw new Error(`waited in vain for ${what}`);
    await new Promise((resolve) => setTimeout(resolve, 50));
  }
};

/// A Claude that is signed in. Everything it is ever told is kept, to look through at the end.
const told = [];
async function claude(options) {
  const one = new FakeClaude(ADDRESS, options);
  const { keep, post, call } = one;
  one.keep = (answer) => {
    keep.call(one, answer);
    secret(one.tokens.access);
    secret(one.tokens.refresh);
    return one;
  };
  one.post = async (...given) => {
    const answer = await post.apply(one, given);
    told.push(answer.text);
    return answer;
  };
  one.call = (...given) => call.apply(one, given);
  await one.signIn(await showCode());
  secret(one.usedCode);
  return one;
}
const device = (options = {}) => new FakeDevice({ origin: RELAY, key: KEY, ...options });
const mac = (options) => device({ device: "mac-1", platform: "macOS", ...options });
const phone = (options) => device({ device: "iphone-1", platform: "iOS", ...options });
const words = (result) => result.content.map((block) => block.text);

/// Everything as at first: nobody signed in or connected, nothing waiting, the real clock, the real times.
const open = new Set();
async function fresh() {
  for (const one of open) if (one.socket && !one.closed) one.cut();
  open.clear();
  await keyed("POST", "/connector/disconnect");
  await door({ offsetMs: 0, times: {}, forget: true });
  await keyed("POST", "/__test/clock", { offsetMs: 0 });
  await until(async () => (await status()).devices.every((one) => !one.connected), "every device to be gone");
}
const { connect } = FakeDevice.prototype;
FakeDevice.prototype.connect = function connectAndRemember() { open.add(this); return connect.call(this); };

// MARK: - The sections

const main = [];
const inMain = (name, run) => main.push({ name, run });

inMain("what the address says of itself", async () => {
  const bare = await ask(ADDRESS, { method: "POST", headers: { "Content-Type": "application/json" }, body: "{}" });
  same("POST /mcp with no token: 401", bare.status, 401);
  same("its WWW-Authenticate is the pointer, and nothing else", bare.headers["www-authenticate"],
    `Bearer resource_metadata="${RELAY}/.well-known/oauth-protected-resource/mcp"`);
  for (const method of ["GET", "DELETE", "HEAD", "PUT", "OPTIONS"]) {
    same(`${method} /mcp with no token: 401`, (await ask(ADDRESS, { method })).status, 401);
  }
  const wrong = await ask(ADDRESS, { method: "POST", headers: { Authorization: `Bearer ${crypto.randomBytes(32).toString("base64url")}` }, body: "not json" });
  check("a token that is none: 401 invalid_token, whatever the body is", wrong.status === 401
    && /^Bearer error="invalid_token", .*resource_metadata="/.test(wrong.headers["www-authenticate"]), wrong.text);
  same("the inbox key is no token", (await ask(ADDRESS, { method: "POST", headers: { Authorization: `Bearer ${KEY}` }, body: "{}" })).status, 401);

  const resource = {
    resource: ADDRESS, authorization_servers: [RELAY], bearer_methods_supported: ["header"], resource_name: "HITList",
  };
  for (const where of ["/.well-known/oauth-protected-resource", "/.well-known/oauth-protected-resource/mcp"]) {
    same(`${where}: resource is the address as the person types it`, (await ask(RELAY + where)).json, resource);
  }
  for (const where of ["/.well-known/oauth-authorization-server", "/.well-known/oauth-authorization-server/mcp"]) {
    const { json, headers } = await ask(RELAY + where);
    same(`${where}: its endpoints`, [json.issuer, json.authorization_endpoint, json.token_endpoint, json.registration_endpoint, json.revocation_endpoint],
      [RELAY, `${RELAY}/oauth/authorize`, `${RELAY}/oauth/token`, `${RELAY}/oauth/register`, `${RELAY}/oauth/revoke`]);
    same("S256 alone, public clients, code and refresh, iss", [json.code_challenge_methods_supported, json.token_endpoint_auth_methods_supported,
      json.grant_types_supported, json.response_types_supported, json.authorization_response_iss_parameter_supported, headers["content-type"]],
    [["S256"], ["none"], ["authorization_code", "refresh_token"], ["code"], true, "application/json"]);
  }
  const icon = await ask(`${RELAY}/icon.png`);
  check("the icon is a PNG", icon.status === 200 && icon.headers["content-type"] === "image/png"
    && icon.bytes.subarray(0, 8).toString("hex") === "89504e470d0a1a0a" && icon.bytes.length < 10_000, icon.bytes.length);
  same("a method an address doesn't have: 405", (await ask(`${RELAY}/oauth/token`)).status, 405);
  same("any other address: 404", (await ask(`${RELAY}/.well-known/openid-configuration`)).status, 404);
  same("the relay itself, as ever", (await ask(`${RELAY}/`)).json, { ok: true });
  const elsewhere = { headers: { Host: "relay.example" } };
  same("over plain http on any host but this computer: refused", (await ask(ADDRESS, elsewhere)).status, 403);
  same("its sign-in too", (await ask(`${RELAY}/.well-known/oauth-protected-resource`, elsewhere)).status, 403);
  for (const where of ["GET /connector/status", "POST /connector/code", "POST /connector/disconnect", "GET /connector/socket?device=a&platform=macOS"]) {
    const [method, address] = where.split(" ");
    const plain = await ask(RELAY + address, { method, headers: { Host: "relay.example", Authorization: `Bearer ${KEY}` } });
    same(`${where}: refused over plain http`, plain.status, 403);
    const without = await ask(RELAY + address, { method, headers: { Connection: "close" } });
    const with_ = await keyed(method, address, undefined, crypto.randomBytes(32).toString("hex"));
    same(`${where}: no key, or a wrong one: 401`, [without.status, with_.status], [401, 401]);
  }
});

inMain("before HITList has ever connected", async () => {
  const one = await claude();
  const hello = await one.initialize();
  same("Claude can sign in and say hello", [hello.serverInfo.name, hello.serverInfo.title, hello.instructions], ["hitlist", "HITList", undefined]);
  const listed = await one.rpc("tools/list", {});
  check("tools/list: a plain error that says to open HITList", listed.json.error && /open HITList/.test(listed.json.error.message), listed.text);
  const called = await one.call("add_tasks", {});
  check("a call: the same", called.error && /open HITList/.test(called.error.message), JSON.stringify(called));
  const state = await status();
  same("status: the address, nothing connected, no copy, nothing waiting", [state.address, state.devices, state.copy, state.waiting], [ADDRESS, [], null, 0]);
});

inMain("registering", async () => {
  const register = (body, headers = { "Content-Type": "application/json" }) => ask(`${RELAY}/oauth/register`, {
    method: "POST", headers, body: typeof body === "string" ? body : JSON.stringify(body),
  });
  const before = await kept();
  const claudes = await register({ client_name: "Claude", redirect_uris: [CLAUDE_CALLBACK], token_endpoint_auth_method: "none",
    grant_types: ["authorization_code", "refresh_token"], response_types: ["code"] });
  same("Claude's: 201, a public client, what was asked said back", [claudes.status, claudes.json.client_name, claudes.json.redirect_uris,
    claudes.json.token_endpoint_auth_method, claudes.json.grant_types, claudes.json.client_secret, claudes.headers["cache-control"]],
  [201, "Claude", [CLAUDE_CALLBACK], "none", ["authorization_code", "refresh_token"], undefined, "no-store"]);
  check("its id is short enough for anyone's database", claudes.json.client_id.length < 200, claudes.json.client_id.length);
  const again = await register({ client_name: "Claude", redirect_uris: [CLAUDE_CALLBACK] });
  check("twice the same, two ids", again.json.client_id !== claudes.json.client_id);
  for (const good of ["https://claude.com/api/mcp/auth_callback", CODE_CALLBACK, "http://127.0.0.1:50123/callback", "http://[::1]:9/callback", "http://localhost/callback"]) {
    same(`goes back to ${good}: 201`, (await register({ client_name: "x", redirect_uris: [good] })).status, 201);
  }
  const bad = {
    "another host": "https://evil.example/callback",
    "a host that begins like Claude's": "https://claude.ai.evil.example/callback",
    "a host that ends like Claude's": "https://notclaude.ai/callback",
    "a host under Claude's": "https://pages.claude.ai/callback",
    "Claude's name before an @": "https://claude.ai@evil.example/callback",
    "a backslash two readers read two ways": "https://claude.ai\\@evil.example/callback",
    "Claude's host over http": "http://claude.ai/callback",
    "Claude's host on another port": "https://claude.ai:8443/callback",
    "a dot after the host": "https://claude.ai./callback",
    "capitals (not as a browser writes it)": "https://CLAUDE.ai/callback",
    "a fragment": "https://claude.ai/callback#x",
    "https on this computer": "https://localhost/callback",
    "another address that means this computer": "http://127.1:80/callback",
    "an address on the local network": "http://192.168.1.5/callback",
    "a scheme of its own": "claude://callback",
    "a script": "javascript:alert(1)",
    "no address": "callback",
    "too long": `https://claude.ai/${"a".repeat(400)}`,
  };
  for (const [name, redirect] of Object.entries(bad)) {
    const answer = await register({ client_name: "Claude", redirect_uris: [redirect] });
    same(`${name}: refused`, [answer.status, answer.json.error], [400, "invalid_redirect_uri"]);
  }
  same("one good and one bad: refused whole", (await register({ redirect_uris: [CLAUDE_CALLBACK, bad["another host"]] })).status, 400);
  for (const [name, redirects] of [["none", []], ["not a list", CLAUDE_CALLBACK], ["six", Array(6).fill(CLAUDE_CALLBACK)], ["missing", undefined]]) {
    same(`redirect_uris ${name}: 400`, (await register({ client_name: "Claude", redirect_uris: redirects })).status, 400);
  }
  same("not JSON: 400", (await register("{")).status, 400);
  same("a list: 400", (await register([])).status, 400);
  same("sent as a form: 415", (await register("a=b", { "Content-Type": "application/x-www-form-urlencoded" })).status, 415);
  same("over 16 KB: 413", (await register({ client_name: "a".repeat(17_000), redirect_uris: [CLAUDE_CALLBACK] })).status, 413);
  const many = await Promise.all(Array.from({ length: 120 }, (_, i) => register({ client_name: `app ${i}`, redirect_uris: [CLAUDE_CALLBACK] })));
  check("a hundred and twenty more: all answered", many.every((answer) => answer.status === 201));
  const after = await kept();
  same("and none of them took any room", ["apps", "tokens", "calls", "devices"].map((table) => after[table].length),
    ["apps", "tokens", "calls", "devices"].map((table) => before[table].length));
  const one = new FakeClaude(ADDRESS);
  await one.discover();
  one.client = claudes.json.client_id;
  one.authorizeURL();
  same("the first registration is still known", (await one.openPage()).status, 200);
});

inMain("the page", async () => {
  const one = new FakeClaude(ADDRESS);
  await one.discover();
  await one.register();
  one.authorizeURL();
  const page = await one.openPage();
  check("it says which app asks and where it goes back to", page.status === 200 && page.text.includes("“Claude”") && page.text.includes("<b>claude.ai</b>"));
  check("it says where the code is", page.text.includes("Settings → Claude, then Show Code"));
  same("one form, one field, one button", [/<form/g, /<input/g, /<button/g].map((tag) => page.text.match(tag).length), [1, 1, 1]);
  const foreign = /<script|javascript:|\son\w+=|https?:\/\/\S*/i;
  check("no script, nothing from elsewhere", !foreign.test(page.text), page.text.match(foreign));
  const policy = page.headers["content-security-policy"];
  check("its policy: nothing but its own picture, style and form; never in a frame", /default-src 'none'/.test(policy) && /form-action 'self'/.test(policy)
    && /frame-ancestors 'none'/.test(policy) && /base-uri 'none'/.test(policy) && !/script-src|unsafe/.test(policy), policy);
  same("not framed, not kept, no referrer, no guessing its type", ["x-frame-options", "cache-control", "referrer-policy", "x-content-type-options"].map((name) => page.headers[name]),
    ["DENY", "no-store", "no-referrer", "nosniff"]);
  check("it doesn't cut the window off from Claude's (no COOP)", page.headers["cross-origin-opener-policy"] === undefined);

  const hostile = new FakeClaude(ADDRESS, { name: `<img src=x onerror=alert(1)>"'&\u202Emoc.edualc\u0007` });
  await hostile.discover();
  await hostile.register();
  hostile.authorizeURL();
  const shown = (await hostile.openPage()).text;
  check("an app's name can't be markup, turn the line round or ring a bell", shown.includes("“&lt;img src=x onerror=alert(1)&gt;&quot;&#39;&amp; moc.edualc”") && !/[\u202E\u0007]/.test(shown),
    /“.*”/.exec(shown));
  const code = new FakeClaude(ADDRESS, { name: "Claude Code (hitlist)", callback: CODE_CALLBACK });
  await code.discover();
  await code.register();
  code.authorizeURL();
  const local = (await code.openPage()).text;
  check("an app on this computer: named as such, with a word of care", local.includes("<b>this computer (localhost:3118)</b>") && /only if you started it/.test(local.replace(/\s+/g, " ")));

  // Wrong app, wrong way back: a page, and never a redirect.
  const wrong = async (name, more, from = one) => {
    from.authorizeURL(more);
    const answer = await from.openPage();
    check(`${name}: a page, not a redirect`, answer.status === 400 && answer.headers.location === undefined && !answer.text.includes("<form") && !/http-equiv/.test(answer.text), answer.status);
  };
  await wrong("no client_id", { client_id: null });
  await wrong("a client_id that is none", { client_id: "unknown" });
  await wrong("one made by hand for another host", { client_id: Buffer.from(JSON.stringify(["Claude", ["https://evil.example/"], "x"])).toString("base64url"), redirect_uri: "https://evil.example/" });
  await wrong("no redirect_uri", { redirect_uri: null });
  await wrong("a redirect_uri that wasn't registered", { redirect_uri: "https://claude.ai/elsewhere" });
  await wrong("another host", { redirect_uri: "https://evil.example/" });
  await wrong("the same path at Claude's other host", { redirect_uri: "https://claude.com/api/mcp/auth_callback" });
  await wrong("this computer, for an app that registered Claude's", { redirect_uri: CODE_CALLBACK });
  await wrong("another path on this computer", { redirect_uri: "http://localhost:3118/other" }, code);
  await wrong("127.0.0.1 for one that registered localhost", { redirect_uri: "http://127.0.0.1:3118/callback" }, code);
  one.authorizeURL();
  same("two redirect_uris: a page", (await one.openPage(`${one.page}&redirect_uri=${encodeURIComponent(CLAUDE_CALLBACK)}`)).status, 400);
  code.authorizeURL({ redirect_uri: "http://localhost:61234/callback" });
  same("another port on this computer is the same app", (await code.openPage()).status, 200);

  // Any other fault goes back to the app, as OAuth has it.
  const faults = {
    "response_type=token": [{ response_type: "token" }, "unsupported_response_type"],
    "no code_challenge": [{ code_challenge: null }, "invalid_request"],
    "a plain code_challenge": [{ code_challenge_method: "plain" }, "invalid_request"],
    "no method (that means plain)": [{ code_challenge_method: null }, "invalid_request"],
    "a challenge that is none": [{ code_challenge: "short" }, "invalid_request"],
    "another resource": [{ resource: "https://elsewhere.example/mcp" }, "invalid_target"],
  };
  for (const [name, [more, error]] of Object.entries(faults)) {
    one.authorizeURL(more);
    const answer = await one.openPage();
    const back = answer.headers.location ? new URL(answer.headers.location) : null;
    same(`${name}: back to Claude with ${error}, its state and iss`, back && [answer.status, back.origin + back.pathname, back.searchParams.get("error"), back.searchParams.get("state"), back.searchParams.get("iss"), back.searchParams.get("code")],
      [302, CLAUDE_CALLBACK, error, one.state, RELAY, null]);
  }
  one.authorizeURL({ resource: `${ADDRESS}/` });
  same("a slash at the end of the resource changes nothing", (await one.openPage()).status, 200);
  one.authorizeURL({ resource: null });
  same("nor does a client that names none (MCP before 2025-06-18)", (await one.openPage()).status, 200);
  one.authorizeURL({ scope: "openid offline_access" });
  same("nor a scope", (await one.openPage()).status, 200);
});

inMain("the code HITList shows", async () => {
  const made = await keyed("POST", "/connector/code");
  check("eight letters that can't be taken for each other, in two fours", /^[ACDEFGHJKMNPQRTVWXY2-9]{4}-[ACDEFGHJKMNPQRTVWXY2-9]{4}$/.test(made.json.code), made.text);
  const left = Date.parse(made.json.expiresAt) - Date.now();
  check("good for ten minutes", left > 9 * MINUTE && left <= 10 * MINUTE, left);
  const one = new FakeClaude(ADDRESS);
  await one.discover();
  await one.register();
  const tryCode = async (code) => {
    one.authorizeURL();
    return one.typeCode(code);
  };
  const goesOn = (answer) => /http-equiv="refresh"/.test(answer.text);
  const wrongs = (n) => Array.from({ length: n }, (_, i) => `ZZZZ-ZZZ${"ACDEF"[i % 5]}`); // Z is no letter of a code

  let code = await showCode();
  const typed = await tryCode(` ${code.toLowerCase().replace("-", " ")} `);
  const back = one.wayBack(typed);
  secret(back.searchParams.get("code"));
  check("typed small, with a space for the dash: right", back.searchParams.get("code").length === 43);
  check("and the page goes back by itself, never by a redirect of the form", typed.status === 200 && typed.headers.location === undefined && /Go back yourself/.test(typed.text)
    && /form-action 'self'/.test(typed.headers["content-security-policy"]));
  check("a code is good once", !goesOn(await tryCode(code)));
  code = await showCode();
  const newer = await showCode();
  check("a new one replaces the last", !goesOn(await tryCode(code)));
  check("and is itself good", goesOn(await tryCode(newer)));
  code = await showCode();
  await clock(10 * MINUTE + 1000);
  check("after ten minutes it is not", !goesOn(await tryCode(code)));
  await clock(0);

  code = await showCode();
  const wrong = await tryCode("ZZZZ-ZZZZ");
  check("a wrong one: the page again, with a word", wrong.status === 400 && /role="alert">That code isn't right, or it has run out. Try again/.test(wrong.text.replace(/&#39;/g, "'")) && /<form/.test(wrong.text), wrong.status);
  for (let i = 0; i < 6; i += 1) await tryCode("K7MP-2QX");
  check("seven letters are no try", goesOn(await tryCode(code)));
  same("another site's form is refused", (await (async () => { one.authorizeURL(); return one.typeCode(await showCode(), { headers: { "Sec-Fetch-Site": "cross-site" } }); })()).status, 403);

  // Connect pressed twice: the browser sends the form twice and throws the first answer away.
  code = await showCode();
  one.authorizeURL();
  const [sent, sentAgain] = [await one.typeCode(code), await one.typeCode(code)];
  check("the same form sent twice: the second answer is as good as the first", goesOn(sent) && goesOn(sentAgain), sentAgain.status);
  const [dropped, heard] = [sent, sentAgain].map((answer) => (goesOn(answer) ? secret(one.wayBack(answer).searchParams.get("code")) : "none"));
  same("and takes its place: one sign-in comes of a code", [(await one.exchange(dropped)).json.error, (await one.exchange(heard)).status], ["invalid_grant", 200]);
  check("once the app has used it, the code is good no more, for that form either", !goesOn(await one.typeCode(code)));
  code = await showCode();
  check("nor is it ever for another sign-in", goesOn(await tryCode(code)) && !goesOn(await tryCode(code)));
  code = await showCode();
  one.authorizeURL();
  await one.typeCode(code);
  await clock(MINUTE + 1000);
  check("nor a minute later", !goesOn(await one.typeCode(code)));
  await clock(0);
  code = await showCode();
  const eight = await Promise.all(Array.from({ length: 8 }, () => {
    const app = Object.assign(new FakeClaude(ADDRESS), { server: one.server, client: one.client });
    app.authorizeURL();
    return app.typeCode(code);
  }));
  same("eight sign-ins at once with one right code: one goes on", eight.filter(goesOn).length, 1);

  // A stranger who knows the address tries codes all the while. They guess none (there are 282 billion), and the page and the
  // code HITList shows aren't theirs to end.
  const stranger = async (n) => {
    one.authorizeURL();
    for (let left = n; left > 0; left -= 50) await Promise.all(wrongs(Math.min(50, left)).map((guess) => one.typeCode(guess)));
  };
  const names = async () => (await kept()).meta.map((row) => row.key).sort();
  code = await showCode();
  const before = await names();
  await stranger(300);
  same("three hundred wrong codes of a stranger's write nothing down", await names(), before);
  const page = await one.openPage();
  check("close nothing", page.status === 200 && /<form/.test(page.text), page.status);
  check("and the code HITList shows is still good", goesOn(await tryCode(code)));
  code = await showCode();
  await stranger(1_000);
  check("a thousand end a code, so nobody guesses at one for ever", !goesOn(await tryCode(code)));
  check("the next is good at once", goesOn(await tryCode(await showCode())));
});

inMain("tokens", async () => {
  const one = new FakeClaude(ADDRESS);
  await one.discover();
  await one.register();
  const other = new FakeClaude(ADDRESS);
  await other.discover();
  await other.register();
  const grant = async () => {
    one.authorizeURL();
    return secret(one.wayBack(await one.typeCode(await showCode())).searchParams.get("code"));
  };
  let code = await grant();
  const refused = async (name, answer, error = "invalid_grant", status_ = 400) => {
    const { status: got, json } = await answer;
    same(`${name}: ${error}`, [got, json && json.error, json && json.access_token], [status_, error, undefined]);
  };
  await refused("another verifier", one.exchange(code, { code_verifier: crypto.randomBytes(32).toString("base64url") }));
  await refused("no verifier", one.exchange(code, { code_verifier: null }), "invalid_request");
  await refused("the challenge for the verifier", one.exchange(code, { code_verifier: crypto.createHash("sha256").update(one.verifier).digest("base64url") }));
  await refused("another app's client_id", one.exchange(code, { client_id: other.client }));
  await refused("a client_id that is none", one.exchange(code, { client_id: "nobody" }), "invalid_client", 401);
  await refused("no client_id", one.exchange(code, { client_id: null }), "invalid_request");
  await refused("another way back", one.exchange(code, { redirect_uri: "https://claude.ai/other" }));
  await refused("another resource", one.exchange(code, { resource: "https://elsewhere.example/mcp" }), "invalid_target");
  await refused("another grant_type", one.exchange(code, { grant_type: "password" }), "unsupported_grant_type");
  await refused("client_credentials", one.exchange(code, { grant_type: "client_credentials" }), "unsupported_grant_type");
  await refused("a code nobody gave", one.exchange(crypto.randomBytes(32).toString("base64url")));
  await refused("a code that is a mouthful", one.exchange(`' OR 1=1 --${"x".repeat(5000)}`));
  const body = form({ grant_type: "authorization_code", client_id: one.client, code, code_verifier: one.verifier, redirect_uri: one.callback, resource: ADDRESS });
  const send = (text, type = "application/x-www-form-urlencoded") => ask(one.server.token_endpoint, { method: "POST", headers: { "Content-Type": type }, body: text });
  await refused("a parameter twice", send(`${body}&code=${code}`), "invalid_request");
  await refused("sent as JSON", send(JSON.stringify(Object.fromEntries(new URLSearchParams(body))), "application/json"), "invalid_request", 415);
  await refused("over 16 KB", send(`${body}&x=${"y".repeat(17_000)}`), "invalid_request", 413);
  const started = Date.now();
  const first = await send(body, "application/x-www-form-urlencoded; charset=UTF-8");
  check("none of these used it up: the right request gets tokens", first.status === 200, first.text);
  check("well inside Claude's ten seconds", Date.now() - started < 3000, Date.now() - started);
  same("as OAuth has them", [Object.keys(first.json).sort(), first.json.token_type, first.json.expires_in, first.headers["cache-control"], first.headers["content-type"]],
    [["access_token", "expires_in", "refresh_token", "token_type"], "Bearer", 3600, "no-store", "application/json"]);
  secret(first.json.access_token);
  secret(first.json.refresh_token);
  one.keep(first);
  same("the access token opens /mcp", (await one.rpc("ping", {})).status, 200);
  const dump = JSON.stringify(await kept());
  check("only hashes are kept: no token, no code", ![...secrets].some((value) => value.length >= 8 && !/TASKWORDS/.test(value) && dump.includes(value)));

  await refused("the code a second time", one.exchange(code));
  same("ends the sign-in it gave", (await one.rpc("ping", {})).status, 401);
  await refused("its refresh token too", one.refresh());
  code = await grant();
  const race = await Promise.all(Array.from({ length: 6 }, () => one.exchange(code)));
  same("six at once with one code: one gets tokens", race.filter((answer) => answer.status === 200).length, 1);
  one.keep(race.find((answer) => answer.status === 200));
  same("and, the code used twice, they are ended", (await one.rpc("ping", {})).status, 401);
  code = await grant();
  await clock(5 * MINUTE + 1000);
  await refused("a code after five minutes", one.exchange(code));
  await clock(0);

  // Renewing.
  const it = await claude();
  const old = { ...it.tokens };
  same("a renewal gives a new pair", [(await it.refresh()).status, it.tokens.access !== old.access, it.tokens.refresh !== old.refresh], [200, true, true]);
  const lost = await it.refresh(old.refresh, { keep: false });
  same("the old one again at once (an answer lost on the way) gives another", lost.status, 200);
  secret(lost.json.access_token);
  secret(lost.json.refresh_token);
  await clock(9 * MINUTE);
  const third = await it.refresh(old.refresh);
  same("nine minutes on, still", third.status, 200);
  same("and what it gave goes on", (await it.refresh()).status, 200);
  same("one of the others, after that: two hold this sign-in, so it ends", (await it.refresh(lost.json.refresh_token, { keep: false })).json.error, "invalid_grant");
  same("for both", [(await it.rpc("ping", {})).status, (await it.refresh()).json.error], [401, "invalid_grant"]);
  await clock(0);

  const late = await claude();
  const before = late.tokens.refresh;
  await late.refresh();
  await clock(11 * MINUTE);
  await refused("a used one after eleven minutes", late.refresh(before, { keep: false }));
  same("ends the sign-in", [(await late.rpc("ping", {})).status, (await late.refresh()).json.error], [401, "invalid_grant"]);
  await clock(0);

  const long = await claude();
  await clock(59 * MINUTE);
  same("an access token lives an hour", (await long.rpc("ping", {})).status, 200);
  await clock(61 * MINUTE);
  const ended = await long.rpc("ping", {});
  check("and then gets the 401 that has Claude renew it", ended.status === 401 && /error="invalid_token"/.test(ended.headers["www-authenticate"]));
  same("which it can", [(await long.refresh()).status, (await long.rpc("ping", {})).status], [200, 200]);
  await clock(179 * DAY);
  same("a refresh token lives 180 days from its last use", (await long.refresh()).status, 200);
  await clock(358 * DAY);
  same("each use begins them again", (await long.refresh()).status, 200);
  await clock(539 * DAY);
  await refused("181 days without", long.refresh());
  same("status names no app that can't come back", (await status()).apps.length, 0);
  await clock(0);

  const mine = await claude();
  await refused("another app's client_id with a refresh token", mine.tokenRequest({ grant_type: "refresh_token", refresh_token: mine.tokens.refresh, client_id: other.client }));
  await refused("an access token for a refresh token", mine.refresh(mine.tokens.access));
  await refused("no refresh token", mine.tokenRequest({ grant_type: "refresh_token" }), "invalid_request");
  same("a refresh token for an access token: 401", (await mine.rpc("ping", {}, { token: mine.tokens.refresh })).status, 401);
  same("and its own is still good", (await mine.rpc("ping", {})).status, 200);
  const otherHost = RELAY.replace("127.0.0.1", "localhost").replace("http://", "");
  same("a token is for the address it was given for, and no other of this relay's", (await mine.rpc("ping", {}, { headers: { Host: otherHost } })).status, 401);
  const two = await Promise.all(Array.from({ length: 5 }, () => mine.refresh(mine.tokens.refresh, { keep: false })));
  same("five renewals at once with one token: each answered, as a lost answer is", two.map((answer) => answer.status), [200, 200, 200, 200, 200]);
  for (const answer of two) { secret(answer.json.access_token); secret(answer.json.refresh_token); }

  // Revoking.
  same("revoking a token nobody knows: 200", (await mine.revoke(crypto.randomBytes(32).toString("base64url"))).status, 200);
  await ask(mine.server.revocation_endpoint, { method: "POST", headers: { "Content-Type": "application/x-www-form-urlencoded" }, body: form({ token: mine.tokens.refresh, client_id: other.client }) });
  same("another app can't revoke it", (await mine.rpc("ping", {})).status, 200);
  same("revoked by its refresh token: over", [(await mine.revoke()).status, (await mine.rpc("ping", {})).status, (await mine.refresh()).json.error], [200, 401, "invalid_grant"]);
  const byAccess = await claude();
  await byAccess.revoke(byAccess.tokens.access);
  same("or by its access token", (await byAccess.refresh()).json.error, "invalid_grant");
  const loop = await claude();
  const answers = [];
  for (let i = 0; i < 125; i += 1) answers.push(await loop.refresh(loop.tokens.refresh));
  same("a client that renews without end is told to wait, never that it is signed out", [answers[119].status, answers[121].status, answers[121].json.error, answers[121].headers["retry-after"]],
    [200, 429, "temporarily_unavailable", "60"]);
  same("and is still signed in", (await loop.rpc("ping", {})).status, 200);
});

inMain("MCP", async () => {
  const it = await mac().connect();
  const one = await claude();
  for (const version of ["2025-11-25", "2025-06-18", "2025-03-26"]) {
    same(`initialize with ${version}: the same back`, (await one.initialize(version)).protocolVersion, version);
  }
  const hello = await one.initialize("2031-01-01");
  same("with a version it doesn't know: its newest", hello.protocolVersion, "2025-11-25");
  same("who it is", hello.serverInfo, { name: "hitlist", title: "HITList", version: "1.0.1 (39)", icons: [{ src: `${RELAY}/icon.png`, mimeType: "image/png", sizes: ["128x128"] }] });
  same("tools, and nothing it hasn't", hello.capabilities, { tools: { listChanged: false } });
  same("HITList's own instructions", hello.instructions, INSTRUCTIONS);
  const listed = await one.rpc("tools/list", {});
  same("tools/list: as HITList gave them, untouched", listed.json.result, { tools: TOOLS });
  check("one JSON answer, no stream and no session", /^application\/json/.test(listed.headers["content-type"]) && listed.headers["mcp-session-id"] === undefined);
  same("ping", (await one.rpc("ping")).json.result, {});
  const text = await one.post({ jsonrpc: "2.0", id: "a-string", method: "ping" });
  same("an id that is a string comes back", text.json.id, "a-string");
  const notified = await one.post({ jsonrpc: "2.0", method: "notifications/cancelled", params: { requestId: 1 } });
  same("a notification: 202, no body", [notified.status, notified.text], [202, ""]);
  same("an answer to something never asked: 202", (await one.post({ jsonrpc: "2.0", id: 9, result: {} })).status, 202);
  const unknown = await one.rpc("resources/list", {});
  same("a method it doesn't have", [unknown.status, unknown.json.error.code], [200, -32601]);
  for (const method of ["GET", "DELETE", "PUT", "HEAD"]) {
    const answer = await ask(ADDRESS, { method, headers: { Authorization: `Bearer ${one.tokens.access}`, Accept: "text/event-stream" } });
    same(`${method} once signed in: 405`, [answer.status, answer.headers.allow], [405, "POST"]);
  }

  // How a Claude that speaks 2026-07-28 first finds out (that specification: "Backward Compatibility").
  const modern = await one.post({ jsonrpc: "2.0", id: 1, method: "server/discover", params: { _meta: { "io.modelcontextprotocol/protocolVersion": "2026-07-28" } } }, { headers: { "MCP-Protocol-Version": "2026-07-28" } });
  check("a newer protocol's request: 400, by no error of the newer one, so the client begins with initialize", modern.status === 400 && modern.json.error.code === -32000 && !("data" in modern.json.error), modern.text);
  same("and initialize is let through whatever the header says", (await one.post({ jsonrpc: "2.0", id: 1, method: "initialize", params: { protocolVersion: "2025-11-25" } }, { headers: { "MCP-Protocol-Version": "2026-07-28" } })).status, 200);
  same("no version header: taken for 2025-03-26", (await one.rpc("ping", {}, { headers: { "MCP-Protocol-Version": undefined } })).status, 200);

  const batch = [{ jsonrpc: "2.0", id: 1, method: "ping" }, { jsonrpc: "2.0", method: "notifications/initialized" }, { jsonrpc: "2.0", id: 2, method: "nothing" }];
  const old = await one.post(batch, { headers: { "MCP-Protocol-Version": "2025-03-26" } });
  same("a batch, as 2025-03-26 has it: an answer to each that wants one", old.json.map((answer) => [answer.id, answer.error?.code ?? null]), [[1, null], [2, -32601]]);
  same("a batch of notifications: 202", (await one.post([batch[1]], { headers: { "MCP-Protocol-Version": "2025-03-26" } })).status, 202);
  same("a batch since then: 400", (await one.post(batch)).status, 400);
  same("an empty one, and one of twenty-one: 400", [(await one.post([], { headers: { "MCP-Protocol-Version": undefined } })).status, (await one.post(Array(21).fill(batch[0]), { headers: { "MCP-Protocol-Version": undefined } })).status], [400, 400]);

  const bad = async (name, body, want, options) => {
    const answer = await one.post(body, options);
    same(name, [answer.status, answer.json && answer.json.error && answer.json.error.code], want);
  };
  await bad("not JSON", "{\"jsonrpc\":", [400, -32700]);
  await bad("not UTF-8", Buffer.from([0x7b, 0xff, 0xfe, 0x7d]).toString("latin1"), [400, -32700]);
  await bad("a number", "5", [400, -32600]);
  await bad("null", "null", [400, -32600]);
  await bad("no jsonrpc", { id: 1, method: "ping" }, [400, -32600]);
  await bad("no method", { jsonrpc: "2.0", id: 1 }, [400, -32600]);
  await bad("an id that is null", { jsonrpc: "2.0", id: null, method: "ping" }, [400, -32600]);
  await bad("an id that is an object", { jsonrpc: "2.0", id: {}, method: "ping" }, [400, -32600]);
  await bad("params that are a list", { jsonrpc: "2.0", id: 1, method: "tools/call", params: [] }, [200, -32602]);
  await bad("arguments that are text", { jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "find_tasks", arguments: "x" } }, [200, -32602]);
  await bad("a tool there is none of", { jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "delete_everything" } }, [200, -32602]);
  await bad("a tool named like a thing of the language's", { jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "constructor" } }, [200, -32602]);
  await bad("no tool", { jsonrpc: "2.0", id: 1, method: "tools/call", params: {} }, [200, -32602]);
  await bad("a second page of tools", { jsonrpc: "2.0", id: 1, method: "tools/list", params: { cursor: "x" } }, [200, -32602]);
  await bad("said to be a form", form({ a: 1 }), [415, -32600], { headers: { "Content-Type": "application/x-www-form-urlencoded" } });
  await bad("nested a hundred thousand deep", `{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"find_tasks","arguments":{"a":${"[".repeat(100_000)}${"]".repeat(100_000)}}}}`, [400, -32600]);
  await bad("over 256 KB", { jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "find_tasks", arguments: { filter: "x".repeat(256 * 1024) } } }, [413, -32600]);
  same("the relay is none the worse", (await one.rpc("ping")).status, 200);
  same("and nothing of that reached the device", it.heard("offer").length, 0);
  const large = "x".repeat(250 * 1024);
  const echo = await one.call("find_tasks", { filter: large });
  check("just under it goes through whole", JSON.parse(words(echo)[0]).with.filter === large);

  const from = async (origin) => (await one.rpc("ping", {}, { headers: { Origin: origin } })).status;
  same("a page of another origin: 403", [await from("https://evil.example"), await from("https://claude.ai.evil.example"), await from("http://claude.ai"), await from("null")], [403, 403, 403, 403]);
  same("Claude's own, this relay's, a tool on this computer", [await from("https://claude.ai"), await from("https://claude.com"), await from("https://api.anthropic.com"), await from(RELAY), await from("http://localhost:6274")], [200, 200, 200, 200, 200]);
});

inMain("a device's socket", async () => {
  const refuse = async (name, query, want, headers = {}) => {
    const answer = await RawSocket.open(`${RELAY}/connector/socket${query}`, { Authorization: `Bearer ${KEY}`, ...headers });
    same(name, answer.status ?? "opened", want);
  };
  await refuse("no key: 401", "?device=a&platform=macOS", 401, { Authorization: "" });
  await refuse("a wrong key: 401", "?device=a&platform=macOS", 401, { Authorization: `Bearer ${"0".repeat(64)}` });
  const one = await claude();
  await refuse("Claude's token: 401", "?device=a&platform=macOS", 401, { Authorization: `Bearer ${one.tokens.access}` });
  await refuse("no device: 400", "?platform=macOS", 400);
  await refuse("a device's name that is too long: 400", `?device=${"a".repeat(129)}&platform=macOS`, 400);
  await refuse("no platform: 400", "?device=a", 400);
  await refuse("a platform there is none of: 400", "?device=a&platform=Windows", 400);
  same("not a WebSocket: 426", (await keyed("GET", "/connector/socket?device=a&platform=macOS")).status, 426);

  const quiet = mac({ device: "mac-quiet", manual: true });
  await quiet.open();
  open.add(quiet);
  quiet.send({ type: "take", id: "x" });
  quiet.send({ type: "copy", asOf: new Date().toISOString(), text: "said before hello" });
  quiet.send("ping");
  await quiet.until(() => quiet.pongs === 1, "pong");
  same("a ping is answered; nothing else counts before hello", [quiet.frames, (await status()).copy], [[], null]);

  const it = await mac({ definitions: "hash-A", app: "1.0.2 (40)" }).connect();
  check("hello is answered welcome, and what the relay lacks is asked for", isDeepStrictEqual(it.wanted, ["definitions"]) || isDeepStrictEqual(it.wanted, []), JSON.stringify(it.wanted));
  await until(async () => (await one.initialize()).serverInfo.version === "1.0.2 (40)", "the newer app's tools");
  const again = await phone({ definitions: "hash-A", app: "1.0.2 (40)" }).connect();
  same("the same tools: nothing asked", again.wanted, []);
  const older = await phone({ device: "iphone-old", definitions: "hash-old", app: "1.0.1 (39)" }).connect();
  same("an older app's: nothing asked", older.wanted, []);
  older.giveDefinitions();
  const renamed = TOOLS.map((tool) => ({ ...tool, title: `${tool.title}!` }));
  const newer = await phone({ device: "ipad-1", platform: "iPadOS", definitions: "hash-B", app: "1.1.0 (2)", tools: renamed, instructions: "Newer words." }).connect();
  same("a newer app's: asked", newer.wanted, ["definitions"]);
  await until(async () => (await one.initialize()).serverInfo.version === "1.1.0 (2)", "the newest app's tools");
  same("Claude has the newest app's tools and words, not the older's", [(await one.list())[0].title, (await one.initialize()).instructions], ["Overview!", "Newer words."]);
  const debug = await phone({ device: "ipad-2", platform: "iPadOS", definitions: "hash-C", app: "1.1.0 (2)", tools: TOOLS, instructions: INSTRUCTIONS }).connect();
  same("the same version with other tools (a build in the making): asked", debug.wanted, ["definitions"]);
  await until(async () => (await one.initialize()).instructions === INSTRUCTIONS, "those tools");
  for (const bad of [{ tools: [] }, { tools: "x" }, { tools: [{ name: "a b", inputSchema: {} }] }, { tools: [{ name: "x" }] }, { hash: 5 }]) {
    debug.send({ type: "definitions", hash: "hash-D", instructions: "bad", tools: TOOLS, ...bad });
  }
  debug.send("ping");
  await debug.until(() => debug.pongs === 1, "pong");
  same("tools that can't be read change nothing", (await one.initialize()).instructions, INSTRUCTIONS);

  // What status says of devices.
  const marked = secret(`SEESWORDS${crypto.randomBytes(4).toString("hex")} and `);
  await phone({ device: "iphone-2", sees: marked + "a".repeat(300) }).connect();
  await phone({ device: "iphone-3", sees: null }).connect();
  let state = await status();
  same("each device: what it is, whether it is there, what it lets Claude see", state.devices.find((one_) => one_.device === "mac-1"),
    { device: "mac-1", platform: "macOS", connected: true, lastSeenAt: state.devices.find((one_) => one_.device === "mac-1").lastSeenAt, sees: "All tasks but @private" });
  same("what it sees is cut at 120 characters, and null from an app that doesn't say", ["iphone-2", "iphone-3"].map((name) => state.devices.find((one_) => one_.device === name).sees?.length ?? null), [120, null]);
  const moments = state.devices.map((one_) => Date.parse(one_.lastSeenAt));
  same("the one heard last is first", moments, [...moments].sort((a, b) => b - a));
  const sent = Date.now();
  it.send("ping");
  await it.until(() => it.pongs === 1, "pong");
  state = await status();
  check("a ping alone moves a device up: it was heard", state.devices[0].device === "mac-1" && Date.parse(state.devices[0].lastSeenAt) >= sent - 1000, JSON.stringify(state.devices[0]));
  it.hello({ sees: "Only tasks with @claude" });
  await it.next("welcome");
  same("hello again on the same socket says what has changed", (await status()).devices.find((one_) => one_.device === "mac-1").sees, "Only tasks with @claude");

  const twin = await mac().connect();
  const { code } = await it.untilClosed();
  same("the same device again: the older socket is closed (4001)", code, 4001);
  same("one device still", (await status()).devices.filter((one_) => one_.device === "mac-1" && one_.connected).length, 1);
  twin.close();
  await twin.untilClosed();
  state = await until(async () => { const now = await status(); return now.devices.find((one_) => one_.device === "mac-1" && !one_.connected) ? now : null; }, "the Mac to be gone");
  check("gone, it is still listed, with when it was last heard", Date.parse(state.devices.find((one_) => one_.device === "mac-1").lastSeenAt) > Date.now() - MINUTE);
  await clock(61 * DAY);
  check("sixty days later it isn't", !(await status()).devices.some((one_) => one_.device === "mac-1"));
  await clock(0);

  // A phone that lost its network, or is frozen, never answers the relay's goodbye: what is left of its connections (each
  // closed as it came again) keeps nobody out.
  const frozen = [];
  for (let i = 0; i < 64; i += 1) {
    const left = await phone({ device: "iphone-frozen" }).connect();
    left.socket.line.pause();
    frozen.push(left);
  }
  const next = mac({ device: "mac-next" });
  same("a phone that came sixty-four times and never hung up: the next device still gets in", (await next.open()).status ?? "opened", "opened");
  for (const left of [...frozen, next]) if (left.socket) left.cut();
  const crowd = [];
  let refusal = null;
  while (!refusal && crowd.length < 80) {
    const one_ = mac({ device: `mac-crowd-${crowd.length}` });
    const answer = await one_.open();
    if (answer.socket) crowd.push(one_);
    else refusal = answer;
  }
  same("more than sixty-four open at once: refused", refusal && refusal.status, 503);
  for (const one_ of crowd) one_.cut();
  await until(async () => {
    const answer = await next.open();
    if (answer.socket) next.cut();
    return answer.socket;
  }, "room again");

  const future = mac({ device: "mac-future" });
  await future.open();
  future.hello({ protocol: 2 });
  same("another protocol: closed (4002)", (await future.untilClosed()).code, 4002);
  const junk = async (name, send, want) => {
    const bad = mac({ device: "mac-junk" });
    await bad.connect();
    send(bad);
    same(name, (await bad.untilClosed()).code, want);
  };
  await junk("bytes: closed (1003)", (bad) => bad.socket.binary(Buffer.from([1, 2, 3])), 1003);
  await junk("not JSON: closed (1007)", (bad) => bad.send("{"), 1007);
  await junk("a list: closed (1007)", (bad) => bad.send("[]"), 1007);
  const later = await mac({ device: "mac-later" }).connect();
  later.send({ type: "something-new", id: 5 });
  later.send({ type: "take" });
  later.send({ type: "result", id: 7, text: 5 });
  later.send("ping");
  await later.until(() => later.pongs === 1, "pong");
  check("a frame of a type or a shape it doesn't know: passed over", !later.closed);
});

inMain("a question and a change", async () => {
  const it = await mac({ manual: true }).connect();
  const one = await claude();
  const filter = task("today & #Errands");
  let answer = one.call("find_tasks", { filter, limit: 3 });
  const offer = await it.next("offer");
  same("a question is offered: the tool and its arguments as Claude sent them, and that it only reads", [offer.tool, offer.arguments, offer.readOnly], ["find_tasks", { filter, limit: 3 }, true]);
  check("with when Claude asked", Math.abs(Date.parse(offer.askedAt) - Date.now()) < MINUTE, offer.askedAt);
  same("no go before take", it.heard("go").length, 0);
  it.take(offer.id);
  same("take is answered go", (await it.next("go")).id, offer.id);
  const text = `{"tasks":["${task("“Käse”, 牛乳, 🥛, </script> \\u0000 \\n")}"]}\n`;
  it.finish(offer.id, text);
  same("what HITList said goes to Claude untouched, as one text block", await answer, { content: [{ type: "text", text }], isError: false });

  answer = one.call("add_tasks", { tasks: [{ text: task() }] });
  const change = await it.next("offer");
  same("a change says that it isn't only reading", [change.tool, change.readOnly], ["add_tasks", false]);
  it.take(change.id);
  await it.next("go", change.id);
  it.finish(change.id, "no Group is called that", true);
  same("HITList's own no stays a no", await answer, { content: [{ type: "text", text: "no Group is called that" }], isError: true });
  same("a change answered at once leaves nothing behind", (await kept()).calls, []);
  it.take(change.id);
  same("a take for what is over: gone", (await it.next("gone")).id, change.id);
  it.result(change.id, "again");
  answer = one.call("get_overview");
  const third = await it.next("offer");
  it.take(third.id);
  await it.next("go", third.id);
  it.result(third.id, { not: "text" });
  check("an answer that isn't text is said to be none", (await answer).isError);
  same("a tool with no arguments is offered with none", third.arguments, {});

  // Claude hangs up (a closed chat, a lost network): what was begun is ended all the same, and nothing is left hanging.
  const hangUp = (name, given = {}) => {
    const body = JSON.stringify({ jsonrpc: "2.0", id: 1, method: "tools/call", params: { name, arguments: given } });
    const line = http.request(ADDRESS, { method: "POST", agent: false, headers: { Authorization: `Bearer ${one.tokens.access}`,
      "Content-Type": "application/json", "Content-Length": Buffer.byteLength(body) } });
    line.on("error", () => {});
    line.end(body);
    return line;
  };
  let line = hangUp("add_tasks");
  let left = await it.next("offer");
  line.destroy();
  it.take(left.id);
  await it.next("go", left.id);
  it.finish(left.id, "done, and nobody hears it");
  line = hangUp("add_tasks");
  left = await it.next("offer");
  it.take(left.id);
  await it.next("go", left.id);
  line.destroy();
  it.finish(left.id, "done, and nobody hears it");
  await until(async () => (await kept()).calls.length === 0, "both to be over");
  check("Claude hangs up in the middle: the change is done once, and nothing is left hanging", it.heard("go").length === new Set(it.heard("go").map((frame) => frame.id)).size);

  it.manual = false;
  const together = await Promise.all(Array.from({ length: 12 }, (_, i) => one.call(i % 2 ? "find_tasks" : "add_tasks", { n: i })));
  same("twelve at once: each gets its own answer", together.map((result) => JSON.parse(words(result)[0]).with.n), Array.from({ length: 12 }, (_, i) => i));
  const done = it.did.map((one_) => one_.id);
  same("and each was done once", new Set(done).size, done.length);
  const state = await status();
  same("status: the app by its name, since when, last used", [state.apps.length, state.apps[0].name, Object.keys(state.apps[0]).sort()], [1, "Claude", ["lastUsedAt", "name", "since"]]);
});

inMain("which device is asked", async () => {
  const one = await claude();
  const asked = async (name = "find_tasks") => JSON.parse(words(await one.call(name, {}))[0]).device;
  const iphone = await phone().connect();
  const ipad = await phone({ device: "ipad-1", platform: "iPadOS" }).connect();
  // The runtime stamps a ping with a clock some milliseconds behind: until status has heard it last, it is sent again.
  const heardLast = (it) => until(async () => {
    const pongs = it.pongs + 1;
    it.send("ping");
    await it.until(() => it.pongs === pongs, "pong");
    return (await status()).devices[0].device === it.device;
  }, `${it.device} to be the one heard last`);
  same("of two that are no Mac, the one heard last", await asked(), "ipad-1");
  await heardLast(iphone);
  same("a ping counts as heard", await asked(), "iphone-1");
  await mac().connect();
  same("a Mac before both", await asked(), "mac-1");
  // The iPhone does a change while the Mac is away.
  const macs = [...open].find((it) => it.device === "mac-1");
  macs.close();
  await macs.untilClosed();
  await until(async () => (await status()).devices.some((it) => it.device === "mac-1" && !it.connected), "the Mac to be gone");
  await heardLast(iphone);
  same("a change on the iPhone", await asked("add_tasks"), "iphone-1");
  await mac().connect();
  same("Claude sees its own changes: the iPhone is asked, before the Mac", await asked(), "iphone-1");
  await clock(9 * MINUTE);
  same("nine minutes on, still", await asked(), "iphone-1");
  await clock(11 * MINUTE);
  same("after ten, the Mac", await asked(), "mac-1");
  same("ipad-1 has had no part in it since", ipad.did.length, 1);
  await clock(0);
  const last = [...open].find((it) => it.device === "mac-1" && !it.closed);
  last.bye();
  last.send("ping");
  await last.until(() => last.pongs === 1, "pong");
  check("bye: nothing more is offered to that socket", (await asked()) !== "mac-1");
  check("nor is it called connected", !(await status()).devices.find((it) => it.device === "mac-1").connected);
  await door({ times: { take: 500 }, forget: true });
  const leaving = await mac({ device: "mac-2", manual: true }).connect();
  const passing = one.call("find_tasks", {});
  await leaving.next("offer");
  leaving.bye();
  await passing;
  leaving.send("ping");
  await leaving.until(() => leaving.pongs === 1, "pong");
  await one.call("find_tasks", {});
  same("said while an offer stood, it holds for the next one too", leaving.heard("offer").length, 1);
  await clock(70 * DAY);
  await door({ sweep: true });
  await clock(0);
  check("a device whose socket has been open for months is still listed", (await status()).devices.some((it) => it.device === "iphone-1" && it.connected));
});

inMain("devices that fall silent, or go, at each step", async () => {
  const one = await claude();
  const macOne = await mac({ manual: true }).connect();
  const iphone = await phone().connect();
  await times({ take: 400 });
  let answer = await one.call("find_tasks", {});
  same("no take in time: the next device is asked", JSON.parse(words(answer)[0]).device, "iphone-1");
  const passed = await macOne.next("offer");
  same("and the first hears that it is gone", (await macOne.next("gone")).id, passed.id);
  macOne.take(passed.id);
  same("a take after that: gone", (await macOne.next("gone")).id, passed.id);
  same("never go", macOne.heard("go").length, 0);

  // Silent once, a device comes after those that answer, until it is heard again.
  answer = await one.call("find_tasks", {});
  check("heard since (its take), the Mac is asked first again", macOne.heard("offer").length === 2 && JSON.parse(words(answer)[0]).device === "iphone-1");
  answer = await one.call("find_tasks", {});
  same("not heard since: the iPhone is asked at once", [macOne.heard("offer").length, JSON.parse(words(answer)[0]).device], [2, "iphone-1"]);

  // Slow, but the only one: its take still counts while nobody else has the call.
  iphone.close();
  await iphone.untilClosed();
  await times({ take: 200, come: 20_000 });
  macOne.send("ping");
  await macOne.until(() => macOne.pongs === 1, "pong");
  macOne.unread.length = 0;
  const slow = one.call("find_tasks", {});
  const waits = await macOne.next("offer");
  await new Promise((resolve) => setTimeout(resolve, 600)); // three times `take`: proved is that this is not too late
  macOne.take(waits.id);
  await macOne.next("go", waits.id);
  macOne.finish(waits.id, "late, but here");
  same("a slow device's take counts while nobody else has the call", words(await slow), ["late, but here"]);

  // Its socket cut, at each step.
  await times({});
  const cutBefore = await mac({ device: "mac-cut", manual: true }).open();
  check("a socket cut before hello is nobody", Boolean(cutBefore.socket));
  cutBefore.socket.cut();
  const second = await phone().connect();
  macOne.send("ping");
  await macOne.until(() => macOne.pongs === 2, "pong");
  macOne.unread.length = 0;
  const pending = one.call("find_tasks", {});
  await macOne.next("offer");
  let started = Date.now();
  macOne.cut();
  answer = await pending;
  same("cut after the offer: the next device, at once", JSON.parse(words(answer)[0]).device, "iphone-1");
  check("without waiting the offer out", Date.now() - started < 2000, Date.now() - started);

  /// A call that this device, heard just now, has taken and been told to do.
  const taken = async (it, name, args = {}) => {
    it.unread.length = 0;
    const pongs = it.pongs + 1;
    it.send("ping");
    await it.until(() => it.pongs >= pongs, "pong");
    const pending_ = one.call(name, args);
    const offer = await it.next("offer");
    it.take(offer.id);
    await it.next("go", offer.id);
    return { pending: pending_, offer };
  };
  const macTwo = await mac({ manual: true }).connect();
  let given = await taken(macTwo, "find_tasks");
  started = Date.now();
  macTwo.cut();
  same("a question whose device goes after go: another answers it", JSON.parse(words(await given.pending)[0]).device, "iphone-1");
  check("at once", Date.now() - started < 5000, Date.now() - started);

  await times({ question: 400 });
  const macThree = await mac({ manual: true }).connect();
  given = await taken(macThree, "find_tasks");
  same("one that says nothing after go, its socket open: another answers", JSON.parse(words(await given.pending)[0]).device, "iphone-1");
  same("and it hears that the question is gone", (await macThree.next("gone")).id, given.offer.id);

  // A change: never another device, whatever happens to the first.
  await times({ change: 600 });
  const offeredTo = (it, id) => it.heard("offer").filter((frame) => frame.id === id).length;
  const words_ = task("call the plumber");
  given = await taken(macThree, "add_tasks", { tasks: [{ text: words_ }] });
  answer = await given.pending;
  same("a change whose device says nothing after go: HITList may have done this", [answer.isError, /may have done this/.test(words(answer)[0]) && /Look before asking again/.test(words(answer)[0])], [true, true]);
  same("no other device was offered it", offeredTo(second, given.offer.id), 0);
  same("nor does it wait", (await status()).waiting, 0);
  macThree.finish(given.offer.id, `added after all: ${words_}`);
  answer = await one.call("get_overview");
  const news = words(answer)[1] || "";
  check("it says later how it went: Claude hears with its next answer", /add_tasks, asked at .*: done/.test(news) && news.includes("added after all"), JSON.stringify(answer));
  same("once", words(await one.call("get_overview")).length, 1);

  given = await taken(macThree, "complete_tasks", { ids: ["1"] });
  macThree.cut();
  answer = await given.pending;
  check("a change whose device goes after go: the same", answer.isError && /may have done this/.test(words(answer)[0]));
  same("no other device was offered it either", offeredTo(second, given.offer.id), 0);

  await times({});
  const macFour = await mac({ manual: true }).connect();
  same("the device back, it isn't offered again", macFour.heard("offer").length, 0);
  given = await taken(macFour, "add_tasks", { tasks: [] });
  macFour.cut();
  const macFive = await mac({ manual: true }).connect();
  macFive.offers.set(given.offer.id, given.offer);
  second.result(given.offer.id, "I did it");
  macFive.finish(given.offer.id, "done as the line was down");
  same("a device that lost its line, came back and says it did the change: that is the answer, and no other's word", await given.pending,
    { content: [{ type: "text", text: "done as the line was down" }], isError: false });
  same("offered once in all", [macFive, macFour, second].reduce((n, it) => n + offeredTo(it, given.offer.id), 0), 1);
});

inMain("nobody there: the devices are woken, and one that comes late", async () => {
  const token = () => crypto.randomBytes(32).toString("hex");
  const tokens = { mac: token(), iphone: token(), retired: token() };
  const pushes = async (one, claudes = true) => (await ask(`${APPLE}/__fake/log`)).json.pushes.filter((push) => push.token === one && push.claude === claudes);
  const fake = (mode) => ask(`${APPLE}/__fake/mode`, { method: "POST", body: JSON.stringify(mode), headers: { "Content-Type": "application/json" } });
  const claim = (name, platform, one) => keyed("POST", "/inbox/claim", { device: name, push: { token: one, environment: "development", platform } });
  await claim("mac-1", "macOS", tokens.mac);
  await claim("iphone-1", "iOS", tokens.iphone);
  await claim("ipad-old", "iPadOS", tokens.retired);
  await fake({ apns: { [tokens.retired]: [410, "Unregistered"] }, apnsDelayFor: { [tokens.mac]: 1500, [tokens.iphone]: 1500 } });
  const seed = await mac().connect();
  seed.close();
  await seed.untilClosed();
  const one = await claude();
  const pending = one.call("find_tasks", {});
  await until(async () => (await pushes(tokens.mac)).length === 1 && (await pushes(tokens.iphone)).length === 1, "both wake-ups");
  const [[a], [b]] = [await pushes(tokens.mac), await pushes(tokens.iphone)];
  same("every device is woken, as Apple asks, with claude beside inbox", [a.problems, b.problems], [[], []]);
  check("at once: neither waits for the other's answer", Math.abs(a.at - b.at) < 1200, Math.abs(a.at - b.at));
  const late = await phone().connect();
  same("the call waited, and the one that comes gets it", JSON.parse(words(await pending)[0]).device, "iphone-1");
  late.close();
  await late.untilClosed();
  await fake({ apnsDelayFor: {} });

  await times({ come: 300 });
  await one.call("find_tasks", {});
  await until(async () => (await pushes(tokens.iphone)).length === 2, "the iPhone, which had come");
  same("asked again within twenty seconds: the iPhone had come when it was woken, and is woken again; the Mac hadn't, and isn't", [(await pushes(tokens.mac)).length, (await pushes(tokens.iphone)).length], [1, 2]);
  await keyed("POST", "/__test/clock", { offsetMs: 21_000 });
  await one.call("find_tasks", {});
  await until(async () => (await pushes(tokens.mac)).length === 2 && (await pushes(tokens.iphone)).length === 3, "both again");
  same("after them, both again; one Apple has retired only once", [(await pushes(tokens.retired)).length, (await pushes(tokens.mac)).length], [1, 2]);

  // The ring's own wake-ups, straight after: its spacing hasn't moved.
  const ring = (await keyed("GET", "/inbox/status")).json.push.byDevice;
  same("the ring's own count of wake-ups knows nothing of it", ring.filter((it) => it.device !== "ipad-old").map((it) => [it.lastPushAt, it.lastError]), [[null, null], [null, null]]);
  await keyed("POST", "/inbox/test");
  await until(async () => (await pushes(tokens.mac, false)).length === 1, "the ring's wake-up");
  check("a capture of the ring's, a moment later, wakes the Mac as ever", true);
  same("and doesn't wake the iPhone yet, as ever", (await pushes(tokens.iphone, false)).length, 0);
  const waiting = (await keyed("POST", "/inbox/claim", { device: "mac-1" })).json.items;
  await keyed("POST", "/inbox/ack", { ids: waiting.map((item) => item.id) });
  const connected = await mac().connect();
  const before = (await pushes(tokens.mac)).length;
  await keyed("POST", "/__test/clock", { offsetMs: 90_000 });
  await one.call("find_tasks", {});
  same("a device there: nobody is woken", (await pushes(tokens.mac)).length, before);
  connected.close();
  await connected.untilClosed();

  await door({ forget: true });
  await times({ come: 3000, comeAgain: 100 });
  const took = async () => {
    const started = Date.now();
    const answer = await one.call("find_tasks", {});
    return { answer, ms: Date.now() - started };
  };
  const first = await took();
  same("nobody comes, no copy: a question gets a plain sentence", [first.answer.isError, /can't be reached just now/.test(words(first.answer)[0])], [true, true]);
  const second = await took();
  check("after one wait in vain the next is short", first.ms >= 3000 && second.ms < 2500, `${first.ms} ms, then ${second.ms} ms`);
  const back = await mac().connect();
  back.close();
  await back.untilClosed();
  check("until a device has been there again", (await took()).ms >= 3000);
});

inMain("an iPhone that was woken, answered and sleeps again", async () => {
  // As HITList does: woken by a push, it answers, waits some seconds for the next question, and leaves. An iPad is
  // registered too, and off: it never comes.
  const token = () => crypto.randomBytes(32).toString("hex");
  const tokens = { iphone: token(), ipad: token() };
  const pushes = async (one_) => (await ask(`${APPLE}/__fake/log`)).json.pushes.filter((push) => push.token === one_ && push.claude);
  const wakeUps = async () => [(await pushes(tokens.iphone)).length, (await pushes(tokens.ipad)).length];
  const woken = (iphone, ipad, what) => until(async () => isDeepStrictEqual(await wakeUps(), [iphone, ipad]), what);
  let offset = 0;
  /// The inbox's clock, so long after it last woke this one, however long this Mac took since.
  const sinceWaking = async (one_, ms) => {
    offset += (await pushes(one_)).at(-1).at + ms - Date.now();
    await keyed("POST", "/__test/clock", { offsetMs: offset });
  };
  await keyed("POST", "/inbox/claim", { device: "iphone-1", push: { token: tokens.iphone, environment: "development", platform: "iOS" } });
  await keyed("POST", "/inbox/claim", { device: "ipad-1", push: { token: tokens.ipad, environment: "development", platform: "iPadOS" } });
  const seed = await mac().connect();
  seed.close();
  await seed.untilClosed();
  const one = await claude();
  const answersAndLeaves = async (asked) => {
    const it = await phone().connect();
    const answer = await asked;
    it.bye();
    it.close();
    await it.untilClosed();
    return JSON.parse(words(answer)[0]).device;
  };
  let asked = one.call("find_tasks", {});
  await woken(1, 1, "both wake-ups");
  same("woken, the iPhone answers, and leaves", await answersAndLeaves(asked), "iphone-1");
  asked = one.call("find_tasks", {});
  await woken(2, 1, "the iPhone's second wake-up");
  same("asked again moments later: it came when it was woken, so it is woken again at once; the iPad, which didn't, isn't", await answersAndLeaves(asked), "iphone-1");

  await times({ come: 200 });
  await one.call("find_tasks", {});
  await woken(3, 1, "the iPhone's third wake-up");
  await one.call("find_tasks", {});
  same("woken in vain, it isn't woken for the next call within twenty seconds either", await wakeUps(), [3, 1]);
  await times({});
  await sinceWaking(tokens.ipad, 17_000);
  asked = one.call("find_tasks", {});
  const other = one.call("get_overview", {});
  same("a call that comes seventeen seconds after a wake-up in vain wakes nobody yet", await wakeUps(), [3, 1]);
  await until(async () => (await wakeUps())[1] === 2, "the iPad's second wake-up");
  check("but does as soon as the twenty seconds are over, as it still waits", true);
  await until(async () => (await wakeUps())[0] === 4, "the iPhone's fourth wake-up");
  same("each when its own are, and once for both calls", [await answersAndLeaves(asked), await wakeUps()], ["iphone-1", [4, 2]]);
  await other;

  // A Mac takes a question and is gone: with nobody else there, the others are woken for it.
  const lost = await mac({ manual: true }).connect();
  asked = one.call("find_tasks", {});
  const offer = await lost.next("offer");
  lost.take(offer.id);
  await lost.next("go", offer.id);
  lost.cut();
  await woken(5, 2, "the iPhone's fifth wake-up");
  same("a question whose device went as it did it: the iPhone is woken, and answers", await answersAndLeaves(asked), "iphone-1");

  await times({ come: 200 });
  await one.call("find_tasks", {});
  await woken(6, 2, "the iPhone's sixth wake-up");
  await sinceWaking(tokens.iphone, 18_000);
  await one.call("find_tasks", {});
  const before = await wakeUps();
  await new Promise((resolve) => setTimeout(resolve, 3_000)); // proved is that nothing comes
  same("a call that is over by then wakes nobody any more", await wakeUps(), before);
});

inMain("what waits", async () => {
  const seed = await mac().connect();
  seed.close();
  await seed.untilClosed();
  const one = await claude();
  const other = await claude({ name: "Claude Code (hitlist)", callback: CODE_CALLBACK });
  await times({ come: 200 });
  const first = await one.call("add_tasks", { tasks: [{ text: task("water the ferns") }] });
  check("nobody comes: a change waits, and Claude is told so", !first.isError && /It waits/.test(words(first)[0]) && /Don't ask for it again/.test(words(first)[0]), words(first)[0]);
  const asked = Date.now();
  const second = await one.call("complete_tasks", { ids: ["7"] });
  check("a second: two wait", /2 changes wait/.test(words(second)[0]), words(second)[0]);
  same("status says how many", (await status()).waiting, 2);
  await times({});

  const it = await mac({ manual: true }).connect();
  const one_ = await it.next("offer");
  same("a device comes: the oldest is offered first, with when Claude asked", [one_.tool, one_.readOnly, Date.parse(one_.askedAt) <= asked], ["add_tasks", false, true]);
  const live = one.call("find_tasks", {});
  it.take(one_.id);
  await it.next("go", one_.id);
  it.send("ping");
  await it.until(() => it.pongs === 1, "pong");
  same("the next only once it is done", it.heard("offer").length, 1);
  it.finish(one_.id, `added ${task("the ferns")}`);
  const two = await it.next("offer");
  same("then the second", two.tool, "complete_tasks");
  it.take(two.id);
  await it.next("go", two.id);
  same("what Claude asks meanwhile comes after", it.heard("offer").length, 2);
  it.finish(two.id, "there is no such task", true);
  const three = await it.next("offer");
  same("then that", three.tool, "find_tasks");
  it.take(three.id);
  await it.next("go", three.id);
  const elsewhere = other.call("get_overview");
  const theirs = await it.next("offer");
  it.take(theirs.id);
  await it.next("go", theirs.id);
  it.finish(theirs.id, "for the other app");
  same("an app that asked none of it hears nothing of it", words(await elsewhere), ["for the other app"]);
  it.finish(three.id, "the answer itself");
  const answer = await live;
  same("the answer itself is untouched", words(answer)[0], "the answer itself");
  check("a second block says how what waited has ended, in order", answer.content.length === 2 && /add_tasks, asked at [^\n]*: done[^\n]*added[^\n]*\n- complete_tasks[^\n]*HITList could not do it[^\n]*no such task/.test(words(answer)[1]), words(answer)[1]);
  it.manual = false;
  same("once", words(await one.call("get_overview")).length, 1);
  same("nothing waits, nothing is kept", [(await status()).waiting, (await kept()).calls], [0, []]);

  // One that waited, taken, and then silence.
  it.close();
  await it.untilClosed();
  await times({ come: 200 });
  const words_ = task("book the ferry");
  await one.call("add_tasks", { tasks: [{ text: words_ }] });
  await times({ change: 500 });
  const silent = await mac({ manual: true }).connect();
  const offer = await silent.next("offer");
  silent.take(offer.id);
  await silent.next("go", offer.id);
  await until(async () => (await kept()).calls[0].state === "perhaps", "its silence to be noticed");
  await times({});
  const iphone = await phone().connect();
  const told_ = await one.call("get_overview").then((result) => result);
  check("taken and then silent: Claude hears that it may have been done, and what it was", /add_tasks[^\n]*may have done this[^\n]*book the ferry/.test(words(told_)[1]), JSON.stringify(told_));
  same("and nobody is offered it again", [iphone, silent].flatMap((it_) => it_.heard("offer")).filter((frame) => frame.id === offer.id).length, 1);
  silent.finish(offer.id, "it was done");
  silent.send("ping");
  await silent.until(() => silent.pongs === 1, "pong");
  const after = await one.call("get_overview");
  check("its late word is passed on", /add_tasks[^\n]*: done[^\n]*it was done/.test(words(after)[1] || ""), JSON.stringify(after));

  // On offer to a device that says nothing, and offered again.
  for (const it_ of [silent, iphone]) { it_.close(); await it_.untilClosed(); }
  await times({ come: 200, take: 300 });
  await one.call("add_tasks", { tasks: [{ text: task("wind the clock") }] });
  const deaf = await mac({ manual: true }).connect();
  const [once, gone] = [await deaf.next("offer"), await deaf.next("gone")];
  await times({ take: 20_000 });
  deaf.hello();
  const twice = await deaf.next("offer");
  same("what nobody took is offered again when a device comes, as something new (it heard gone for the last)", [gone.id === once.id, twice.id === once.id, twice.arguments], [true, false, once.arguments]);
  await clock(3 * DAY + MINUTE);
  same("dropped while it is on offer", (await status()).waiting, 0);
  deaf.take(twice.id);
  same("it is gone for who takes it then", (await deaf.next("gone")).id, twice.id);
  await clock(0);
  await one.refresh();
  deaf.manual = false;
  await times({});
  check("and Claude hears that it was not done", /add_tasks[^\n]*not done, and dropped[^\n]*wind the clock/.test(words(await one.call("get_overview"))[1] || ""));
  deaf.close();
  await deaf.untilClosed();

  // Three days.
  await times({ come: 200 });
  await one.call("add_tasks", { tasks: [{ text: task("return the library book") }] });
  await clock(3 * DAY - MINUTE);
  same("almost three days on it still waits", (await status()).waiting, 1);
  const alarm = await door({ sweep: true });
  check("the relay will look again by itself", alarm.alarm !== null && alarm.alarm <= Date.now() + DAY + MINUTE, alarm.alarm);
  await clock(3 * DAY + MINUTE);
  same("after three it doesn't", (await status()).waiting, 0);
  await times({});
  const back = await mac().connect();
  await one.refresh();
  const dropped = await one.call("get_overview");
  check("it is offered to nobody, and Claude hears that it was dropped", back.did.length === 1 && /add_tasks[^\n]*not done, and dropped[^\n]*library book/.test(words(dropped)[1] || ""), JSON.stringify(dropped));
  await clock(0);

  // A hundred.
  back.close();
  await back.untilClosed();
  const many = await claude();
  await times({ come: 1 });
  const hundred = await Promise.all(Array.from({ length: 100 }, (_, i) => many.call("add_tasks", { n: i })));
  check("a hundred can wait", hundred.every((result) => !result.isError) && (await status()).waiting === 100, (await status()).waiting);
  const over = await many.call("add_tasks", { n: 100 });
  same("not one more, and Claude is told that this one is not kept", [over.isError, /will not be done/.test(words(over)[0]), (await status()).waiting], [true, true, 100]);
  await times({});
  const worker = await mac().connect();
  await worker.until(() => worker.did.length === 100, "a hundred changes to be done");
  same("a device does them all, each once", [...worker.did.map((did) => did.arguments.n)].sort((a, b) => a - b), [...Array(100).keys()]);
  const moments = worker.did.map((did) => did.askedAt);
  same("in the order Claude asked", moments, [...moments].sort());
  await until(async () => (await status()).waiting === 0, "nothing to wait");
  await clock(2 * MINUTE);
  const summary = words(await many.call("get_overview"));
  check("how they ended comes in pieces Claude can take", summary[1].length < 8000 && (await many.call("get_overview")).content.length === 2, summary[1].length);
});

inMain("a device that is busy for a moment while a change waits", async () => {
  // A Mac that just woke, an iPhone opening in the background: it hears the offer, and says `take` when its hands are free.
  const seed = await mac().connect();
  seed.close();
  await seed.untilClosed();
  const one = await claude();
  await times({ come: 200 });
  const words_ = task("feed the sourdough");
  await one.call("add_tasks", { tasks: [{ text: words_ }] });
  await times({ take: 300, come: 20_000 });
  const busy = await mac({ manual: true }).connect();
  const first = await busy.next("offer");
  same("offered as it came, and not taken in time: gone", (await busy.next("gone")).id, first.id);
  busy.take(first.id);
  same("a take after that is too late for that offer", (await busy.next("gone")).id, first.id);
  const again = await busy.next("offer");
  same("but says that it is there now: the change is offered anew, though nobody asked and no device came", [again.id === first.id, again.arguments], [false, first.arguments]);

  // It is busy once more, and Claude asks something meanwhile.
  const asked = one.call("find_tasks", {});
  await busy.next("gone", again.id);
  await until(async () => (await door({ look: true })).sockets.some((socket) => socket.silentAt), "the relay to pass it over");
  await times({ take: 20_000, come: 20_000 });
  busy.manual = false;
  for (const frame of busy.heard("offer")) busy.take(frame.id);
  const answer = await asked;
  same("the change is done, once, and the question that came meanwhile answered by the same device", [busy.did.map((did) => did.tool), JSON.parse(words(answer)[0]).device], [["add_tasks", "find_tasks"], "mac-1"]);
  check("with how the change ended", /add_tasks[^\n]*: done/.test(words(answer)[1] || ""), JSON.stringify(answer));
  same("nothing waits", (await status()).waiting, 0);
});

inMain("the copy", async () => {
  const it = await mac().connect();
  const one = await claude();
  same("none until one is left", (await status()).copy, null);
  // An hour ago, as a device in New York writes it.
  const newYork = (ms) => `${new Date(ms - 5 * HOUR).toISOString().slice(0, 19)}-05:00`;
  const asOf = newYork(Date.now() - HOUR);
  const line = task("the whole list");
  const copy = async (more) => {
    it.send({ type: "copy", asOf, text: line, ...more });
    it.send("ping");
    const pongs = it.pongs + 1;
    await it.until(() => it.pongs >= pongs, "pong");
    return (await status()).copy;
  };
  same("one is left: when, and how long", await copy(), { asOf, characters: line.length });
  same("an older one, from another device, doesn't replace it", await copy({ asOf: newYork(Date.now() - HOUR - MINUTE), text: "older" }), { asOf, characters: line.length });
  same("one that isn't text, or has no moment, is none", [await copy({ text: 5 }), await copy({ asOf: "yesterday", text: "x" })], [{ asOf, characters: line.length }, { asOf, characters: line.length }]);
  const answered = await one.call("find_tasks", {});
  same("while a device answers, the copy is nobody's business", [words(answered).length, words(answered)[0].includes(line)], [1, false]);
  it.close();
  await it.untilClosed();
  await times({ come: 200 });
  let given = await one.call("find_tasks", { filter: "today" });
  check("nobody there: a question is answered from it, with its moment and that HITList could not be asked", !given.isError && given.content.length === 1 && words(given)[0].includes(line)
    && words(given)[0].includes(asOf) && /could not be asked just now/.test(words(given)[0]), words(given)[0]);
  const change = await one.call("add_tasks", {});
  check("a change waits all the same", /It waits/.test(words(change)[0]));
  await times({});
  const again = await mac().connect();
  await again.until(() => again.did.length === 1, "what waited");
  Object.assign(it, { socket: again.socket, pongs: again.pongs });
  again.socket.on.message = (text) => { again.hear(text); it.pongs = again.pongs; it.wake(); };

  // How long is waited for a device that was woken: less for a question that the copy can answer.
  await copy();
  again.close();
  await again.untilClosed();
  await door({ forget: true });
  const waited = async (name) => {
    const started = Date.now();
    const answer = await one.call(name, {});
    await door({ forget: true });
    return { ms: Date.now() - started, text: words(answer)[0] };
  };
  await times({ come: 6_000, comeAgain: 6_000, comeCopy: 300 });
  const [question, waits] = [await waited("find_tasks"), await waited("complete_tasks")];
  check("a question is answered from the copy without the whole wait for a device", question.ms < 5_000 && question.text.includes(asOf), `${question.ms} ms`);
  check("a change is given all of it", waits.ms >= 6_000 && /It waits/.test(waits.text), `${waits.ms} ms`);
  await times({});
  const third = await mac().connect();
  await third.until(() => third.did.length === 1, "what waited");
  third.send({ type: "copy", asOf: new Date().toISOString(), text: null });
  await until(async () => (await status()).copy === null, "the copy to be gone");
  third.close();
  await third.untilClosed();
  await times({ come: 3_000, comeAgain: 3_000, comeCopy: 300 });
  const without = await waited("find_tasks");
  check("and so is a question when there is no copy", without.ms >= 3_000 && /can't be reached/.test(without.text), `${without.ms} ms`);
  await times({});
  await again.connect();
  again.socket.on.message = (text) => { again.hear(text); it.pongs = again.pongs; it.wake(); };
  Object.assign(it, { socket: again.socket, pongs: again.pongs });

  const long = `${"ü".repeat(139_999)}🥛${"z".repeat(300_000)}`;
  const tomorrow = new Date(Date.now() + DAY).toISOString();
  const kept_ = await copy({ asOf: tomorrow, text: long });
  same("over 400,000 characters: the first 400,000", kept_.characters <= 400_000 && kept_.characters >= 399_990, true);
  check("a moment that hasn't come is taken for now, so the next can replace it", Date.parse(kept_.asOf) <= Date.now() + 1000, kept_.asOf);
  again.close();
  await again.untilClosed();
  await times({ come: 200 });
  given = await one.call("get_overview");
  const text = words(given)[0];
  check("Claude gets 140,000 of them, and is told", text.length < 141_000 && text.includes("ü".repeat(1000)) && !text.includes("z") && !/[\uD800-\uDBFF](?![\uDC00-\uDFFF])/.test(text) && /cut here: 139999 of its/.test(text), `${text.length} ${text.slice(-120)}`);
  check("with what else is said, under what Claude takes from a tool", given.content.reduce((n, block) => n + block.text.length, 0) < 150_000);
  await clock(31 * DAY);
  await door({ sweep: true });
  same("after a month without a newer one it goes", (await status()).copy, null);
  await clock(0);
  await times({});
  const last = await mac().connect();
  last.send({ type: "copy", asOf: new Date().toISOString(), text: "one more" });
  await until(async () => (await status()).copy, "the copy");
  last.send({ type: "copy", asOf: new Date().toISOString(), text: null });
  await until(async () => (await status()).copy === null, "the copy to be gone");
  check("null takes it away", true);
});

inMain("limits, and signing out", async () => {
  const it = await mac().connect();
  const one = await claude();
  const two = await claude({ name: "Claude Code", callback: CODE_CALLBACK });
  await Promise.all(Array.from({ length: 120 }, () => one.rpc("ping")));
  const over = await one.call("find_tasks", {});
  same("the 121st call in a minute: a tool's answer that says to wait", [over.isError, /at most 120 calls a minute/.test(words(over)[0])], [true, true]);
  same("and an error for anything else", (await one.rpc("tools/list", {})).json.error.code, -32000);
  same("the other app has its own hundred and twenty", (await two.call("find_tasks", {})).isError, false);
  await clock(61_000);
  same("a minute later it goes on", (await one.call("find_tasks", {})).isError, false);
  await clock(0);
  same("two apps in status, each by its name", (await status()).apps.map((app) => app.name).sort(), ["Claude", "Claude Code"]);

  it.send({ type: "copy", asOf: new Date().toISOString(), text: "all of it" });
  await until(async () => (await status()).copy, "the copy");
  it.close();
  await it.untilClosed();
  await times({ come: 200 });
  await two.call("add_tasks", {});
  await times({ come: 20_000 });
  const code = await showCode();
  const inFlight = two.call("add_tasks", {});
  await until(async () => (await status()).waiting === 1, "the waiting change");
  const answered = await keyed("POST", "/connector/disconnect");
  same("Disconnect: ok", [answered.status, answered.json], [200, { ok: true }]);
  const cut = await inFlight;
  same("a call on its way ends with it", [cut.isError, /disconnected from Claude/.test(words(cut)[0])], [true, true]);
  const state = await status();
  same("every app out, nothing waiting, no copy", [state.apps, state.waiting, state.copy], [[], 0, null]);
  same("their tokens are none", [(await one.rpc("ping")).status, (await two.refresh()).json.error], [401, "invalid_grant"]);
  const late = new FakeClaude(ADDRESS);
  await late.discover();
  await late.register();
  late.authorizeURL();
  check("nor is the code shown before it", !/http-equiv/.test((await late.typeCode(code)).text));
  const tables = await kept();
  same("nothing of them is kept", [tables.apps, tables.tokens, tables.calls, tables.copy], [[], [], [], []]);
  await times({});
  one.tokens = null;
  await one.signIn(await showCode());
  same("an app that keeps its first registration signs in again with it", (await one.rpc("ping")).status, 200);

  const quitter = await claude();
  await times({ come: 100 });
  await quitter.call("add_tasks", {});
  same("an app's change waits", (await status()).waiting, 1);
  await quitter.revoke();
  same("signed out, it can't have anything done any more", (await status()).waiting, 0);
});

inMain("the relay itself goes in the middle", async () => {
  const it = await mac({ manual: true }).connect();
  const one = await claude();
  const pending = one.call("add_tasks", { tasks: [{ text: task("order the cake") }] });
  const offer = await it.next("offer");
  it.take(offer.id);
  await it.next("go", offer.id);
  await door({ abort: true }).catch(() => {});
  const answer = await pending;
  check("Claude is told that the change may have been done", answer.isError && /may have done it/.test(words(answer)[0]), JSON.stringify(answer));
  await it.untilClosed();
  const again = await mac({ manual: true }).connect();
  again.send("ping");
  await again.until(() => again.pongs === 1, "pong");
  same("the device back, the change isn't offered again", [again.heard("offer").length, (await status()).waiting], [0, 0]);
  again.offers.set(offer.id, offer);
  again.finish(offer.id, "the cake is ordered");
  again.manual = false;
  const heard = await one.call("get_overview");
  check("its word for it still reaches Claude", /add_tasks[^\n]*: done[^\n]*the cake is ordered/.test(words(heard)[1] || ""), JSON.stringify(heard));
  same("Claude's sign-in, the tools and the devices are where they were", [(await one.list()).length, (await status()).apps.length], [4, 1]);

  // The same with one that waited.
  again.close();
  await again.untilClosed();
  await times({ come: 200 });
  await one.call("complete_tasks", { ids: ["3"] });
  await one.call("complete_tasks", { ids: ["4"] });
  await times({});
  const third = await mac({ manual: true }).connect();
  const waited = await third.next("offer");
  third.take(waited.id);
  await third.next("go", waited.id);
  await door({ abort: true }).catch(() => {});
  await third.untilClosed();
  const fourth = await mac().connect();
  await fourth.until(() => fourth.did.length === 1, "the other change");
  same("one that waited and was being done isn't offered again; the next is", fourth.did.map((did) => did.arguments.ids[0]), ["4"]);
  const both = words(await one.call("get_overview"))[1] || "";
  check("Claude hears of both", /complete_tasks[^\n]*may have done this[^\n]*\n- complete_tasks[^\n]*: done/.test(both), both);
});

// MARK: - The relay that is left alone

const rest = [];
const inRest = (name, run) => rest.push({ name, run });
inRest("an open socket costs nothing", async () => {
  const it = await mac().connect();
  const one = await claude();
  await one.call("find_tasks", {});
  const { births } = await door({});
  // Twenty seconds with a ping every two: the relay's object leaves memory after ten without anything to do.
  for (let i = 0; i < 10; i += 1) {
    await new Promise((resolve) => setTimeout(resolve, 2_000));
    it.send("ping");
  }
  await it.until(() => it.pongs === 10, "ten pongs");
  check("ten pings were answered", !it.closed);
  const answer = await one.call("find_tasks", {});
  const after = (await door({})).births;
  same("the object had left memory meanwhile (pings and all), and is made anew for the call", after, births + 1);
  same("the socket is the same, and answers", [JSON.parse(words(answer)[0]).device, it.heard("welcome").length, it.did.length], ["mac-1", 1, 2]);
  const state = await status();
  check("the pings it slept through count as heard", Date.now() - Date.parse(state.devices[0].lastSeenAt) < 15_000, state.devices[0].lastSeenAt);
  it.close();
  await it.untilClosed();
  await times({ come: 200 });
  await one.call("add_tasks", { tasks: [{ text: task("left for the new key") }] });
  same("(left for the next part: an app signed in, a change waiting)", [(await status()).apps.length, (await status()).waiting], [1, 1]);
  await showCode();
  fs.writeFileSync(path.join(WORK, "rest.json"), JSON.stringify({ client: one.client, tokens: one.tokens, server: one.server }), { mode: 0o600 });
});

const newKey = [];
const inNewKey = (name, run) => newKey.push({ name, run });
inNewKey("a new inbox key", async () => {
  const one = Object.assign(new FakeClaude(ADDRESS), JSON.parse(fs.readFileSync(path.join(WORK, "rest.json"), "utf8")));
  same("what the old key vouched for is over: Claude is signed out", [(await one.rpc("ping")).status, (await one.refresh()).json.error], [401, "invalid_grant"]);
  const state = await status();
  same("nothing waits, no app is listed", [state.apps, state.waiting], [[], 0]);
  check("the devices and the tools are still known", state.devices.length === 1);
  await one.signIn(await showCode());
  same("a new code signs the same registration in", (await one.list()).length, 4);
});

// MARK: - Running them

const parts = { main, rest, "new-key": newKey };
for (const { name, run } of parts[part]) {
  if (ONLY && !new RegExp(ONLY, "i").test(name)) continue;
  console.log(`▸ ${name}`);
  try {
    await fresh();
    await run();
  } catch (error) {
    check(`"${name}" came to its end`, false, error.stack);
  }
}
if (part === "main" && !ONLY) {
  console.log("▸ all that Claude was ever told");
  const seen = told.join("\n");
  check(`never what a device lets it see, nor a device's name for itself in the relay's own words (${told.length} answers)`, !/SEESWORDS|All tasks but @private/.test(seen));
}
fs.appendFileSync(path.join(WORK, "secrets.txt"), [...secrets].map((value) => `${value}\n`).join(""));
console.log(`(end of ${part}: ${passes} passed, ${failures} failed)`);
process.exit(failures ? 1 : 0);
