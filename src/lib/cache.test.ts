import { afterEach, describe, expect, it, vi } from 'vitest';
import { getCachedValue, invalidateCachedValue, invalidateCachedValues } from './cache';

describe('reference-data cache', () => {
  afterEach(() => {
    invalidateCachedValues('cache-test:');
    vi.restoreAllMocks();
  });

  it('reuses a successful value until its TTL expires', async () => {
    const loader = vi.fn().mockResolvedValue(['engineering']);

    const first = await getCachedValue('cache-test:tracks', 60_000, loader);
    const second = await getCachedValue('cache-test:tracks', 60_000, loader);

    expect(first).toEqual(['engineering']);
    expect(second).toEqual(['engineering']);
    expect(loader).toHaveBeenCalledTimes(1);
  });

  it('shares an in-flight request for the same key', async () => {
    let resolveLoader!: (value: string[]) => void;
    const loader = vi.fn(() => new Promise<string[]>((resolve) => {
      resolveLoader = resolve;
    }));

    const first = getCachedValue('cache-test:pending', 60_000, loader);
    const second = getCachedValue('cache-test:pending', 60_000, loader);

    resolveLoader(['tracks']);
    await expect(Promise.all([first, second])).resolves.toEqual([['tracks'], ['tracks']]);
    expect(loader).toHaveBeenCalledTimes(1);
  });

  it('does not let an invalidated in-flight request repopulate stale data', async () => {
    let resolveOld!: (value: string) => void;
    const oldLoader = vi.fn(() => new Promise<string>((resolve) => {
      resolveOld = resolve;
    }));

    const oldRequest = getCachedValue('cache-test:settings', 60_000, oldLoader);
    invalidateCachedValue('cache-test:settings');
    resolveOld('stale');
    await expect(oldRequest).resolves.toBe('stale');

    const freshLoader = vi.fn().mockResolvedValue('fresh');
    await expect(getCachedValue('cache-test:settings', 60_000, freshLoader)).resolves.toBe('fresh');
    expect(freshLoader).toHaveBeenCalledTimes(1);
  });

  it('invalidates all entries under a prefix', async () => {
    await getCachedValue('cache-test:settings:one', 60_000, async () => 1);
    await getCachedValue('cache-test:settings:two', 60_000, async () => 2);
    invalidateCachedValues('cache-test:settings:');

    const reloadOne = vi.fn().mockResolvedValue(3);
    const reloadTwo = vi.fn().mockResolvedValue(4);
    await expect(getCachedValue('cache-test:settings:one', 60_000, reloadOne)).resolves.toBe(3);
    await expect(getCachedValue('cache-test:settings:two', 60_000, reloadTwo)).resolves.toBe(4);
    expect(reloadOne).toHaveBeenCalledTimes(1);
    expect(reloadTwo).toHaveBeenCalledTimes(1);
  });
});
