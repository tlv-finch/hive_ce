// Bombadil specification for hive_ce on IndexedDB. The page (../web/main.dart)
// checks itself against its own record of every write; this presses its
// buttons, reloads it at any moment, and states what must always hold.
import { always, eventually, now } from "@antithesishq/bombadil";
import { actions, extract, weighted } from "@antithesishq/bombadil/browser";
import { clicks, reload } from "@antithesishq/bombadil/browser/defaults/actions";
export {
  noUncaughtExceptions,
  noUnhandledPromiseRejections,
} from "@antithesishq/bombadil/browser/defaults/properties";

type Page = {
  phase: string;
  lazy: boolean;
  inFlight: number;
  operations: number;
  problem: string | null;
};

const page = extract((state): Page => {
  const text = state.document.querySelector("#state")?.textContent ?? "";
  try {
    return JSON.parse(text) as Page;
  } catch {
    return { phase: "none", lazy: false, inFlight: 0, operations: 0, problem: null };
  }
});

/** W1, W2: every key holds what the writes to it allow, also after a reload. */
export const box_matches_its_writes = always(() => page.current.problem === null);

/** W3: a write completes, and an open finishes. */
export const writes_settle = always(
  now(() => page.current.inFlight > 0).implies(
    eventually(() => page.current.inFlight === 0).within(10, "seconds"),
  ),
);
export const box_opens = always(
  now(() => page.current.phase !== "open").implies(
    eventually(() => page.current.phase === "open").within(10, "seconds"),
  ),
);

export const press = weighted([
  [10, clicks],
  [1, reload],
]);
