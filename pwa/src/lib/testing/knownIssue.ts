/**
 * Strict expected failure. `body` asserts the CORRECT behaviour of a bug that
 * is still open, so the test passes only while that assertion fails. Any other
 * error, or a body that succeeds, fails the test.
 *
 * Detects AssertionError by name so this file needs no Node types and stays
 * inside the app's type check.
 */
export async function knownIssue(reason: string, body: () => void | Promise<void>): Promise<void> {
  try {
    await body();
  } catch (error) {
    if (error instanceof Error && error.name === 'AssertionError') return;
    throw error;
  }
  throw new Error(`known issue appears fixed; promote this to a normal test: ${reason}`);
}