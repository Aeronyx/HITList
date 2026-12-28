// The checks of scripts/connector-e2e.sh: a pretend Claude against the real relay and HITList's real side, over the demo week.
//
//   week    what a person asks in a week, through all eleven tools, and what must never be told
//   away    no device: a question, and a change that waits
//   back    HITList is there again: the change is done, once, and Claude hears of it
import fs from "node:fs";
import { FakeClaude, ask } from "../relay/stream-inbox/test/fake-claude.mjs";

const { ADDRESS, CODE, LOG, INBOX_KEY, RELAY_LOG, TOKENS, IDLE } = process.env;
const part = process.argv[2] || "week";
const SECRET = "A present nobody may hear of";
let failed = 0;
const times = [];

function check(what, good, more) {
  if (!good) failed += 1;
  const detail = good || more === undefined ? "" : `\n      ${(typeof more === "string" ? more : JSON.stringify(more)).slice(0, 700)}`;
  console.log(`  ${good ? "✔" : "✘"} ${what}${detail}`);
}
const status = async () => (await ask(`${new URL(ADDRESS).origin}/connector/status`, { headers: { Authorization: `Bearer ${INBOX_KEY}` } })).json;
const claude = new FakeClaude(ADDRESS);

/// A tool's answer as its JSON, with `isError`; every answer is looked through for the task Claude must not hear of.
async function use(tool, given = {}) {
  const started = Date.now();
  const result = await claude.call(tool, given);
  times.push(Date.now() - started);
  const text = (result.content ?? []).map((one) => one.text).join("\n");
  if (text.includes(SECRET)) check(`${tool} says nothing of what is @private`, false, text);
  let value = {};
  try { value = JSON.parse(result.content[0].text); } catch { value = { said: text }; }
  return { ...value, isError: result.isError === true || Boolean(result.error), text };
}
const one = async (tool, given) => { const answer = await use(tool, given); return (answer.tasks ?? answer.items ?? [])[0] ?? answer; };
const titles = (answer) => (answer.tasks ?? []).map((task) => task.title);

async function week() {
  await claude.signIn(CODE);
  const hello = await claude.initialize();
  check("it signs in with the code HITList shows", hello.serverInfo.title === "HITList", hello.serverInfo);
  check("HITList's own instructions come with it", (hello.instructions || "").length > 200);
  fs.writeFileSync(TOKENS, JSON.stringify({ client: claude.client, tokens: claude.tokens, server: claude.server }), { mode: 0o600 });

  const tools = await claude.list();
  const reads = tools.filter((tool) => tool.annotations?.readOnlyHint).map((tool) => tool.name);
  check("the eleven tools, three of which only read", tools.length === 11 && reads.sort().join() === "find_tasks,get_overview,get_tasks", tools.map((t) => t.name));
  check("each has a title and says whether it can destroy", tools.every((tool) => tool.title && (tool.annotations.readOnlyHint || typeof tool.annotations.destructiveHint === "boolean")));
  const seen = await status();
  check("Settings sees the app and this Mac", seen.apps.length === 1 && seen.devices.length === 1 && seen.devices[0].connected, seen);

  const overview = await use("get_overview");
  const groups = (overview.groups ?? []).map((group) => group.name);
  check("the overview: the day, the Groups, the boards", overview.time_zone && groups[0] === "Inbox" && groups.includes("Work")
    && (overview.switchboards ?? []).some((board) => board.name === "Before Bed") && overview.may_delete_and_organize === true, overview);
  check("@private isn't among the labels", !(overview.labels ?? []).some((label) => label.name === "private"), overview.labels);

  // "Add these three."
  const added = await use("add_tasks", { tasks: [
    { title: "Plan the offsite", due: "tomorrow 3pm", priority: 2, group: "Work", labels: ["travel"], description: "Twelve people, two nights.",
      subtasks: ["Book the room", "Send the invitations"], reminder_minutes_before: 30 },
    { text: "Call the vet friday 10am p1 #Home @phone" },
    { title: "Pay the plumber", due: "every month on the last day", deadline: "2027-06-30" },
  ] });
  check("three tasks are added in one call", added.added === 3 && added.tasks.every((task) => task.id), added);
  const [offsite, vet, plumber] = added.tasks ?? [];
  check("each as it was asked", offsite?.priority === 2 && offsite?.group === "Work" && /T15:00/.test(offsite?.due ?? "") && offsite?.reminder_minutes_before === 30
    && vet?.priority === 1 && vet?.group === "Home" && vet?.title === "Call the vet" && /month/.test(plumber?.repeats ?? "") && plumber?.deadline === "2027-06-30", added.tasks);

  // "What do I have for work? Anything about the offsite?"
  const work = await use("find_tasks", { filter: "#Work" });
  check("it finds them by filter", titles(work).includes("Plan the offsite") && titles(work).includes("Finish the quarterly report"), titles(work));
  const found = await use("find_tasks", { search: "offsite" });
  check("and by words", titles(found).join() === "Plan the offsite", found);
  const whole = await one("get_tasks", { ids: [offsite.id] });
  check("the whole of one, its sub-tasks with their ids", whole.subtasks?.length === 2 && whole.subtasks[0].id && whole.description === "Twelve people, two nights.", whole);

  // "Move it to Personal, nine days from now, same time." Then: "No, put it back."
  const moved = await one("update_tasks", { tasks: [{ id: offsite.id, group: "Personal", due: "in 9 days" }] });
  check("it is moved to another Group and day, its time kept", moved.group === "Personal" && /T15:00/.test(moved.due) && moved.due !== offsite.due && moved.previous?.group === "Work", moved);
  const back = await one("update_tasks", { tasks: [{ id: offsite.id, ...moved.previous }] });
  check("and put back with what `previous` said", back.group === "Work" && back.due === offsite.due, back);

  // "Done with the room, the gym and the groceries."
  const gym = titles(await use("find_tasks", { search: "gym" })).length ? (await use("find_tasks", { search: "gym" })).tasks[0] : {};
  const groceries = (await use("find_tasks", { search: "groceries" })).tasks[0];
  const done = await use("complete_tasks", { ids: [whole.subtasks[0].id, gym.id, groceries.id] });
  check("a sub-task, a repeating task and a plain one are completed", done.completed === 3 && done.tasks[1].was_due && done.tasks[1].due !== done.tasks[1].was_due, done);
  const finished = await use("find_tasks", { completed: "completed", completed_from: "today" });
  check("what was completed today is found", titles(finished).includes("Buy groceries"), titles(finished));
  const again = await use("reopen_tasks", { ids: [groceries.id] });
  check("and opened again", again.reopened === 1 && !again.tasks[0].completed_at, again);

  // The Flipboard.
  const meds = (await use("find_tasks", { search: "meds" })).tasks[0];
  const flipped = await one("complete_tasks", { ids: [meds.id] });
  check("a switch is flipped", flipped.switch === "done for now" && flipped.switchboard === "Before Bed", flipped);
  const fresh = await one("add_tasks", { tasks: [{ title: "Stretch", switchboard: "Before Bed" }] });
  check("a new switch goes on its board", fresh.switchboard === "Before Bed" && fresh.repeats, fresh);

  // "Delete the plumber. Oh, no."
  const gone = await use("delete_tasks", { ids: [plumber.id] });
  check("one is deleted, and said whole", gone.deleted === 1 && gone.tasks[0].title === "Pay the plumber" && gone.restorable_until, gone);
  check("it is gone", (await use("find_tasks", { search: "plumber" })).total === 0);
  const restored = await use("restore_tasks", { ids: [plumber.id] });
  check("and comes back as it was", restored.restored === 1 && restored.tasks[0].id === plumber.id && restored.tasks[0].due === plumber.due
    && restored.tasks[0].deadline === plumber.deadline, restored);

  // "Make me a Group for the garden, a filter for it and a weekly board."
  const made = await use("save_lists", { items: [
    { kind: "group", name: "Garden", color: "green" }, { kind: "label", name: "outside", color: "teal" },
    { kind: "filter", name: "Garden soon", query: "#Garden & 7 days" }, { kind: "switchboard", name: "Sunday", cadence: "weekly", reset_day: "sunday" },
  ] });
  check("a Group, a label, a filter and a Switchboard are made", made.saved === 4 && made.items.every((item) => item.id), made);
  const [garden, , filter] = made.items ?? [];
  const planted = await use("add_tasks", { tasks: Array.from({ length: 20 }, (_, n) => ({ title: `Plant bulb ${n + 1}`, group: "Garden", due: "in 3 days" })) });
  check("twenty tasks go in at once", planted.added === 20, planted);
  check("the filter finds them", (await use("find_tasks", { filter: "#Garden & 7 days", limit: 5 })).total === 20);
  const renamed = await one("save_lists", { items: [{ kind: "group", id: garden.id, name: "The Garden", position: 1 }] });
  check("the Group is renamed and moved", renamed.name === "The Garden" && renamed.previous?.name === "Garden", renamed);
  const dropped = await use("delete_lists", { items: [{ kind: "group", id: garden.id }, { kind: "filter", id: filter.id }] });
  check("lists are deleted", dropped.deleted === 2, dropped);
  const bulbs = await use("find_tasks", { search: "bulb", limit: 50 });
  check("and their tasks are still there, in the Inbox", bulbs.total === 20 && bulbs.tasks.every((task) => !task.group), bulbs);
  check("fifty are taken in one call, not more", (await use("delete_tasks", { ids: bulbs.tasks.map((task) => task.id) })).deleted === 20
    && (await use("complete_tasks", { ids: Array.from({ length: 51 }, () => crypto.randomUUID()) })).isError);

  // What must not be told.
  check("a search for what is hidden finds nothing", (await use("find_tasks", { search: "present nobody" })).total === 0);
  check("nor does its label", (await use("find_tasks", { filter: "@private", completed: "any" })).total === 0);

  // Mistakes are answered in words.
  const wrong = await use("update_tasks", { tasks: [{ id: vet.id, due: "someday maybe" }, { id: vet.id, priority: 9 }, { id: crypto.randomUUID(), title: "x" }] });
  check("mistakes are said, one by one, and nothing changes", wrong.isError && wrong.failed === 3 && wrong.tasks.every((task) => task.error), wrong);

  // Many at once: each is done, once.
  const many = await Promise.all(Array.from({ length: 24 }, (_, n) => use(n % 2 ? "find_tasks" : "add_tasks", n % 2 ? { filter: "today" } : { tasks: [{ title: `At once ${n}` }] })));
  check("two dozen calls at the same time are all answered", many.every((answer) => !answer.isError), many.find((answer) => answer.isError));
  check("and each change is made once", (await use("find_tasks", { search: "at once", limit: 50 })).total === 12);

  if (IDLE) {
    await new Promise((resolve) => setTimeout(resolve, Number(IDLE) * 1000));
    const started = Date.now();
    check(`after ${IDLE} quiet seconds it answers over the same socket`, !(await use("get_overview")).isError && Date.now() - started < 2_000 && !/E2E STATE/.test(fs.readFileSync(LOG, "utf8")));
  }
  times.sort((a, b) => a - b);
  console.log(`    ${times.length} calls: half within ${times[times.length >> 1]} ms, the slowest ${times.at(-1)} ms`);
}

const signedIn = () => Object.assign(claude, JSON.parse(fs.readFileSync(TOKENS, "utf8")));

async function away() {
  signedIn();
  const started = Date.now(), seconds = () => Math.round((Date.now() - started) / 1000);
  let asked = 0;
  const [question, change] = await Promise.all([
    use("get_overview").finally(() => { asked = seconds(); }),
    use("add_tasks", { tasks: [{ title: "Asked while nobody was there", due: "tomorrow" }] }),
  ]);
  check(`a question with no device there is answered from the copy, and says so (${asked} s)`,
    asked < 20 && !question.isError && /could not be asked/.test(question.text) && question.text.includes("Finish the quarterly report"), question.text);
  check(`a change waits, and says so (${seconds()} s)`, /has not been done yet/.test(change.text) && !change.isError, change.text);
  check("Settings hears that it waits", (await status()).waiting === 1);
}

async function back() {
  signedIn();
  const answer = await use("find_tasks", { search: "nobody was there" });
  check("the change that waited is done, once", answer.total === 1, answer.text);
  check("and Claude hears how it ended with its next answer", /Changes asked earlier have ended since:[^]*add_tasks[^]*done/.test(answer.text), answer.text);
  const next = await use("get_overview");
  check("which is said once", !/asked earlier/.test(next.text));
  check("nothing waits any more", (await status()).waiting === 0);
}

await { week, away, back }[part]();
const log = fs.readFileSync(RELAY_LOG, "utf8");
check("the relay logged no trouble", !/uncaught|unhandled|connector: /i.test(log), log.slice(-400));
process.exit(failed ? 1 : 0);
