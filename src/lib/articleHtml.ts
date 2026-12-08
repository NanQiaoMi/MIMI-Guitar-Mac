/**
 * Safe inline Markdown rendering helpers for article content.
 * Escapes HTML entities BEFORE applying bold/code tags so untrusted HTML/SVG/event payloads render as plain text.
 */

const KBD_CLASS =
  'inline-block px-1.5 py-0.5 rounded border border-[#D0C8BA] bg-white font-mono text-xs font-bold text-[#332B24] shadow-2xs';

export function escapeHtml(str: string): string {
  return String(str ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

export function formatInlineHtml(str: string): string {
  return escapeHtml(str)
    .replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>')
    .replace(/`([^`]+)`/g, `<kbd class="${KBD_CLASS}">$1</kbd>`);
}
