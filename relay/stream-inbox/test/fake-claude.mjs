// A pretend Claude for test/connector.sh: it finds the sign-in, registers, sends the person to the page, exchanges the
// code and speaks MCP, step by step as claude.com/docs/connectors/building/authentication says Claude's client does
// (and as MCP's 2025-11-25 specification asks of any). It checks what the real one checks, and stops with a sentence
// where that would stop. Node's built-ins only.
//
// As a command it tries a relay with the real HITList behind it, keeping its tokens in a file (readable by you alone;
// by default one in the temporary folder, whose path it prints):
//
//   node test/fake-claude.mjs <address> sign-in <code HITList shows> [--tokens FILE] [--app "Claude Code"]
//   node test/fake-claude.mjs <address> list
//   node test/fake-claude.mjs <address> call <tool> '<arguments as JSON>'
//   node test/fake-claude.mjs <address> refresh | sign-out
//
// <address> is the one HITList shows, https://…/mcp.
import http from "node:http";
import https from "node:https";
import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { pathToFileURL } from "node:url";

/// The one address Claude's own apps come back to, and one of Claude Code's.
export const CLAUDE_CALLBACK = "https://claude.ai/api/mcp/auth_callback";
export const CODE_CALLBACK = "http://localhost:3118/callback";
const TIMEOUT_MS = 90_000;

/// One request, its headers exactly as given (fetch would rewrite Host and Origin). `{status, headers, text, json}`.
export function ask(address, { method = "GET", headers = {}, body = null } = {}) {
  const url = new URL(address);
  const said = { ...(body === null ? {} : { "Content-Length": Buffer.byteLength(body) }), ...headers };
  for (const name of Object.keys(said)) if (said[name] === undefined) delete said[name];
  return new Promise((resolve, reject) => {
    const request = (url.protocol === "https:" ? https : http).request(url, {
      method, agent: false, timeout: TIMEOUT_MS, headers: said,
    }, (response) => {
      const parts = [];
      response.on("data", (part) => parts.push(part));
      response.on("end", () => {
        const text = Buffer.concat(parts).toString("utf8");
        let json = null;
        try { json = JSON.parse(text); } catch { /* not JSON */ }
        resolve({ status: response.statusCode, headers: response.headers, text, json, bytes: Buffer.concat(parts) });
      });
      response.on("error", reject);
    });
    request.on("timeout", () => request.destroy(new Error(`no answer from ${url.pathname} in ${TIMEOUT_MS / 1000} s`)));
    request.on("error", reject);
    request.end(body);
  });
}

export const form = (values) => new URLSearchParams(Object.entries(values).filter(([, v]) => v !== undefined && v !== null)).toString();
const FORM = { "Content-Type": "application/x-www-form-urlencoded" };
const unescapeHTML = (text) => text.replace(/&(amp|lt|gt|quot|#39);/g, (_, name) => ({ amp: "&", lt: "<", gt: ">", quot: '"', "#39": "'" })[name]);

function must(condition, sentence) {
  if (!condition) throw new Error(sentence);
}

export class FakeClaude {
  constructor(address, { name = "Claude", callback = CLAUDE_CALLBACK, version = "2025-11-25" } = {}) {
    Object.assign(this, { address, name, callback, version, tokens: null, client: null, server: null, nextID: 1 });
    this.origin = new URL(address).origin;
  }

  // MARK: finding the sign-in

  /// The first request has no token; its 401 names what describes the sign-in, and that names the rest.
  async discover() {
    const first = await this.post({ jsonrpc: "2.0", id: 0, method: "initialize", params: {} }, { bare: true });
    must(first.status === 401, `the first request without a token must get 401, not ${first.status}`);
    const pointer = /^Bearer .*resource_metadata="([^"]+)"/.exec(first.headers["www-authenticate"] || "");
    must(pointer, `the 401 names no resource_metadata: ${first.headers["www-authenticate"]}`);
    const resource = await ask(pointer[1]);
    must(resource.status === 200 && resource.json, `no protected-resource metadata at ${pointer[1]}`);
    must(resource.json.resource === this.address, `resource is ${resource.json.resource}, but the person typed ${this.address}`);
    const [issuer] = resource.json.authorization_servers;
    const server = await ask(`${issuer}/.well-known/oauth-authorization-server`);
    must(server.status === 200 && server.json, "no authorization-server metadata");
    must(server.json.issuer === issuer, `issuer is ${server.json.issuer}, not ${issuer}`);
    must((server.json.code_challenge_methods_supported || []).includes("S256"), "S256 isn't announced: Claude refuses to go on");
    must(server.json.registration_endpoint, "there is no way to register");
    this.server = server.json;
    return this;
  }

  async register(more = {}) {
    const answer = await ask(this.server.registration_endpoint, {
      method: "POST", headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        client_name: this.name, redirect_uris: [this.callback], grant_types: ["authorization_code", "refresh_token"],
        response_types: ["code"], token_endpoint_auth_method: "none", ...more,
      }),
    });
    must(answer.status === 201 && answer.json.client_id, `registering was refused: ${answer.status} ${answer.text}`);
    this.client = answer.json.client_id;
    return this;
  }

  // MARK: the person's part, in their browser

  /// Where Claude sends the browser. A new verifier and state each time.
  authorizeURL(more = {}) {
    this.verifier = crypto.randomBytes(32).toString("base64url");
    this.state = crypto.randomBytes(24).toString("base64url");
    const url = new URL(this.server.authorization_endpoint);
    const values = {
      response_type: "code", client_id: this.client, redirect_uri: this.callback, state: this.state,
      code_challenge: crypto.createHash("sha256").update(this.verifier).digest("base64url"), code_challenge_method: "S256",
      resource: this.address, ...more,
    };
    for (const [name, value] of Object.entries(values)) if (value !== null) url.searchParams.set(name, value);
    this.page = url.href;
    return url.href;
  }

  openPage(address = this.page) {
    return ask(address, { headers: { Accept: "text/html", "Sec-Fetch-Site": "cross-site", "Sec-Fetch-Mode": "navigate" } });
  }

  /// The form as a browser sends it: to the page's own address, with what the page's policy lets it say.
  typeCode(code, { address = this.page, headers = {} } = {}) {
    return ask(address, {
      method: "POST", body: form({ code }),
      headers: { ...FORM, Accept: "text/html", Origin: "null", "Sec-Fetch-Site": "same-origin", "Sec-Fetch-Mode": "navigate", ...headers },
    });
  }

  /// The way back the page takes by itself: the address in its refresh, checked as Claude checks it.
  wayBack(page) {
    const refresh = /<meta http-equiv="refresh" content="0;url=([^"]+)">/.exec(page.text);
    must(page.status === 200 && refresh, `the page doesn't go back: ${page.status} ${unescapeHTML(/role="alert">([^<]+)/.exec(page.text)?.[1] ?? page.text.slice(0, 200))}`);
    const back = new URL(unescapeHTML(refresh[1]));
    must(back.href.startsWith(this.callback), `it goes back to ${back.origin}${back.pathname}, not to ${this.callback}`);
    must(back.searchParams.get("state") === this.state, "the state isn't the one sent");
    must(back.searchParams.get("iss") === this.server.issuer, "iss isn't the issuer");
    return back;
  }

  // MARK: tokens

  tokenRequest(values, headers = {}) {
    return ask(this.server.token_endpoint, {
      method: "POST", headers: { ...FORM, Accept: "application/json", ...headers },
      body: form({ client_id: this.client, resource: this.address, ...values }),
    });
  }

  exchange(code, more = {}) {
    return this.tokenRequest({ grant_type: "authorization_code", code, redirect_uri: this.callback, code_verifier: this.verifier, ...more });
  }

  /// All of it, with the code HITList shows.
  async signIn(code) {
    if (!this.server) await this.discover();
    if (!this.client) await this.register();
    this.authorizeURL();
    const shown = await this.openPage();
    must(shown.status === 200 && /<form method="post">/.test(shown.text), `the page shows no form: ${shown.status}`);
    const back = this.wayBack(await this.typeCode(code));
    this.usedCode = back.searchParams.get("code");
    const answer = await this.exchange(this.usedCode);
    must(answer.status === 200, `the exchange was refused: ${answer.status} ${answer.text}`);
    return this.keep(answer);
  }

  keep(answer) {
    must(answer.json.token_type === "Bearer" && answer.json.access_token && answer.json.refresh_token, "tokens are missing");
    this.tokens = { access: answer.json.access_token, refresh: answer.json.refresh_token, expiresAt: Date.now() + answer.json.expires_in * 1000 };
    return this;
  }

  /// A renewal: the answer as it came, the new tokens kept when it is good.
  async refresh(token = this.tokens.refresh, { keep = true } = {}) {
    const answer = await this.tokenRequest({ grant_type: "refresh_token", refresh_token: token });
    if (answer.status === 200 && keep) this.keep(answer);
    return answer;
  }

  revoke(token = this.tokens.refresh) {
    return ask(this.server.revocation_endpoint, { method: "POST", headers: FORM, body: form({ token, client_id: this.client }) });
  }

  // MARK: MCP

  post(message, { bare = false, headers = {}, token = null } = {}) {
    const text = typeof message === "string" ? message : JSON.stringify(message);
    return ask(this.address, {
      method: "POST", body: text,
      headers: {
        "Content-Type": "application/json", Accept: "application/json, text/event-stream",
        ...(bare ? {} : { Authorization: `Bearer ${token ?? this.tokens.access}`, "MCP-Protocol-Version": this.version }), ...headers,
      },
    });
  }

  rpc(method, params, options) {
    this.nextID += 1;
    return this.post({ jsonrpc: "2.0", id: this.nextID, method, ...(params === undefined ? {} : { params }) }, options);
  }

  /// `initialize` as a client opens: no version header yet; then the notification that it is ready.
  async initialize(version = this.version) {
    const { json } = await this.rpc("initialize", {
      protocolVersion: version, capabilities: {}, clientInfo: { name: "fake-claude", version: "1.0.0" },
    }, { headers: { "MCP-Protocol-Version": undefined } });
    must(json && json.result, `initialize failed: ${JSON.stringify(json)}`);
    const ready = await this.post({ jsonrpc: "2.0", method: "notifications/initialized" });
    must(ready.status === 202 && ready.text === "", `notifications/initialized got ${ready.status}`);
    return json.result;
  }

  async list() {
    const { json } = await this.rpc("tools/list", {});
    must(json.result, json.error && json.error.message);
    return json.result.tools;
  }

  /// A tool's result (`{content, isError}`), or the protocol's error as `{error}`.
  async call(name, given = {}) {
    const { json, status } = await this.rpc("tools/call", { name, arguments: given });
    must(json, `no JSON came back (${status})`);
    return json.result ?? { error: json.error, status };
  }
}

// MARK: the command

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const words = process.argv.slice(2);
  const option = (name) => {
    const at = words.indexOf(name);
    return at < 0 ? null : words.splice(at, 2)[1];
  };
  const app = option("--app") || "Claude";
  let file = option("--tokens") || process.env.FAKE_CLAUDE_TOKENS || null;
  const [address, command, ...rest] = words;
  if (!address || !command) {
    console.error("node test/fake-claude.mjs <address> sign-in <code> | list | call <tool> '<json>' | refresh | sign-out [--tokens FILE]");
    process.exit(2);
  }
  file ??= path.join(os.tmpdir(), `fake-claude-${crypto.createHash("sha256").update(address).digest("hex").slice(0, 12)}.json`);
  const claude = new FakeClaude(address, { name: app, callback: /code/i.test(app) ? CODE_CALLBACK : CLAUDE_CALLBACK });
  const save = () => {
    fs.writeFileSync(file, JSON.stringify({ client: claude.client, tokens: claude.tokens, server: claude.server }), { mode: 0o600 });
    fs.chmodSync(file, 0o600);
  };
  try {
    if (command === "sign-in") {
      must(rest[0], "Give the code HITList shows (Settings → Claude → Claude Account → Show code).");
      await claude.signIn(rest[0]);
      save();
      const hello = await claude.initialize();
      console.log(`Signed in to ${hello.serverInfo.title} ${hello.serverInfo.version} (MCP ${hello.protocolVersion}). Tokens: ${file}`);
    } else {
      must(fs.existsSync(file), `Not signed in (no ${file}): sign-in first.`);
      Object.assign(claude, JSON.parse(fs.readFileSync(file, "utf8")));
      // As Claude does: renewed a few minutes before it runs out, and the new ones kept at once.
      if (command === "refresh" || (command !== "sign-out" && claude.tokens.expiresAt - Date.now() < 5 * 60_000)) {
        const renewed = await claude.refresh();
        must(renewed.status === 200, `The sign-in has ended (${renewed.text}): sign-in again.`);
        save();
        if (command === "refresh") console.log("Renewed.");
      }
      if (command === "list") {
        for (const one of await claude.list()) {
          console.log(`${one.annotations?.readOnlyHint ? "reads  " : "changes"}  ${one.name}: ${one.description.replace(/\s+/g, " ").slice(0, 140)}`);
        }
      } else if (command === "call") {
        const started = Date.now();
        const result = await claude.call(rest[0], JSON.parse(rest[1] || "{}"));
        must(!result.error, result.error && result.error.message);
        for (const block of result.content) console.log(block.text);
        console.error(`${result.isError ? "an error, " : ""}${((Date.now() - started) / 1000).toFixed(1)} s`);
        process.exitCode = result.isError ? 1 : 0;
      } else if (command === "sign-out") {
        await claude.revoke();
        fs.unlinkSync(file);
        console.log("Signed out.");
      } else must(command === "refresh", `No command "${command}".`);
    }
  } catch (error) {
    console.error(error.message);
    process.exit(1);
  }
}
