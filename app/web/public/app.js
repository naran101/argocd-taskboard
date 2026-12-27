const COLUMNS = ["todo", "doing", "done"];
const NAMES = { todo: "To do", doing: "Doing", done: "Done" };
const $ = (selector) => document.querySelector(selector);

async function api(path, method = "GET", body) {
  const response = await fetch(`/api/${path}`, {
    method,
    headers: body ? { "Content-Type": "application/json" } : {},
    body: body && JSON.stringify(body),
  });
  if (!response.ok) throw new Error(`the API answered ${response.status}`);
  return response.status === 204 ? null : response.json();
}

function button(text, label, onClick) {
  const element = document.createElement("button");
  element.type = "button";
  element.textContent = text;
  element.setAttribute("aria-label", label);
  element.addEventListener("click", onClick);
  return element;
}

function card(task) {
  const item = document.createElement("li");
  const title = document.createElement("span");
  title.textContent = task.title;
  const actions = document.createElement("div");
  const at = COLUMNS.indexOf(task.status);
  const move = (status, arrow) =>
    button(arrow, `Move "${task.title}" to ${NAMES[status]}`, () =>
      run(() => api(`tasks/${task.id}`, "PATCH", { status })));
  if (at > 0) actions.append(move(COLUMNS[at - 1], "←"));
  if (at < 2) actions.append(move(COLUMNS[at + 1], "→"));
  actions.append(button("Delete", `Delete "${task.title}"`, () =>
    run(() => api(`tasks/${task.id}`, "DELETE"))));
  item.append(title, actions);
  return item;
}

async function refresh() {
  const tasks = await api("tasks");
  for (const status of COLUMNS) {
    const column = $(`[data-status="${status}"]`);
    const mine = tasks.filter((task) => task.status === status);
    column.querySelector(".count").textContent = mine.length;
    column.querySelector("ul").replaceChildren(...mine.map(card));
  }
}

async function run(action) {
  try {
    await action();
    await refresh();
    $("#message").textContent = "";
    return true;
  } catch (error) {
    $("#message").textContent = `That didn't work: ${error.message}. Try again in a moment.`;
    return false;
  }
}

async function showRelease() {
  try {
    const { environment, version } = await api("info");
    $("#env").textContent = environment;
    $("#version").textContent = version;
    document.body.dataset.env = environment;
  } catch {
    $("#env").textContent = "API unreachable";
  }
}

$("#add").addEventListener("submit", async (event) => {
  event.preventDefault();
  const input = $("#title");
  if (await run(() => api("tasks", "POST", { title: input.value }))) input.value = "";
  input.focus();
});

showRelease();
run(async () => {});
// Pick up new releases and changes from other tabs without a reload.
setInterval(() => { showRelease(); refresh().catch(() => {}); }, 10000);
