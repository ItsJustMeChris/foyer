// The large provider JSON, XML guide, credentials and search index stay off the HTTP thread.
// Return compact pages and only fetch programme data for IDs the client can see.
import { parentPort } from "node:worker_threads";
import { catalogue } from "./catalogue.mjs";
import { Failure, unavailable } from "./network.mjs";

const tasks = new Map();
let db;
parentPort.on("message", async ({ id, action, payload }) => {
  if (action === "cancel") return tasks.get(id)?.abort();
  const task = new AbortController();
  tasks.set(id, task);
  try {
    let result;
    if (action === "import") {
      db = await catalogue(payload, task.signal);
      result = db.source;
    } else if (action === "stations") result = db.page(payload);
    else if (action === "guide") result = await db.schedule(payload, task.signal);
    else if (action === "stream") result = db.stream(payload);
    else throw unavailable();
    if (!task.signal.aborted) parentPort.postMessage({ id, result });
  } catch (err) {
    const { status, message } = err instanceof Failure ? err : unavailable();
    parentPort.postMessage({ id, status, message });
  } finally { tasks.delete(id); }
});
