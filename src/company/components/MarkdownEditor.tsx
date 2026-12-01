import { useRef, useState } from 'react';
import { SafeMarkdown } from './SafeMarkdown';

interface MarkdownEditorProps {
  id?: string;
  value: string;
  onChange: (value: string) => void;
  rows?: number;
  placeholder?: string;
  ariaLabel: string;
}

type Format = 'bold' | 'italic' | 'bullet' | 'number' | 'heading' | 'quote';

/** Lightweight Markdown editor; output is plain text and rendered by SafeMarkdown. */
export function MarkdownEditor({ id, value, onChange, rows = 5, placeholder, ariaLabel }: MarkdownEditorProps) {
  const textareaRef = useRef<HTMLTextAreaElement | null>(null);
  const [preview, setPreview] = useState(false);

  function applyFormat(format: Format) {
    const el = textareaRef.current;
    if (!el || preview) return;
    const start = el.selectionStart;
    const end = el.selectionEnd;
    const selected = value.slice(start, end);
    let replacement = '';
    let selectionStart = start;
    let selectionEnd = start;

    if (format === 'bold' || format === 'italic') {
      const marker = format === 'bold' ? '**' : '*';
      const content = selected || (format === 'bold' ? 'bold text' : 'italic text');
      replacement = `${marker}${content}${marker}`;
      selectionStart = start + marker.length;
      selectionEnd = selectionStart + content.length;
    } else if (format === 'heading') {
      const content = selected || 'Section heading';
      replacement = `### ${content}`;
      selectionStart = start + 4;
      selectionEnd = selectionStart + content.length;
    } else {
      const prefix = format === 'bullet' ? '- ' : format === 'number' ? '1. ' : '> ';
      const content = selected || 'List item';
      replacement = content.split('\n').map((line) => `${prefix}${line}`).join('\n');
      selectionStart = start;
      selectionEnd = start + replacement.length;
    }

    const next = `${value.slice(0, start)}${replacement}${value.slice(end)}`;
    onChange(next);
    window.requestAnimationFrame(() => {
      const field = textareaRef.current;
      if (!field) return;
      field.focus();
      field.setSelectionRange(selectionStart, selectionEnd);
    });
  }

  const tools: Array<{ key: Format; label: string; title: string }> = [
    { key: 'bold', label: 'B', title: 'Bold' },
    { key: 'italic', label: 'I', title: 'Italic' },
    { key: 'heading', label: 'H', title: 'Heading' },
    { key: 'bullet', label: '• List', title: 'Bulleted list' },
    { key: 'number', label: '1. List', title: 'Numbered list' },
    { key: 'quote', label: 'Quote', title: 'Quote' },
  ];

  return (
    <div className="overflow-hidden rounded-xl border border-line">
      <div className="row flex-wrap items-center justify-between gap-2 border-b border-line bg-mist px-2 py-2">
        <div className="row flex-wrap gap-1" role="toolbar" aria-label="Text formatting">
          {tools.map((tool) => (
            <button key={tool.key} type="button" className="btn-quiet btn-sm"
              title={tool.title} aria-label={tool.title} disabled={preview}
              onClick={() => applyFormat(tool.key)}>
              {tool.label}
            </button>
          ))}
        </div>
        <button type="button" className="btn-quiet btn-sm" aria-pressed={preview}
          onClick={() => setPreview((current) => !current)}>
          {preview ? 'Edit' : 'Preview'}
        </button>
      </div>
      {preview ? (
        <div className="min-h-32 p-3 text-sm">
          {value.trim() ? <SafeMarkdown text={value} /> : <p className="muted-sm">Nothing to preview yet.</p>}
        </div>
      ) : (
        <textarea id={id} ref={textareaRef} className="input block w-full rounded-none border-0 shadow-none focus:ring-0"
          rows={rows} value={value} placeholder={placeholder} aria-label={ariaLabel}
          onChange={(event) => onChange(event.target.value)} />
      )}
      <p className="border-t border-line px-3 py-2 text-xs text-muted">
        Supports bold, italic, headings, lists and quotes. HTML is treated as text and is not rendered.
      </p>
    </div>
  );
}

export default MarkdownEditor;
