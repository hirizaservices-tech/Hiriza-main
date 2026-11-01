/** Parse CSV text, handling quoted fields, doubled quotes, commas and line breaks inside quotes. */
export function parseCsv(text: string): string[][] {
  const rows: string[][] = [];
  let row: string[] = [];
  let field = '';
  let inQuotes = false;
  const src = text.replace(/^\uFEFF/, '');

  for (let i = 0; i < src.length; i++) {
    const ch = src[i];
    if (inQuotes) {
      if (ch === '"') {
        if (src[i + 1] === '"') { field += '"'; i++; } else inQuotes = false;
      } else field += ch;
    } else if (ch === '"') inQuotes = true;
    else if (ch === ',') { row.push(field); field = ''; }
    else if (ch === '\n' || ch === '\r') {
      if (ch === '\r' && src[i + 1] === '\n') i++;
      row.push(field); field = '';
      if (row.some((c) => c.trim() !== '')) rows.push(row);
      row = [];
    } else field += ch;
  }
  row.push(field);
  if (row.some((c) => c.trim() !== '')) rows.push(row);
  return rows;
}

export interface ImportRow {
  track_slug: string;
  difficulty: string;
  topic: string;
  prompt: string;
  options: string[];
  correct: number;
  explanation?: string;
}
export interface ParseResult { rows: ImportRow[]; errors: { line: number; error: string }[] }

export const IMPORT_LIMIT = 500;

export const CSV_TEMPLATE =
  'track_slug,difficulty,topic,question,option_a,option_b,option_c,option_d,correct,explanation\n' +
  'software-development-engineer,easy,Data structures,Which structure is last-in first-out?,Stack,Queue,Heap,Graph,A,A stack removes the most recent item first.\n';

const LETTERS: Record<string, number> = { A: 0, B: 1, C: 2, D: 3 };

/** Turn CSV text into rows for the import function. The database repeats every check; this gives early, line-numbered feedback. */
export function rowsFromCsv(text: string): ParseResult {
  const table = parseCsv(text);
  const result: ParseResult = { rows: [], errors: [] };
  if (table.length === 0) { result.errors.push({ line: 0, error: 'Nothing to import.' }); return result; }

  let start = 0;
  if (table[0][0].trim().toLowerCase() === 'track_slug') start = 1;
  if (table.length - start > IMPORT_LIMIT) {
    result.errors.push({ line: 0, error: `Import at most ${IMPORT_LIMIT} questions at a time.` });
    return result;
  }

  for (let i = start; i < table.length; i++) {
    const c = table[i].map((x) => x.trim());
    const line = i + 1;
    if (c.length < 9) { result.errors.push({ line, error: 'Expected at least 9 columns.' }); continue; }
    const correct = LETTERS[c[8].toUpperCase()];
    if (correct === undefined) { result.errors.push({ line, error: 'Correct must be A, B, C, or D.' }); continue; }
    result.rows.push({
      track_slug: c[0], difficulty: c[1].toLowerCase(), topic: c[2], prompt: c[3],
      options: [c[4], c[5], c[6], c[7]], correct, ...(c[9] ? { explanation: c[9] } : {}),
    });
  }
  return result;
}
