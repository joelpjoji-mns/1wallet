export interface Random {
  int: (min: number, max: number) => number;
  pick: <T>(items: readonly T[]) => T;
}

/** Mulberry32: small, fast and identical on every platform. */
export function seededRandom(seed: number): Random {
  let state = seed >>> 0;
  const next = () => {
    state = (state + 0x6d2b79f5) >>> 0;
    let t = state;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
  const int = (min: number, max: number) => min + Math.floor(next() * (max - min + 1));
  return { int, pick: (items) => items[int(0, items.length - 1)]! };
}

/**
 * Runs `check` against `runs` generated cases. A failure is rethrown with the
 * seed and the counterexample so it can be replayed.
 */
export function forAll<T>(
  { seed, runs }: { seed: number; runs: number },
  generate: (random: Random) => T,
  check: (value: T) => void,
): void {
  const random = seededRandom(seed);
  for (let run = 0; run < runs; run++) {
    const value = generate(random);
    try {
      check(value);
    } catch (error) {
      if (error instanceof Error) {
        error.message = `seed ${seed}, run ${run}, counterexample ${JSON.stringify(value)}\n${error.message}`;
      }
      throw error;
    }
  }
}