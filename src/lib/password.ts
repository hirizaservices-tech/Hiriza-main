const LETTERS = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz'; // no look-alikes (I, l, O)
const DIGITS = '23456789'; // no 0, 1
const ALL = LETTERS + DIGITS;

/** Random temporary password using the browser's cryptographic random source. */
export function generatePassword(length = 14): string {
  for (;;) {
    const bytes = new Uint32Array(length);
    crypto.getRandomValues(bytes);
    const pw = Array.from(bytes, (b) => ALL[b % ALL.length]).join('');
    if (/[A-Za-z]/.test(pw) && /\d/.test(pw)) return pw;
  }
}
