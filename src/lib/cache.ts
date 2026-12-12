/**
 * Small in-memory cache for slowly changing reference data and company settings.
 * Entries are scoped by the caller's key and invalidation prevents stale in-flight
 * loads from repopulating a value after a successful edit.
 */
interface CacheEntry<T> {
  expiresAt: number;
  value?: T;
  pending?: Promise<T>;
}

const entries = new Map<string, CacheEntry<unknown>>();

export async function getCachedValue<T>(
  key: string,
  ttlMs: number,
  loader: () => Promise<T>,
): Promise<T> {
  const now = Date.now();
  const existing = entries.get(key) as CacheEntry<T> | undefined;
  // Coalesce an in-flight load even if its original TTL window has elapsed.
  if (existing?.pending) return existing.pending;
  if (existing && existing.expiresAt > now && 'value' in existing) {
    return existing.value as T;
  }

  const entry: CacheEntry<T> = { expiresAt: now + Math.max(0, ttlMs) };
  const pending = loader();
  entry.pending = pending;
  entries.set(key, entry);

  try {
    const value = await pending;
    if (entries.get(key) === entry) {
      entries.set(key, { value, expiresAt: Date.now() + Math.max(0, ttlMs) });
    }
    return value;
  } catch (error) {
    if (entries.get(key) === entry) entries.delete(key);
    throw error;
  }
}

export function invalidateCachedValue(key: string): void {
  entries.delete(key);
}

export function invalidateCachedValues(prefix: string): void {
  for (const key of entries.keys()) {
    if (key.startsWith(prefix)) entries.delete(key);
  }
}
