import { describe, expect, it } from 'vitest';
import { CSV_TEMPLATE, IMPORT_LIMIT, parseCsv, rowsFromCsv } from './questionImport';
import { formatClock, oaPlan, planProblem } from './oaPlan';
import { ADMIN_NAV } from '../config/nav';

describe('parseCsv', () => {
  it('handles quotes, commas, doubled quotes, and line breaks inside fields', () => {
    const t = 'a,"b, with comma","say ""hi""","line1\nline2"\r\nx,y,z,w\n';
    expect(parseCsv(t)).toEqual([['a', 'b, with comma', 'say "hi"', 'line1\nline2'], ['x', 'y', 'z', 'w']]);
  });
  it('ignores blank lines and a byte-order mark', () => {
    expect(parseCsv('\uFEFFa,b\n\n\nc,d')).toEqual([['a', 'b'], ['c', 'd']]);
  });
});

describe('rowsFromCsv', () => {
  it('reads the template and maps the correct letter to an index', () => {
    const r = rowsFromCsv(CSV_TEMPLATE);
    expect(r.errors).toEqual([]);
    expect(r.rows).toHaveLength(1);
    expect(r.rows[0]).toMatchObject({ track_slug: 'software-development-engineer', difficulty: 'easy', correct: 0 });
    expect(r.rows[0].options).toEqual(['Stack', 'Queue', 'Heap', 'Graph']);
    expect(r.rows[0].explanation).toMatch(/most recent/);
  });
  it('works without a header row, lowercases difficulty, accepts lowercase letters', () => {
    const r = rowsFromCsv('data-science,HARD,Stats,What is X?,a,b,c,d,c');
    expect(r.rows[0]).toMatchObject({ difficulty: 'hard', correct: 2 });
  });
  it('reports bad rows with their line numbers and keeps the good ones', () => {
    const r = rowsFromCsv('track_slug,difficulty,topic,question,a,b,c,d,correct\nvlsi-engineer,easy,T,Q one?,1,2,3,4,A\nvlsi-engineer,easy,T,Q two?,1,2,3,4,E\nshort,row');
    expect(r.rows).toHaveLength(1);
    expect(r.errors.map((e) => e.line)).toEqual([3, 4]);
  });
  it('refuses an empty import and an oversized one', () => {
    expect(rowsFromCsv('').errors).toHaveLength(1);
    const big = Array.from({ length: IMPORT_LIMIT + 1 }, (_, i) => `data-science,easy,T,Question ${i}?,a,b,c,d,A`).join('\n');
    const r = rowsFromCsv(big);
    expect(r.rows).toHaveLength(0);
    expect(r.errors[0].error).toMatch(/at most 500/);
  });
});

describe('oaPlan', () => {
  it('gives 4 / 10 / 6 for 20 questions at 20% / 50%', () => {
    expect(oaPlan(20, 20, 50)).toEqual({ easy: 4, medium: 10, hard: 6 });
  });
  it('always adds up to the question count', () => {
    for (const n of [5, 7, 10, 13, 20, 33, 50]) {
      const p = oaPlan(n, 20, 50);
      expect(p.easy + p.medium + p.hard).toBe(n);
    }
  });
  it('flags an impossible mix', () => {
    expect(planProblem(oaPlan(20, 60, 60))).not.toBeNull();
    expect(planProblem(oaPlan(20, 20, 50))).toBeNull();
  });
});

describe('formatClock', () => {
  it('formats minutes and seconds and never goes negative', () => {
    expect(formatClock(1200)).toBe('20:00');
    expect(formatClock(65)).toBe('01:05');
    expect(formatClock(-5)).toBe('00:00');
  });
});

describe('admin menu', () => {
  it('has a question bank section', () => {
    expect(ADMIN_NAV.map((n) => n.label)).toContain('Question bank');
  });
});
