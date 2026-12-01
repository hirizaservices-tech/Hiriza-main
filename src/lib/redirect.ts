/**
 * The ?next= value after login comes from the address bar, so anyone can craft it.
 * Only a same-site path is accepted: it must start with exactly one "/" and contain no
 * backslash or control character (browsers treat "/\\host" and "//host" as another site,
 * and pushState refuses cross-origin URLs, which would break the login redirect).
 */
export function safeNextPath(raw: string | null | undefined): string | null {
  if (typeof raw !== 'string') return null;
  const next = raw.trim();
  if (!next.startsWith('/') || next.startsWith('//')) return null;
  if (next.includes('\\')) return null;
  // eslint-disable-next-line no-control-regex
  if (/[\u0000-\u001f\u007f]/.test(next)) return null;
  if (next.length > 2048) return null;
  return next;
}
