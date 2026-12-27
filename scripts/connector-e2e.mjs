// The checks of scripts/connector-e2e.sh: a pretend Claude against the real relay and HITList's real side.
import fs from "node:fs";
import { FakeClaude, ask } from "../relay/stream-inbox/test/fake-claude.mjs";

const { ADDRESS, CODE, LOG, INBOX_KEY, RELAY_LOG } = process.env;
let failed = 0;
const check = (what, good, more = "") => {
  if (!good) failed += 1;
  console.log(`  ${good ? "✔" : "✘"} ${what}${good || !more ? "" : ` (${String(more).slice(0, 400)})`}`);
};
const status = async () => (await ask(`${new URL(ADDRESS).origin}/connector/status`, { headers: { Authorization: `Bearer ${INBOX_KEY}` } })).json;

const claude = new FakeClaude(ADDRESS);
await claude.signIn(CODE);
const hello = await claude.initialize();
check("it signs in with the code HITList shows", hello.serverInfo.title === "HITList", JSON.stringify(hello.serverInfo));
check("HITList's own instructions come with it", (hello.instructions || "").length > 200);
const tools = await claude.list();
console.log(`    ${tools.map((one) => `${one.annotations?.readOnlyHint ? "reads" : "changes"} ${one.name}`).join(", ")}`);
const before = await status();
check("Settings sees the app and this Mac", before.apps.length === 1 && before.devices.length === 1 && before.devices[0].connected, JSON.stringify(before));

const first = tools.find((one) => one.annotations?.readOnlyHint);
const started = Date.now();
const said = await claude.call(first.name, {});
check(`${first.name} is answered by HITList in ${Date.now() - started} ms`, !said.isError && said.content?.[0]?.text.length > 20, JSON.stringify(said));
check("nothing private is in it", !JSON.stringify(said).includes("A present nobody may hear of"));

const log = fs.readFileSync(RELAY_LOG, "utf8");
check("the relay logged no trouble", !/uncaught|unhandled|connector: /i.test(log), log.slice(-400));
console.log(failed ? `\n${failed} failed` : "\nall passed");
if (fs.existsSync(LOG)) console.log(fs.readFileSync(LOG, "utf8").split("\n").filter((line) => line.startsWith("E2E")).slice(0, 12).join("\n"));
process.exit(failed ? 1 : 0);
