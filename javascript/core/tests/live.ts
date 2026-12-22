import assert from "node:assert/strict";

import { EventType, Status } from "../src/constants";
import { Termisu } from "../src/termisu";

const terminal = new Termisu({ syncUpdates: false });
const queries = ["syncUpdates", "mouseEnabled", "enhancedKeyboard", "bracketedPaste"] as const;
const invalid = { name: "TermisuError", status: Status.InvalidHandle };
try {
  for (const query of queries) assert.equal(terminal[query](), false);
  terminal.setCell(0, 0, "A");
  terminal.setCells([{ x: 1, y: 0, char: "B" }]);
  assert.throws(
    () =>
      terminal.setCells([
        { x: 2, y: 0, char: "C" },
        { x: terminal.size().width, y: 0, char: "X" },
        { x: 3, y: 0, char: "D" },
      ]),
    { name: "TermisuError", status: Status.Rejected }
  );
  assert.throws(
    () =>
      terminal.setCells([
        { x: 4, y: 0, char: "E" },
        { x: 5, y: 0, char: 0x110000 },
        { x: 0, y: 0, char: "X" },
      ]),
    { name: "TermisuError", status: Status.Error }
  );
  terminal.render();

  terminal.enableTimer(10);
  const tick = terminal.pollEvent(1000);
  assert(tick?.type === EventType.Tick);
  assert(tick.deltaNs > 0n && tick.elapsedNs >= tick.deltaNs);
  terminal.disableTimer();
  terminal.close();
  for (const query of queries) assert.throws(() => terminal[query](), invalid);
} finally {
  terminal.destroy();
}
for (const query of queries) assert.throws(() => terminal[query](), invalid);
