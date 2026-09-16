import assert from "node:assert/strict";
import test from "node:test";
import { parseAskUserRequest } from "../dist/protocol.js";

test("ask_user requests require two to four nonempty choices", () => {
  assert.doesNotThrow(() =>
    parseAskUserRequest({
      questions: [{ question: "Where should the result go?", options: ["Panel", "Clipboard"] }],
    }),
  );
  assert.doesNotThrow(() =>
    parseAskUserRequest({
      questions: [{ question: "How much detail?", options: ["Brief", "Normal", "Detailed", "Complete"] }],
    }),
  );

  for (const options of [undefined, ["Panel"], ["One", "Two", "Three", "Four", "Five"]]) {
    assert.throws(() =>
      parseAskUserRequest({
        questions: [{ question: "Where should the result go?", ...(options === undefined ? {} : { options }) }],
      }),
    );
  }
});
