import type { ReactNode } from 'react';

interface SafeMarkdownProps {
  text: string | null | undefined;
  className?: string;
}

/**
 * Render the small Markdown subset supported by the Company job editor.
 * Raw HTML is always treated as text: this component never uses innerHTML.
 */
function renderInline(value: string, keyPrefix: string): ReactNode[] {
  const token = /(\*\*[^*\n]+\*\*|__[^_\n]+__|(?<!\*)\*[^*\n]+\*(?!\*)|(?<!_)_[^_\n]+_(?!_))/g;
  const nodes: ReactNode[] = [];
  let cursor = 0;
  let index = 0;
  for (const match of value.matchAll(token)) {
    const start = match.index ?? 0;
    const raw = match[0];
    if (start > cursor) nodes.push(value.slice(cursor, start));
    const isBold = raw.startsWith('**') || raw.startsWith('__');
    const content = raw.slice(isBold ? 2 : 1, isBold ? -2 : -1);
    nodes.push(isBold
      ? <strong key={`${keyPrefix}-${index++}`}>{content}</strong>
      : <em key={`${keyPrefix}-${index++}`}>{content}</em>);
    cursor = start + raw.length;
  }
  if (cursor < value.length) nodes.push(value.slice(cursor));
  return nodes;
}

function isBlockStart(line: string): boolean {
  return /^(#{1,3}\s+|>\s+|[-*]\s+|\d+[.)]\s+)/.test(line);
}

export function SafeMarkdown({ text, className = '' }: SafeMarkdownProps) {
  const source = (text ?? '').replace(/\r\n?/g, '\n');
  const lines = source.split('\n');
  const blocks: ReactNode[] = [];
  let i = 0;

  while (i < lines.length) {
    const line = lines[i];
    if (!line.trim()) { i += 1; continue; }

    const heading = line.match(/^(#{1,3})\s+(.+)$/);
    if (heading) {
      const level = heading[1].length;
      const children = renderInline(heading[2], `h${i}`);
      if (level === 1) blocks.push(<h3 key={`h-${i}`} className="font-display text-lg font-bold">{children}</h3>);
      else if (level === 2) blocks.push(<h4 key={`h-${i}`} className="font-display text-base font-bold">{children}</h4>);
      else blocks.push(<h5 key={`h-${i}`} className="text-sm font-semibold">{children}</h5>);
      i += 1;
      continue;
    }

    if (/^>\s+/.test(line)) {
      const quote: string[] = [];
      while (i < lines.length && /^>\s+/.test(lines[i])) {
        quote.push(lines[i].replace(/^>\s+/, ''));
        i += 1;
      }
      blocks.push(<blockquote key={`q-${i}`} className="border-l-2 border-line pl-3 text-muted">{quote.map((part, n) => <span key={n}>{n > 0 && <br />}{renderInline(part, `q-${i}-${n}`)}</span>)}</blockquote>);
      continue;
    }

    if (/^[-*]\s+/.test(line)) {
      const items: string[] = [];
      while (i < lines.length && /^[-*]\s+/.test(lines[i])) {
        items.push(lines[i].replace(/^[-*]\s+/, ''));
        i += 1;
      }
      blocks.push(<ul key={`ul-${i}`} className="list-disc space-y-1 pl-5">{items.map((item, n) => <li key={n}>{renderInline(item, `ul-${i}-${n}`)}</li>)}</ul>);
      continue;
    }

    if (/^\d+[.)]\s+/.test(line)) {
      const items: string[] = [];
      while (i < lines.length && /^\d+[.)]\s+/.test(lines[i])) {
        items.push(lines[i].replace(/^\d+[.)]\s+/, ''));
        i += 1;
      }
      blocks.push(<ol key={`ol-${i}`} className="list-decimal space-y-1 pl-5">{items.map((item, n) => <li key={n}>{renderInline(item, `ol-${i}-${n}`)}</li>)}</ol>);
      continue;
    }

    const paragraph: string[] = [];
    while (i < lines.length && lines[i].trim() && !isBlockStart(lines[i])) {
      paragraph.push(lines[i]);
      i += 1;
    }
    if (paragraph.length === 0) {
      // Keep any unsupported Markdown marker as literal, escaped React text.
      paragraph.push(lines[i]);
      i += 1;
    }
    blocks.push(<p key={`p-${i}`} className="whitespace-pre-wrap">{paragraph.map((part, n) => <span key={n}>{n > 0 && <br />}{renderInline(part, `p-${i}-${n}`)}</span>)}</p>);
  }

  return <div className={`safe-markdown space-y-2 ${className}`.trim()}>{blocks}</div>;
}

export default SafeMarkdown;
