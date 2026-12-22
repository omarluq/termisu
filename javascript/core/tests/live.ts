import assert from "node:assert/strict";

import { Status } from "../src/constants";
import { Termisu } from "../src/termisu";

const terminal = new Termisu({ syncUpdates: false });
const queries = ["syncUpdates", "mouseEnabled", "enhancedKeyboard", "bracketedPaste"] as const;
const invalid = { name: "TermisuError", status: Status.InvalidHandle };
try {
  for (const query of queries) assert.equal(terminal[query](), false);
  terminal.close();
  for (const query of queries) assert.throws(() => terminal[query](), invalid);
} finally {
  terminal.destroy();
}
for (const query of queries) assert.throws(() => terminal[query](), invalid);
