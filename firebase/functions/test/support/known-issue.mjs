import { test } from "node:test";
import assert from "node:assert/strict";

/**
 * Strict expected failure for a confirmed, unfixed production defect. `body`
 * asserts the correct behaviour, so this starts failing once the defect is fixed.
 */
export function knownIssue(name, reason, body) {
  test(`known issue: ${name}`, async (t) => {
    try {
      await body(t);
    } catch (error) {
      if (!(error instanceof assert.AssertionError)) throw error;
      t.diagnostic(`still present: ${reason}\n${error.message}`);
      return;
    }
    assert.fail(`known issue appears fixed; promote this to a normal test (${reason})`);
  });
}
