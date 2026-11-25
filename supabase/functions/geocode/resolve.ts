// Pure resolution of a Piura district for the geocode function. It has no Deno
// or Supabase imports so Node can test it against the real catalog.
export type District = { code: string; province: string; district: string };
export type Resolution =
  | { ok: true; query: string }
  | { ok: false; status: 400; error: string };

const NOT_ALLOWED = 'La búsqueda admite únicamente un distrito de Piura, no direcciones privadas.';
const AMBIGUOUS = 'Hay distritos con ese nombre; elige el distrito desde el selector.';

// Ignores case, accents and spaces so "Tambo Grande" equals "Tambogrande".
export const fold = (s: string) =>
  s.normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/\s+/g, '').toLowerCase();

const buildQuery = (row: District) =>
  row.district === row.province
    ? `${row.district}, Piura, Perú`
    : `${row.district}, ${row.province}, Piura, Perú`;

// `code` (ubigeo chosen in the selector) is exact. `q` keeps the previous
// "<district>, Piura, Perú" form for apps already installed.
export function resolveDistrict(
  rows: District[],
  input: { code?: string | null; q?: string | null },
): Resolution {
  if (input.code) {
    const row = rows.find(r => r.code === input.code);
    return row ? { ok: true, query: buildQuery(row) } : { ok: false, status: 400, error: NOT_ALLOWED };
  }
  const text = fold(input.q ?? '');
  const matches = text ? rows.filter(r => fold(`${r.district}, Piura, Perú`) === text) : [];
  if (matches.length === 1) return { ok: true, query: buildQuery(matches[0]) };
  return { ok: false, status: 400, error: matches.length > 1 ? AMBIGUOUS : NOT_ALLOWED };
}
