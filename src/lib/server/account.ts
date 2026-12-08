export function normalizeEmail(raw: unknown): string {
  return String(raw ?? '').trim().toLowerCase();
}

export function normalizePhone(raw: unknown): string {
  return String(raw ?? '').trim().replace(/[\s-]+/g, '');
}

export function normalizeAccount(raw: unknown): { kind: 'email' | 'phone'; value: string } {
  const trimmed = String(raw ?? '').trim();
  if (trimmed.includes('@')) {
    return { kind: 'email', value: normalizeEmail(trimmed) };
  }
  return { kind: 'phone', value: normalizePhone(trimmed) };
}
